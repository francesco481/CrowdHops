import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import '../crypto/bytes.dart';
import '../crypto/contact_code.dart';
import '../crypto/dm_cipher.dart';
import '../crypto/group_invite.dart';
import '../crypto/identity.dart';
import '../crypto/key_vault.dart';
import '../crypto/mesh_packet.dart';
import '../crypto/squad_cipher.dart';
import '../domain/geo.dart';
import '../domain/l10n.dart';
import '../domain/models.dart';
import '../services/local_push_bridge.dart';
import '../services/mesh_service.dart';
import 'crypto/mesh_crypto.dart';
import 'position_share.dart';
import 'protocol/wire_codec.dart';
import 'routing/mesh_router.dart';
import 'storage/local_store.dart';
import 'storage/local_store_factory.dart';
import 'transport/loopback_sim_transport.dart';
import 'transport/mesh_transport.dart';

/// A fixed squad key for TESTS ONLY (pass it as `initialSquadKey`). It is
/// public, so it must never protect real data: each install generates a
/// random squad key, shared only through the group invite QR code. Installs
/// that still hold this key are moved to a random one at startup.
final Uint8List kDefaultSquadRootKey = Uint8List.fromList(
  List<int>.generate(32, (i) => (0x7C + i * 3) & 0xFF),
);

/// Offline-first Local Mini-Backend implementing `MeshService`:
/// - Local SQLite Store-and-Forward database (`SqliteMeshStore` / `InMemoryMeshStore`)
/// - Real Ed25519 + AES-256-GCM + HKDF-SHA256 (`MeshCrypto`)
/// - Binary 18B BeaconFrame + <=180B MeshPacket wire engine (`WireCodec`)
/// - QoS P0..P3 + LRU dedup + token-bucket rate-limiter (`MeshRouter`)
/// - Native Android (Nearby/BLE) & iOS (Multipeer/CoreBluetooth) transport bridge,
///   with wire-faithful `LoopbackSimTransport` on Web / desktop / tests.
class LocalMeshService extends MeshService {
  final MeshCrypto _crypto;
  final MeshRouter _router;
  final KeyVault _keyVault;
  final Future<LocalMeshStore> Function()? _storeFactory;
  final MeshTransport? _injectedTransport;
  final bool _autoTick;
  final bool _requireOnboarding;

  late LocalMeshStore _store;
  late MeshTransport _transport;
  SimpleKeyPair? _myKeyPair;
  Uint8List _myIdentitySeed = Uint8List(32);
  Uint8List _myPubKey = Uint8List(32);
  Uint8List _mySenderKeyId = Uint8List(4);
  Uint8List _squadRootKey = Uint8List(32); // set from the identity at init
  final Uint8List? _initialSquadKey;
  Uint8List _organizerPubKey = WireCodec.hexToBytes(kOrganizerPublicKeyHex);
  final Map<String, Uint8List> _friendPubKeys = {};

  Identity? _e2eeIdentity;
  DmCipher? _dmCipher;

  /// QR contacts with both public keys (X25519 for DMs, Ed25519 for
  /// signatures), kept in [_keyVault]. Keyed by sender key id hex / contact id.
  final Map<String, Contact> _qrContacts = {};
  final Map<String, SquadKey> _groupSquadKeys = {};
  Future<Identity>? _e2eeInitFuture;
  int _rekeyEpoch = 0;

  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _flushTimer;

  /// Location privacy: positions travel only inside squad-encrypted
  /// `squadLocation` packets; beacons and packet headers never carry them.
  static const GeoDelta4 _hiddenGeo =
      GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel);
  final Duration _positionInterval;
  final PositionShareThrottle _positionThrottle;
  final DateTime Function() _clock;
  Timer? _positionTimer;

  Timer? _positionSoonTimer;

  /// Position packets waiting in the queue, by message id, and the slot each
  /// one replaces on a transport that stores packets (Ditto). Without it
  /// every move would add a document on every phone.
  final Map<String, String> _positionSlots = {};

  /// Newest position timestamp applied per sender key id (drops replays).
  final Map<String, int> _lastPositionSec = {};

  /// Passive mesh-wide crowd observations per zone (`zoneId -> peerId -> (count, at)`),
  /// collected from all nearby BLE beacons & zonePulses (not just friends).
  static const Duration _zoneDensityWindow = Duration(minutes: 5);
  final Map<int, Map<String, ({int count, DateTime at})>> _zonePeerCounts = {};
  Timer? _bannerTimer;
  Future<void>? _initFuture;
  bool _initialized = false;
  bool _disposed = false;
  bool _hasLocationFix = false;

  late MeshSnapshot _snapshot;

  LocalMeshService({
    MeshCrypto? crypto,
    MeshRouter? router,
    KeyVault? keyVault,
    Future<LocalMeshStore> Function()? storeFactory,
    MeshTransport? transport,
    bool autoTick = true,
    bool requireOnboarding = false,
    Duration positionInterval = const Duration(seconds: 10),
    PositionShareThrottle? positionThrottle,
    @visibleForTesting DateTime Function()? clock,
    @visibleForTesting Uint8List? initialSquadKey,
  })  : _initialSquadKey = initialSquadKey,
        _positionInterval = positionInterval,
        _positionThrottle = positionThrottle ?? PositionShareThrottle(),
        _clock = clock ?? DateTime.now,
        _crypto = crypto ?? MeshCrypto(),
        _router = router ?? MeshRouter(),
        _keyVault = keyVault ?? KeyVault(MemorySecretStore()),
        _storeFactory = storeFactory,
        _injectedTransport = transport,
        _autoTick = autoTick,
        _requireOnboarding = requireOnboarding {
    _snapshot = _buildInitialSeedSnapshot();
    unawaited(initialize());
  }

  @override
  MeshSnapshot get snapshot => _snapshot;

  @override
  bool get usesSimulatedLocations =>
      _injectedTransport is LoopbackSimTransport ||
      (_injectedTransport == null &&
          (kIsWeb ||
              (defaultTargetPlatform != TargetPlatform.android &&
                  defaultTargetPlatform != TargetPlatform.iOS)));

  @override
  bool get hasLocationFix => _hasLocationFix || usesSimulatedLocations;

  bool get isInitialized => _initialized;
  MeshRouter get router => _router;
  MeshCrypto get crypto => _crypto;

  Future<void> initialize() {
    if (_disposed) return Future.value();
    return _initFuture ??= _doInitialize();
  }

  Future<void> _doInitialize() async {
    if (_initialized || _disposed) return;

    _store = await (_storeFactory != null
        ? _storeFactory()
        : createPlatformLocalStore());
    await _store.init();

    // Organizer public key: pinned in the binary (kOrganizerPublicKeyHex);
    // replaced below only when running on the loopback simulation.

    var identity = await _store.loadIdentity();
    if (identity == null) {
      final seed = _crypto.randomBytes(32);
      final kp = await _crypto.keyPairFromSeed(seed);
      final pub = await _crypto.publicKeyBytes(kp);
      final keyId = await _crypto.computeSenderKeyId(pub);
      identity = StoredIdentity(
        userId: 'me-${WireCodec.bytesToHex(keyId)}',
        identitySeed: seed,
        signingPubKey: pub,
        // A random key per install: the group is private until its invite
        // QR code is shared. (Tests may pin one with initialSquadKey.)
        squadRootKey: Uint8List.fromList(
            _initialSquadKey ?? _crypto.randomBytes(32)),
        squadId: 'BP26-NEON-${WireCodec.bytesToHex(keyId.sublist(0, 2)).toUpperCase()}',
        firstName: _snapshot.me.firstName,
        lastName: _snapshot.me.lastName,
        language: _snapshot.me.language,
        ghostMode: _snapshot.me.ghostMode,
        autoBatterySaver: _snapshot.me.autoBatterySaver,
        notificationsEnabled: _snapshot.me.notificationsEnabled,
        medicalCard: _snapshot.me.medicalCard,
      );
      await _store.saveIdentity(identity);

      for (final f in _snapshot.friends) {
        await _store.upsertFriend(f);
      }
      for (final c in _snapshot.conversations) {
        await _store.upsertConversation(c);
      }
      for (final m in _snapshot.messages) {
        await _store.saveMessage(m);
        await _store.recordSeenMsgId(m.msgId, m.timestamp.millisecondsSinceEpoch);
      }
      for (final n in _snapshot.notifications) {
        await _store.saveNotification(n);
      }
    }

    // Installs created before the fix share the public demo key: anyone with
    // the app could read their group messages and locations. Move them to a
    // private random key (their friends re-join by scanning the invite).
    if (_initialSquadKey == null &&
        constantTimeEquals(identity.squadRootKey, kDefaultSquadRootKey)) {
      identity = identity.copyWith(squadRootKey: _crypto.randomBytes(32));
      await _store.saveIdentity(identity);
    }

    _myIdentitySeed = identity.identitySeed;
    _myKeyPair = await _crypto.keyPairFromSeed(_myIdentitySeed);
    _myPubKey = identity.signingPubKey;
    _mySenderKeyId = await _crypto.computeSenderKeyId(_myPubKey);
    _squadRootKey = identity.squadRootKey;
    try {
      for (final c in await _keyVault.loadContacts()) {
        _qrContacts[c.identity.keyIdHex] = c;
      }
    } on Object catch (e) {
      debugPrint('CrowdHops: QR contacts unavailable ($e)');
    }

    final storedFriends = await _store.loadFriends();
    final storedConvs = await _store.loadConversations();
    final storedMsgs = await _store.loadMessages();
    final storedNotifs = await _store.loadNotifications();
    final seenIds = await _store.loadSeenMsgIds();
    _router.seedSeenIds(seenIds);
    _friendPubKeys.addAll(await _store.loadFriendPubKeys());

    // Restore pending Store-and-Forward packets from SQLite.
    final pendingPackets = await _store.loadOutboundQueue();
    for (final p in pendingPackets) {
      try {
        _router.enqueueOutbound(WireMeshPacket.decode(p.rawBytes), markAsSeen: false);
      } catch (_) {}
    }

    final unixSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final ephem = await _crypto.computeEphemeralNodeId(_myIdentitySeed, unixSec);

    final resolvedFirst = identity.firstName.trim().isNotEmpty
        ? identity.firstName
        : _snapshot.me.firstName;
    final resolvedLast = identity.lastName.trim().isNotEmpty
        ? identity.lastName
        : _snapshot.me.lastName;
    final stillNeedsOnboarding =
        _requireOnboarding && (resolvedFirst.trim().isEmpty || resolvedLast.trim().isEmpty);

    _snapshot = _copySnapshot(
      me: LocalUserState(
        id: identity.userId,
        firstName: resolvedFirst,
        lastName: resolvedLast,
        delta: _snapshot.me.delta,
        headingDeg: _snapshot.me.headingDeg,
        ghostMode: identity.ghostMode,
        autoBatterySaver: identity.autoBatterySaver,
        notificationsEnabled: identity.notificationsEnabled,
        language: identity.language,
        flashSyncActive: _snapshot.me.flashSyncActive,
        flashHue: _snapshot.me.flashHue,
        squadCode: identity.squadId,
        medicalCard: identity.medicalCard,
        needsOnboarding: stillNeedsOnboarding,
      ),
      friends: storedFriends,
      conversations: storedConvs.isNotEmpty ? storedConvs : _snapshot.conversations,
      messages: storedMsgs,
      notifications: storedNotifs,
      telemetry: _snapshot.telemetry.copyWith(
        ephemeralIdHex: WireCodec.bytesToHex(ephem),
        seenCacheSize: _router.seenCacheSize,
      ),
    );
    if (resolvedFirst != identity.firstName || resolvedLast != identity.lastName) {
      await _persistIdentity();
    }

    _transport = _injectedTransport ??
        (!kIsWeb &&
                (defaultTargetPlatform == TargetPlatform.android ||
                    defaultTargetPlatform == TargetPlatform.iOS)
            ? NativePlatformMeshTransport()
            : LoopbackSimTransport(
                crypto: _crypto,
                squadRootKey: _squadRootKey,
                autoTick: _autoTick,
                emitVirtualCrowd: !_requireOnboarding,
              ));

    _subs.add(_transport.inboundBeacons.listen(_onInboundBeacon));
    _subs.add(_transport.inboundPackets.listen((e) => unawaited(_onInboundPacket(e))));
    _subs.add(_transport.peerCountStream.listen(_onPeerCountChanged));
    _subs.add(_transport.gnssDeltaStream.listen((delta) {
      if (delta != null) {
        setMyDelta(delta);
      } else if (_hasLocationFix) {
        _hasLocationFix = false;
        _positionThrottle.reset();
        notifyListeners();
      }
    }));

    if (_transport.isNativeHardware && !_snapshot.me.needsOnboarding) {
      await _transport.requestPermissions();
    }
    await _transport.start(displayName: _snapshot.me.fullName);
    await _ensureE2eeReady();
    final transport = _transport;
    if (transport is LoopbackSimTransport) {
      // Simulation only: trust its throwaway demo organizer. Real transports
      // keep the pinned production key.
      _organizerPubKey = await transport.demoOrganizerPublicKey();
    }
    await _publishLocalBeacon();

    if (_autoTick) {
      _flushTimer = Timer.periodic(
        const Duration(milliseconds: 1200),
        (_) => unawaited(_flushOutboundQueue()),
      );
      _positionTimer = Timer.periodic(
        _positionInterval,
        (_) => unawaited(_maybePublishPosition()),
      );
    }

    _initialized = true;
    if (_autoTick) unawaited(_maybePublishPosition());
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<Identity> _ensureE2eeReady() {
    if (_e2eeIdentity != null) return Future.value(_e2eeIdentity!);
    return _e2eeInitFuture ??= _initE2eeVault();
  }

  Future<Identity> _initE2eeVault() async {
    final identity = await _deriveQrIdentityFromSeed();
    var savedContacts = const <Contact>[];
    var savedSquads = const <String, SquadKey>{};
    var savedSquadNames = const <String, String>{};
    try {
      savedContacts = await _keyVault.loadContacts();
      savedSquads = await _keyVault.loadSquads();
      savedSquadNames = await _keyVault.loadSquadNames();
    } on Object catch (e) {
      debugPrint('CrowdHops: secure storage unavailable ($e); using local store only');
    }

    _e2eeIdentity = identity;
    _dmCipher = DmCipher(identity);
    if (_snapshot.conversations.any((c) => c.id == 'group:squad-bp42')) {
      _groupSquadKeys['group:squad-bp42'] ??=
          await SquadKey.fromRootKey(_squadRootKey);
    }
    _groupSquadKeys.addAll(savedSquads);

    var changed = false;
    var nextFriends = [..._snapshot.friends];
    var nextConvs = [..._snapshot.conversations];
    final l10n = L10n(_snapshot.me.language);

    for (final c in savedContacts) {
      final keyIdHex = c.identity.keyIdHex;
      final friendId = 'f-$keyIdHex';
      _qrContacts[keyIdHex] = c;
      _friendPubKeys[keyIdHex] = c.identity.signPublicKey;
      if (!nextFriends.any((f) => f.id == friendId || f.id == c.id)) {
        final words = c.name.split(' ').where((w) => w.isNotEmpty).toList();
        final initials = words.take(2).map((w) => w[0]).join().toUpperCase();
        nextFriends.add(
          FriendNode(
            id: friendId,
            name: c.name,
            ephemeralIdHex: keyIdHex,
            delta: _snapshot.me.delta,
            batteryPct: 100,
            lastSeenAt: DateTime.now(),
            hops: 0,
            rssi: -55,
            isLostPhone: false,
            flashSyncActive: false,
            flashHue: 155,
            quickStatus: l10n.addedByQr,
          ),
        );
        if (!nextConvs.any((conv) => conv.id == 'dm:$friendId')) {
          nextConvs.add(
            Conversation(
              id: 'dm:$friendId',
              kind: ConversationKind.dm,
              title: c.name,
              subtitle: 'DM · E2EE',
              avatarText: initials.isEmpty ? '?' : initials,
              unreadCount: 0,
              friendId: friendId,
            ),
          );
        }
        changed = true;
      }
    }

    for (final entry in savedSquads.entries) {
      if (!nextConvs.any((c) => c.id == entry.key)) {
        final name = savedSquadNames[entry.key] ?? 'Grup';
        final words = name.split(' ').where((w) => w.isNotEmpty).toList();
        final initials = words.take(2).map((w) => w[0]).join().toUpperCase();
        nextConvs = [
          Conversation(
            id: entry.key,
            kind: ConversationKind.group,
            title: name,
            subtitle: 'Grup privat · E2EE',
            avatarText: initials.isEmpty ? 'GR' : initials,
            unreadCount: 0,
          ),
          ...nextConvs,
        ];
        changed = true;
      }
    }

    if (changed && !_disposed) {
      _snapshot = _copySnapshot(friends: nextFriends, conversations: nextConvs);
      notifyListeners();
    }
    return identity;
  }

  /// Generates an offline QR invite string carrying our Ed25519 public key + Squad key.
  String buildQrInviteUri() => _crypto.buildQrInviteUri(
        squadId: _snapshot.me.squadCode,
        squadRootKey: _squadRootKey,
        mySigningPubKey: _myPubKey,
        myName: _snapshot.me.fullName,
      );

  /// Joins or adds a friend offline by scanning their QR invite URI.
  Future<bool> acceptQrInvite(String uriString) async {
    final parsed = _crypto.parseQrInviteUri(uriString);
    if (parsed == null) return false;
    final keyId = await _crypto.computeSenderKeyId(parsed.peerSigningPubKey);
    final keyIdHex = WireCodec.bytesToHex(keyId);
    await _registerFriend(keyIdHex, parsed.peerName, parsed.peerSigningPubKey);
    return true;
  }

  // ---- QR key exchange (crypto/ module, screens in ui/widgets) ----------

  /// This device's identity in the form the QR screens use. The Ed25519 key
  Future<Identity> _deriveQrIdentityFromSeed() async {
    final dhSeed = await Hkdf(hmac: Hmac.sha256(), outputLength: 32)
        .deriveKey(
          secretKey: SecretKey(_myIdentitySeed),
          nonce: const <int>[],
          info: utf8.encode('crowdhops-x25519-from-identity-v1'),
        )
        .then((k) => k.extractBytes());
    return Identity.fromSeeds(dhSeed: dhSeed, signSeed: _myIdentitySeed);
  }

  /// is the existing signing key; the X25519 key (for DMs) is derived from
  /// the same identity seed, so no second secret needs storing.
  Future<Identity> _qrIdentity() async {
    await initialize();
    return _deriveQrIdentityFromSeed();
  }

  @override
  Future<String> myContactCode() async {
    final me = await _qrIdentity();
    return ContactCode.encode(
      name: _snapshot.me.fullName,
      identity: me.publicIdentity,
    );
  }

  @override
  Future<FriendAddResult> addFriendFromCode(String code) async {
    final contact = await ContactCode.parse(code);
    final me = await _qrIdentity();
    if (constantTimeEquals(
        contact.identity.signPublicKey, me.publicIdentity.signPublicKey)) {
      throw const FormatException('This is your own code');
    }
    final keyIdHex = contact.identity.keyIdHex;
    final friendId = 'f-$keyIdHex';
    final alreadyKnown = _snapshot.friends.any((f) => f.id == friendId);

    _qrContacts[keyIdHex] = contact;
    try {
      await _keyVault.saveContact(contact);
    } on Object catch (e) {
      debugPrint('CrowdHops: could not save contact ($e)');
    }
    await _registerFriend(
        keyIdHex, contact.name, contact.identity.signPublicKey);

    // 1-scan handshake: broadcast our public keys + name addressed to the
    // scanned peer so they get a popup with the same 8-digit safety code.
    if (_initialized) {
      final hsPayload = WireCodec.encodeFriendHandshakePayload(
        targetKeyId: contact.identity.keyId,
        senderDhPub: me.publicIdentity.dhPublicKey,
        senderSignPub: me.publicIdentity.signPublicKey,
        senderName: _snapshot.me.fullName,
      );
      final hsPacket = WireMeshPacket(
        type: PacketType.friendHandshake,
        priority: QoSPriority.highP1,
        ttl: 4,
        hopCount: 0,
        msgIdBytes: _crypto.randomBytes(8),
        senderKeyId: me.publicIdentity.keyId,
        timestampSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        geoHint: _hiddenGeo,
        payload: hsPayload,
      );
      await _queueAndSendWirePacket(hsPacket);
    }

    return FriendAddResult(
      friendId: friendId,
      name: contact.name,
      alreadyKnown: alreadyKnown,
      safetyCode: await safetyCode(me.publicIdentity, contact.identity),
    );
  }

  @override
  Future<void> acceptFriendRequest(String contactId) async {
    final req = _snapshot.pendingFriendRequests
        .where((r) => r.contactId == contactId)
        .firstOrNull;
    if (req == null) return;
    final id = await PublicIdentity.fromKeys(
      dhPublicKey: req.dhPublicKey,
      signPublicKey: req.signPublicKey,
    );
    final contact = Contact(name: req.name, identity: id);
    _qrContacts[id.keyIdHex] = contact;
    try {
      await _keyVault.saveContact(contact);
    } on Object catch (e) {
      debugPrint('CrowdHops: could not save accepted contact ($e)');
    }
    await _registerFriend(id.keyIdHex, req.name, id.signPublicKey);
    declineFriendRequest(contactId);
  }

  @override
  void declineFriendRequest(String contactId) {
    if (!_snapshot.pendingFriendRequests.any((r) => r.contactId == contactId)) {
      return;
    }
    _snapshot = MeshSnapshot(
      me: _snapshot.me,
      friends: _snapshot.friends,
      zones: _snapshot.zones,
      conversations: _snapshot.conversations,
      messages: _snapshot.messages,
      activeBanner: _snapshot.activeBanner,
      notifications: _snapshot.notifications,
      activeMeeting: _snapshot.activeMeeting,
      sos: _snapshot.sos,
      telemetry: _snapshot.telemetry,
      pendingFriendRequests: _snapshot.pendingFriendRequests
          .where((r) => r.contactId != contactId)
          .toList(),
    );
    notifyListeners();
  }

  /// This service keeps one squad key for all group conversations (the
  /// conversation id travels inside the encrypted payload), so every group's
  /// invite carries that key.
  @override
  Future<String> groupInviteCode(String conversationId) async {
    final conv = _snapshot.conversations
        .where((c) => c.id == conversationId)
        .firstOrNull;
    if (conv == null || conv.kind != ConversationKind.group) {
      throw ArgumentError.value(conversationId, 'conversationId', 'not a group');
    }
    await initialize();
    final squad =
        _groupSquadKeys[conversationId] ?? await SquadKey.fromRootKey(_squadRootKey);
    return GroupInviteCode.encode(
      name: conv.title,
      squad: squad,
      conversationId: conversationId,
      inviterKeyIdHex: _mySenderKeyId.length == 4
          ? WireCodec.bytesToHex(_mySenderKeyId)
          : null,
      adminKeyIdHex: conv.adminKeyIdHex ??
          (_mySenderKeyId.length == 4
              ? WireCodec.bytesToHex(_mySenderKeyId)
              : null),
    );
  }

  /// Joining adopts the invite's squad key in place of the current one, and
  /// files the group under the inviter's conversation id (carried in the
  /// invite), since that id travels inside each encrypted group message.
  @override
  Future<GroupJoinResult> joinGroupFromCode(String code) async {
    final invite = await GroupInviteCode.parse(code);
    await initialize();
    final conversationId = invite.conversationId ??
        _snapshot.conversations
            .where((c) => c.kind == ConversationKind.group)
            .map((c) => c.id)
            .firstOrNull ??
        'group:squad-bp42';
    final alreadyMember =
        constantTimeEquals(invite.squad.rootKey, _squadRootKey) &&
            _snapshot.conversations.any((c) => c.id == conversationId);

    if (!alreadyMember) {
      _squadRootKey = Uint8List.fromList(invite.squad.rootKey);
      _groupSquadKeys[conversationId] = invite.squad;
      await _persistIdentity();
      await _publishLocalBeacon(); // the squad tag depends on the key
      await _ensureGroupConversation(
        conversationId,
        invite.name,
        inviterKeyIdHex: invite.inviterKeyIdHex,
        adminKeyIdHex: invite.adminKeyIdHex,
      );
      notifyListeners();
    }
    return GroupJoinResult(
      conversationId: conversationId,
      name: invite.name,
      alreadyMember: alreadyMember,
    );
  }

  Future<void> _ensureGroupConversation(
    String id,
    String name, {
    String? inviterKeyIdHex,
    String? adminKeyIdHex,
  }) async {
    if (_snapshot.conversations.any((c) => c.id == id)) return;
    final words = name.split(' ').where((w) => w.isNotEmpty).toList();
    final initials = words.take(2).map((w) => w[0]).join().toUpperCase();
    final myKeyHex = _mySenderKeyId.length == 4
        ? WireCodec.bytesToHex(_mySenderKeyId)
        : '';
    final initialMembers = <String>{
      _snapshot.me.id,
      if (inviterKeyIdHex != null &&
          inviterKeyIdHex.isNotEmpty &&
          inviterKeyIdHex != myKeyHex)
        'f-$inviterKeyIdHex',
      if (adminKeyIdHex != null &&
          adminKeyIdHex.isNotEmpty &&
          adminKeyIdHex != myKeyHex)
        'f-$adminKeyIdHex',
    }.toList();
    final conv = Conversation(
      id: id,
      kind: ConversationKind.group,
      title: name,
      subtitle: 'Grup privat · E2EE',
      avatarText: initials.isEmpty ? 'GR' : initials,
      unreadCount: 0,
      memberIds: initialMembers,
      adminKeyIdHex: adminKeyIdHex ?? inviterKeyIdHex,
    );
    _snapshot = _copySnapshot(conversations: [conv, ..._snapshot.conversations]);
    await _store.upsertConversation(conv);
  }

  Future<void> _registerFriend(
    String keyIdHex,
    String name,
    Uint8List signingPubKey,
  ) async {
    await initialize();
    _friendPubKeys[keyIdHex] = signingPubKey;
    await _store.saveFriendPubKey(keyIdHex, signingPubKey);

    final friendId = 'f-$keyIdHex';
    if (!_snapshot.friends.any((f) => f.id == friendId)) {
      final friend = FriendNode(
        id: friendId,
        name: name,
        ephemeralIdHex: keyIdHex,
        delta: _snapshot.me.delta,
        batteryPct: 80,
        lastSeenAt: DateTime.now(),
        hops: 1,
        rssi: -52,
        isLostPhone: false,
        flashSyncActive: false,
        flashHue: _snapshot.me.flashHue,
        quickStatus: 'QR adăugat · E2EE',
      );
      await _store.upsertFriend(friend);
      final conv = Conversation(
        id: 'dm:$friendId',
        kind: ConversationKind.dm,
        title: name,
        subtitle: 'DM · E2EE',
        avatarText: name.length >= 2
            ? name.substring(0, 2).toUpperCase()
            : name.toUpperCase(),
        unreadCount: 0,
        friendId: friendId,
      );
      await _store.upsertConversation(conv);
      _snapshot = _copySnapshot(
        friends: [..._snapshot.friends, friend],
        conversations: [..._snapshot.conversations, conv],
      );
      notifyListeners();
      // Until the friend's first position arrives they are drawn where this
      // phone is, so tell them where we are now, not at the next heartbeat.
      unawaited(flushLastKnownLocation());
    }
  }

  void _onPeerCountChanged(int count) {
    if (_disposed) return;
    final prev = _snapshot.telemetry.activeBlePeers;
    final now = _clock();
    final myZoneId = _nearestZoneId(_snapshot.me.delta);
    for (final entry in _zonePeerCounts.values) {
      entry.remove('me-local');
    }
    if (count > 0) {
      (_zonePeerCounts[myZoneId] ??= {})['me-local'] = (count: count, at: now);
    }
    final updatedZones = _computeUpdatedZones(now);
    _snapshot = _copySnapshot(
      zones: updatedZones,
      telemetry: _snapshot.telemetry.copyWith(activeBlePeers: count),
    );
    notifyListeners();
    if (count > 0 && count > prev) {
      unawaited(_flushOutboundQueue());
      unawaited(_maybePublishPosition());
    }
  }

  void _onInboundBeacon(InboundBeaconEvent event) {
    if (_disposed) return;
    final frame = event.frame;
    final now = _clock();

    var friendChanged = false;
    final updatedFriends = _snapshot.friends.map((f) {
      if (f.id == event.peerId || f.ephemeralIdHex == frame.ephemeralIdHex) {
        friendChanged = true;
        // Beacons are unauthenticated and readable by anyone, so their
        // coordinates are ignored: positions come only from encrypted
        // squadLocation packets (see _applyFriendPosition).
        return f.copyWith(
          batteryPct: frame.estimatedBatteryPct,
          lastSeenAt: now,
          rssi: event.rssi,
          isLostPhone: f.isLostPhone || frame.isLostPhone,
          flashSyncActive: frame.flashSyncActive,
        );
      }
      return f;
    }).toList();

    // Update zone density passively from ALL mesh beacons (friends + strangers).
    final zonesChanged = _recordZoneObservation(
      zoneId: frame.zoneId,
      peerId: event.peerId,
      neighborCount: frame.neighborCount,
      now: now,
    );
    final updatedZones = zonesChanged ? _computeUpdatedZones(now) : null;

    if (friendChanged || updatedZones != null) {
      _snapshot = _copySnapshot(
        friends: friendChanged ? updatedFriends : null,
        zones: updatedZones,
      );
      notifyListeners();
    }
  }

  int _nearestZoneId(GeoDelta4 delta) {
    if (_snapshot.zones.isEmpty) return 1;
    var best = _snapshot.zones.first;
    var bestDist = distanceMeters(delta, best.delta);
    for (var i = 1; i < _snapshot.zones.length; i++) {
      final z = _snapshot.zones[i];
      final d = distanceMeters(delta, z.delta);
      if (d < bestDist) {
        bestDist = d;
        best = z;
      }
    }
    return best.id;
  }

  bool _recordZoneObservation({
    required int zoneId,
    required String peerId,
    required int neighborCount,
    required DateTime now,
  }) {
    if (!_snapshot.zones.any((z) => z.id == zoneId)) return false;
    final zoneMap = _zonePeerCounts[zoneId] ??= {};
    final clamped = neighborCount.clamp(0, 255);
    final prev = zoneMap[peerId];
    zoneMap[peerId] = (count: clamped, at: now);
    return prev == null || prev.count != clamped || now.difference(prev.at).inSeconds >= 5;
  }

  List<FestivalZone>? _computeUpdatedZones(DateTime now) {
    var anyChanged = false;
    final nextZones = _snapshot.zones.map((z) {
      final peers = _zonePeerCounts[z.id];
      if (peers != null) {
        peers.removeWhere((_, v) => now.difference(v.at) > _zoneDensityWindow);
      }
      if (peers == null || peers.isEmpty) {
        if (_requireOnboarding && z.neighborDensity != 0) {
          anyChanged = true;
          return z.copyWith(neighborDensity: 0);
        }
        return z;
      }
      var maxReported = 0;
      for (final obs in peers.values) {
        if (obs.count > maxReported) maxReported = obs.count;
      }
      final estDensity =
          maxReported > 0 ? math.max(maxReported + 1, peers.length) : peers.length;
      if (estDensity != z.neighborDensity) {
        anyChanged = true;
        return z.copyWith(neighborDensity: estDensity);
      }
      return z;
    }).toList();
    return anyChanged ? nextZones : null;
  }

  Future<void> _onInboundPacket(InboundPacketEvent event) async {
    if (_disposed) return;
    final epoch = _rekeyEpoch;
    WireMeshPacket packet;
    try {
      packet = WireMeshPacket.decode(event.rawPacket);
    } catch (_) {
      return;
    }

    var signatureVerified = false;
    if (WireMeshPacket.requiresSignature(packet.type)) {
      if (packet.type == PacketType.officialAlert) {
        signatureVerified =
            await _crypto.verifyPacketSignature(packet, _organizerPubKey);
      } else if (packet.type == PacketType.sos) {
        // The SOS carries its signer's key, so strangers can verify and relay
        // it. The key must match the header's senderKeyId, so a forger cannot
        // swap in their own key and keep someone else's id.
        signatureVerified = await _verifySelfSignedSos(packet);
      } else if (packet.type == PacketType.groupLeave ||
          packet.type == PacketType.groupDelete) {
        signatureVerified = await _verifySelfSignedGroupLeave(packet);
      } else if (packet.type == PacketType.unfriend) {
        final pub = _friendPubKeys[packet.senderKeyIdHex];
        signatureVerified = pub != null &&
            await _crypto.verifyPacketSignature(packet, pub);
      } else {
        final pub = _friendPubKeys[packet.senderKeyIdHex] ?? _myPubKey;
        signatureVerified = await _crypto.verifyPacketSignature(packet, pub);
      }
    }
    if (_disposed || epoch != _rekeyEpoch) return;

    final decision = _router.evaluateInbound(
      packet: packet,
      signatureVerified: signatureVerified,
      relayRole: _snapshot.telemetry.relayRole,
      batteryPct: _snapshot.telemetry.batteryPct,
      isCharging: _snapshot.telemetry.isCharging,
      activeNeighbors: _snapshot.telemetry.activeBlePeers,
    );

    if (decision == IngressDecision.dropDuplicate ||
        decision == IngressDecision.dropInvalidSignature ||
        decision == IngressDecision.dropRateLimited) {
      _snapshot = _copySnapshot(
        telemetry: _snapshot.telemetry.copyWith(
          packetsDeduped: _router.packetsDeduped,
          packetsRateLimited: _router.packetsRateLimited,
        ),
      );
      notifyListeners();
      return;
    }

    await _store.recordSeenMsgId(
      packet.msgIdHex,
      DateTime.now().millisecondsSinceEpoch,
    );

    if (_disposed || epoch != _rekeyEpoch) return;
    await _applyDecodedPacketToState(
      packet: packet,
      signatureVerified: signatureVerified,
      peerId: event.peerId,
    );

    if (_disposed || epoch != _rekeyEpoch) return;
    if (decision == IngressDecision.acceptLocalAndForward) {
      await _flushOutboundQueue();
    }
  }

  Future<void> _applyDecodedPacketToState({
    required WireMeshPacket packet,
    required bool signatureVerified,
    required String peerId,
  }) async {
    final ts = DateTime.fromMillisecondsSinceEpoch(packet.timestampSec * 1000);

    switch (packet.type) {
      case PacketType.squadChat:
      case PacketType.squadLocation:
        var plain = await _crypto.decryptSquadPayload(
          squadRootKey: _squadRootKey,
          payload: packet.payload,
          aad: packet.aeadAad(),
        );
        if (plain == null) {
          for (final squad in _groupSquadKeys.values) {
            plain = await _crypto.decryptSquadPayload(
              squadRootKey: squad.rootKey,
              payload: packet.payload,
              aad: packet.aeadAad(),
            );
            if (plain != null) break;
          }
        }
        if (plain == null) return;
        final position = WireCodec.decodePositionPlaintext(plain);
        if (position != null) {
          _applyFriendPosition(packet, peerId, position);
          return;
        }
        final decoded = WireCodec.decodeSquadPlaintext(plain);
        final senderName = _resolvePeerName(peerId, packet.senderKeyIdHex);
        _recordGroupMember(decoded.conversationId, 'f-${packet.senderKeyIdHex}');
        await _appendUiMessage(
          MeshMessage(
            msgId: packet.msgIdHex,
            conversationId: decoded.conversationId,
            type: packet.type,
            priority: packet.priority,
            ttl: packet.ttl,
            hopCount: packet.hopCount,
            senderId: peerId,
            senderName: senderName,
            text: decoded.text,
            timestamp: ts,
            verifiedEd25519: signatureVerified,
            encryptedE2EE: true,
            hopTrace: [senderName, 'BLE/Nearby', 'Tu'],
          ),
        );
        break;

      case PacketType.directMessage:
        await _ensureE2eeReady();
        final cipher = _dmCipher;
        if (cipher == null || _qrContacts.isEmpty) return;
        try {
          final opened = await cipher.open(
            MeshPacket.decode(packet.encode()),
            _qrContacts.values.map((c) => c.identity),
          );
          if (opened == null) return;
          final sender = _qrContacts.values.firstWhere(
            (c) => constantTimeEquals(
                c.identity.signPublicKey, opened.sender.signPublicKey),
          );

          // Live location ping sealed with the sender's personal X25519 key.
          final pos = WireCodec.decodePositionPlaintext(opened.plaintext);
          if (pos != null) {
            _applyPersonalFriendPosition(
              sender: sender,
              packet: packet,
              position: pos,
            );
            return;
          }

          // Smart Meeting proposal (subtype 1) or normal encrypted DM text.
          var msgType = PacketType.directMessage;
          var text = opened.text;
          if (opened.plaintext.length >= 2 &&
              opened.plaintext[0] == 0 &&
              opened.plaintext[1] == 1) {
            msgType = PacketType.squadLocation;
            text = utf8.decode(opened.plaintext.sublist(2), allowMalformed: true);
          }

          final dmFriendId = 'f-${sender.identity.keyIdHex}';
          await _appendUiMessage(
            MeshMessage(
              msgId: packet.msgIdHex,
              conversationId: 'dm:$dmFriendId',
              type: msgType,
              priority: packet.priority,
              ttl: packet.ttl,
              hopCount: packet.hopCount,
              senderId: dmFriendId,
              senderName: sender.name,
              text: text,
              timestamp: ts,
              verifiedEd25519: true,
              encryptedE2EE: true,
              hopTrace: [sender.name, 'X25519 E2EE', 'Tu'],
            ),
          );
        } catch (_) {
          return;
        }
        break;

      case PacketType.officialAlert:
        final alert = WireCodec.decodeOfficialPayload(packet.payload);
        await _appendUiMessage(
          MeshMessage(
            msgId: packet.msgIdHex,
            conversationId: 'channel:official',
            type: PacketType.officialAlert,
            priority: packet.priority,
            ttl: packet.ttl,
            hopCount: packet.hopCount,
            senderId: 'org-bp-root',
            senderName: 'Beach, Please! Official & SOS',
            text: alert.text,
            timestamp: ts,
            verifiedEd25519: signatureVerified,
            encryptedE2EE: false,
            hopTrace: const ['Organizer Key (Ed25519)', 'Mesh Relay', 'Tu'],
          ),
        );
        break;

      case PacketType.sos:
        final sos = WireCodec.decodeSosPayload(packet.payload);
        // The SOS header carries where the sender is (see _broadcastSignedSos).
        final sosAt = packet.hasValidGeoHint ? packet.geoHint : null;
        if (sosAt != null && signatureVerified) {
          // A friend in trouble is shown where they are, at once.
          final friends = _snapshot.friends
              .map((f) => f.ephemeralIdHex == packet.senderKeyIdHex
                  ? f.copyWith(
                      delta: sosAt,
                      lastSeenAt: DateTime.now(),
                      positionUpdatedAt: DateTime.now(),
                    )
                  : f)
              .toList();
          _snapshot = _copySnapshot(friends: friends);
        }
        await _appendUiMessage(
          MeshMessage(
            msgId: packet.msgIdHex,
            // After the first-run name screen the default group is gone; the
            // official channel is the one every phone has.
            conversationId:
                _snapshot.conversations.any((c) => c.id == 'group:squad-bp42')
                    ? 'group:squad-bp42'
                    : 'channel:official',
            type: PacketType.sos,
            priority: QoSPriority.criticalP0,
            ttl: packet.ttl,
            hopCount: packet.hopCount,
            senderId: peerId,
            senderName: 'SOS URGENT (${sos.senderName})',
            text: _describeSos(sos, sosAt),
            timestamp: ts,
            verifiedEd25519: signatureVerified,
            encryptedE2EE: false,
            hopTrace: [sos.senderName, 'P0 Critical', 'Tu'],
          ),
        );
        break;

      case PacketType.zonePulse:
        final zp = WireCodec.decodeZonePulse(packet.payload);
        final pulseNow = _clock();
        if (_recordZoneObservation(
          zoneId: zp.zoneId,
          peerId: peerId,
          neighborCount: zp.neighborCount,
          now: pulseNow,
        )) {
          final updatedZones = _computeUpdatedZones(pulseNow);
          if (updatedZones != null) {
            _snapshot = _copySnapshot(zones: updatedZones);
          }
        }
        reportZoneVibe(zp.zoneId, isHype: zp.isHype);
        break;

      case PacketType.lostPhone:
        final lp = WireCodec.decodeLostPhonePayload(packet.payload);
        final targetHex = WireCodec.bytesToHex(lp.targetKeyId);
        final updatedFriends = _snapshot.friends
            .map(
              (f) => f.ephemeralIdHex == targetHex
                  ? f.copyWith(isLostPhone: lp.isLost, delta: lp.delta)
                  : f,
            )
            .toList();
        _snapshot = _copySnapshot(friends: updatedFriends);
        notifyListeners();
        break;

      case PacketType.friendHandshake:
        try {
          final hs = WireCodec.decodeFriendHandshakePayload(packet.payload);
          final myId = await _ensureE2eeReady();
          final mine = myId.publicIdentity;
          if (!constantTimeEquals(hs.targetKeyId, mine.keyId)) return;
          if (constantTimeEquals(hs.senderSignPub, mine.signPublicKey)) return;

          final senderPub = await PublicIdentity.fromKeys(
            dhPublicKey: hs.senderDhPub,
            signPublicKey: hs.senderSignPub,
          );
          final senderContact = Contact(name: hs.senderName, identity: senderPub);
          final friendId = 'f-${senderPub.keyIdHex}';
          if (_snapshot.friends
                  .any((f) => f.id == friendId || f.id == senderContact.id) ||
              _snapshot.pendingFriendRequests
                  .any((r) => r.contactId == senderContact.id)) {
            return;
          }
          final code = await safetyCode(mine, senderPub);
          final req = PendingFriendRequest(
            contactId: senderContact.id,
            name: senderContact.name,
            dhPublicKey: List<int>.from(hs.senderDhPub),
            signPublicKey: List<int>.from(hs.senderSignPub),
            safetyCode: code,
            receivedAt: DateTime.now(),
          );
          if (!_disposed) {
            _snapshot = _copySnapshot(
              pendingFriendRequests: [..._snapshot.pendingFriendRequests, req],
            );
            notifyListeners();
          }
        } catch (_) {
          return;
        }
        break;

      case PacketType.unfriend:
        if (!signatureVerified) return;
        try {
          final uf = WireCodec.decodeUnfriendPayload(packet.payload);
          final myId = await _ensureE2eeReady();
          final mine = myId.publicIdentity;
          final isForMe = uf.isAllFriends ||
              constantTimeEquals(uf.targetKeyId, mine.keyId) ||
              constantTimeEquals(uf.targetKeyId, _mySenderKeyId);
          if (!isForMe) return;
          await _applyRemoteUnfriend(packet.senderKeyIdHex);
        } catch (_) {
          return;
        }
        break;

      case PacketType.groupLeave:
        if (!signatureVerified) return;
        try {
          final gl = WireCodec.decodeGroupLeavePayload(packet.payload);
          await _applyRemoteGroupLeave(
            gl.conversationId,
            packet.senderKeyIdHex,
          );
        } catch (_) {
          return;
        }
        break;

      case PacketType.groupDelete:
        if (!signatureVerified) return;
        try {
          final gd = WireCodec.decodeGroupDeletePayload(packet.payload);
          final conv = _snapshot.conversations
              .where((c) =>
                  c.id == gd.conversationId && c.kind == ConversationKind.group)
              .firstOrNull;
          if (conv == null) return;
          if (conv.adminKeyIdHex == null ||
              conv.adminKeyIdHex!.toLowerCase() !=
                  packet.senderKeyIdHex.toLowerCase()) {
            return;
          }
          await _removeGroupLocally(gd.conversationId);
        } catch (_) {
          return;
        }
        break;
    }
  }

  Future<bool> _verifySelfSignedGroupLeave(WireMeshPacket packet) async {
    try {
      final gl = WireCodec.decodeGroupLeavePayload(packet.payload);
      final derivedId = await _crypto.computeSenderKeyId(gl.senderPublicKey);
      if (!constantTimeEquals(derivedId, packet.senderKeyId)) return false;
      return await _crypto.verifyPacketSignature(packet, gl.senderPublicKey);
    } catch (_) {
      return false;
    }
  }

  void _recordGroupMember(String conversationId, String memberId) {
    final idx = _snapshot.conversations.indexWhere(
      (c) => c.id == conversationId && c.kind == ConversationKind.group,
    );
    if (idx == -1) return;
    final conv = _snapshot.conversations[idx];
    final next = <String>{
      if (conv.memberIds.isEmpty) _snapshot.me.id,
      ...conv.memberIds,
      memberId,
    }.toList();
    if (next.length == conv.memberIds.length) return;
    final updated = [..._snapshot.conversations];
    updated[idx] = conv.copyWith(memberIds: next);
    _snapshot = _copySnapshot(conversations: updated);
  }

  Future<void> _applyRemoteUnfriend(String senderKeyIdHex) async {
    final friendId = 'f-$senderKeyIdHex';
    final contactId = 'c-$senderKeyIdHex';
    final dmId = 'dm:$friendId';
    final dmContactId = 'dm:$contactId';

    _qrContacts.remove(senderKeyIdHex);
    _qrContacts.remove(friendId);
    _qrContacts.remove(contactId);
    _friendPubKeys.remove(senderKeyIdHex);

    final nextFriends = _snapshot.friends
        .where((f) =>
            f.id != friendId &&
            f.id != contactId &&
            f.ephemeralIdHex != senderKeyIdHex)
        .toList();
    final nextConvs = _snapshot.conversations
        .where((c) => c.id != dmId && c.id != dmContactId)
        .toList();
    final nextMsgs = _snapshot.messages
        .where((m) => m.conversationId != dmId && m.conversationId != dmContactId)
        .toList();
    final nextPending = _snapshot.pendingFriendRequests
        .where((r) => r.contactId != contactId)
        .toList();

    if (!_disposed) {
      _snapshot = _copySnapshot(
        friends: nextFriends,
        conversations: nextConvs,
        messages: nextMsgs,
        pendingFriendRequests: nextPending,
      );
      notifyListeners();
    }

    try {
      await _keyVault.removeContact(contactId);
      await _keyVault.removeContact(friendId);
    } on Object catch (_) {}
    if (_initialized && !_disposed) {
      await _store.deleteFriend(friendId);
      await _store.deleteFriend(contactId);
      await _store.deleteConversation(dmId);
      await _store.deleteConversation(dmContactId);
    }
  }

  Future<void> _applyRemoteGroupLeave(
    String conversationId,
    String leaverKeyIdHex,
  ) async {
    final idx = _snapshot.conversations.indexWhere(
      (c) => c.id == conversationId && c.kind == ConversationKind.group,
    );
    if (idx == -1) return;

    final conv = _snapshot.conversations[idx];
    final leaverFriendId = 'f-$leaverKeyIdHex';
    final leaverContactId = 'c-$leaverKeyIdHex';
    final remaining = conv.memberIds
        .where((m) =>
            m != leaverFriendId &&
            m != leaverContactId &&
            m != leaverKeyIdHex)
        .toList();

    // If only 1 person (the local user) remains in the group, auto-delete it.
    if (remaining.length <= 1) {
      await _removeGroupLocally(conversationId);
      return;
    }

    final updated = [..._snapshot.conversations];
    updated[idx] = conv.copyWith(memberIds: remaining);
    if (!_disposed) {
      _snapshot = _copySnapshot(conversations: updated);
      notifyListeners();
    }
    if (_initialized && !_disposed) {
      await _store.upsertConversation(updated[idx]);
    }
  }

  Future<void> _broadcastSignedUnfriend({
    Uint8List? targetKeyId,
    SimpleKeyPair? signingKeyPair,
    Uint8List? senderKeyId,
  }) async {
    final kp = signingKeyPair ?? _myKeyPair;
    final sid = senderKeyId ?? _mySenderKeyId;
    if (!_initialized || _disposed || kp == null || sid.length != 4) return;
    final payload = WireCodec.encodeUnfriendPayload(targetKeyId: targetKeyId);
    final unsigned = WireMeshPacket(
      type: PacketType.unfriend,
      priority: QoSPriority.highP1,
      ttl: 6,
      hopCount: 0,
      msgIdBytes: _crypto.randomBytes(8),
      senderKeyId: Uint8List.fromList(sid),
      timestampSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      geoHint: _hiddenGeo,
      payload: payload,
    );
    final signed = await _crypto.signPacket(unsigned, kp);
    await _queueAndSendWirePacket(signed);
  }

  Future<void> _removeGroupLocally(String conversationId) async {
    _groupSquadKeys.remove(conversationId);
    if (!_disposed) {
      _snapshot = _copySnapshot(
        conversations: _snapshot.conversations
            .where((c) => c.id != conversationId)
            .toList(),
        messages: _snapshot.messages
            .where((m) => m.conversationId != conversationId)
            .toList(),
      );
      notifyListeners();
    }
    try {
      await _keyVault.removeSquad(conversationId);
    } on Object catch (_) {}
    if (_initialized && !_disposed) {
      await _store.deleteConversation(conversationId);
    }
  }

  Future<void> _broadcastSignedGroupLeave({
    required String conversationId,
    PacketType packetType = PacketType.groupLeave,
    SimpleKeyPair? signingKeyPair,
    Uint8List? senderPublicKey,
    Uint8List? senderKeyId,
  }) async {
    final kp = signingKeyPair ?? _myKeyPair;
    final pub = senderPublicKey ?? _myPubKey;
    final sid = senderKeyId ?? _mySenderKeyId;
    if (!_initialized ||
        _disposed ||
        kp == null ||
        pub.length != 32 ||
        sid.length != 4) {
      return;
    }
    final payload = packetType == PacketType.groupDelete
        ? WireCodec.encodeGroupDeletePayload(
            adminPublicKey: Uint8List.fromList(pub),
            conversationId: conversationId,
          )
        : WireCodec.encodeGroupLeavePayload(
            senderPublicKey: Uint8List.fromList(pub),
            conversationId: conversationId,
          );
    final unsigned = WireMeshPacket(
      type: packetType,
      priority: QoSPriority.highP1,
      ttl: 6,
      hopCount: 0,
      msgIdBytes: _crypto.randomBytes(8),
      senderKeyId: Uint8List.fromList(sid),
      timestampSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      geoHint: _hiddenGeo,
      payload: payload,
    );
    final signed = await _crypto.signPacket(unsigned, kp);
    await _queueAndSendWirePacket(signed);
  }

  Future<void> _maybePublishPosition() async {
    if (_disposed || !_initialized || _snapshot.me.ghostMode) return;
    if (_transport.connectedPeerCount == 0) return;
    if (!_positionThrottle.shouldSend(_snapshot.me.delta, _clock())) return;
    await publishEncryptedPosition();
  }

  @override
  Future<void> flushLastKnownLocation() async {
    if (_disposed || !_initialized || _snapshot.me.ghostMode) return;
    _positionThrottle.reset();
    await publishEncryptedPosition();
  }

  /// Sends this phone's position, encrypted with the squad key and personal X25519
  /// keys. Relays see a `squadLocation` / `directMessage` packet with a hidden
  /// geoHint and random-looking bytes. Nothing is sent in ghost mode, or with no
  /// neighbour to hear it (a stale position is not worth storing and forwarding later).
  @visibleForTesting
  Future<void> publishEncryptedPosition() async {
    if (_disposed || !_initialized || _snapshot.me.ghostMode) return;
    // Without a GPS fix the position is a default, not where the phone is.
    if (!hasLocationFix) return;
    if (_transport.connectedPeerCount == 0) return;
    final epoch = _rekeyEpoch;
    // The slot rotates with the 15-minute beacon id, so a stored position
    // cannot be followed for longer than a beacon.
    final slotBase = 'pos-${WireCodec.bytesToHex(await _crypto.computeEphemeralNodeId(
      _myIdentitySeed,
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
    ))}';
    if (_positionSlots.length > 256) _positionSlots.clear();
    final sentDelta = _snapshot.me.delta;
    _positionThrottle.markSent(sentDelta, _clock());

    final plain = WireCodec.encodePositionPlaintext(
      delta: sentDelta,
      batteryPct: _snapshot.telemetry.batteryPct,
      needsHelp: _snapshot.sos.active,
    );
    final stub = WireMeshPacket(
      type: PacketType.squadLocation,
      priority: QoSPriority.normalP2,
      ttl: 6,
      hopCount: 0,
      msgIdBytes: _crypto.randomBytes(8),
      senderKeyId: _mySenderKeyId,
      timestampSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      geoHint: _hiddenGeo,
      payload: Uint8List(0),
    );
    final enc = await _crypto.encryptSquadPayload(
      squadRootKey: _squadRootKey,
      plaintext: plain,
      aad: stub.aeadAad(),
    );
    final packet = WireMeshPacket(
      type: stub.type,
      priority: stub.priority,
      ttl: stub.ttl,
      hopCount: stub.hopCount,
      msgIdBytes: stub.msgIdBytes,
      senderKeyId: stub.senderKeyId,
      timestampSec: stub.timestampSec,
      geoHint: stub.geoHint,
      payload: enc,
    );
    if (_disposed || epoch != _rekeyEpoch) return;
    _positionSlots[packet.msgIdHex] = '$slotBase-s';
    _router.enqueueOutbound(packet);
    await _store.recordSeenMsgId(
      packet.msgIdHex,
      DateTime.now().millisecondsSinceEpoch,
    );

    // Also seal our live position with personal X25519 keys (`DmCipher`) for
    // every QR-exchanged 1-to-1 friend, so friends without a shared group key
    // still receive authenticated, encrypted positions on Map & Radar offline.
    await _ensureE2eeReady();
    final cipher = _dmCipher;
    if (cipher != null && _qrContacts.isNotEmpty) {
      var slotIndex = 0;
      for (final contact in _qrContacts.values.toList()) {
        if (_disposed || epoch != _rekeyEpoch) return;
        final sealed = await cipher.seal(
          recipient: contact.identity,
          plaintext: plain,
          priority: QoSPriority.normalP2,
          ttl: 6,
          geoHint: MeshPacket.unknownGeo,
        );
        final wire = WireMeshPacket.decode(sealed.encode());
        _positionSlots[wire.msgIdHex] = '$slotBase-d${slotIndex++}';
        _router.enqueueOutbound(wire);
        await _store.recordSeenMsgId(
          wire.msgIdHex,
          DateTime.now().millisecondsSinceEpoch,
        );
      }
    }

    await _flushOutboundQueue();
  }

  void _applyPersonalFriendPosition({
    required Contact sender,
    required WireMeshPacket packet,
    required ({GeoDelta4 delta, int batteryPct, bool needsHelp}) position,
  }) {
    if (_disposed) return;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (packet.timestampSec > nowSec + 120) return;
    final keyHex = sender.identity.keyIdHex;
    if (packet.timestampSec < (_lastPositionSec[keyHex] ?? 0)) return;

    final idx = _snapshot.friends.indexWhere(
      (f) => f.id == 'f-$keyHex' || f.id == sender.id || f.ephemeralIdHex == keyHex,
    );
    if (idx == -1) return;
    _lastPositionSec[keyHex] = packet.timestampSec;

    final friend = _snapshot.friends[idx];
    final updated = friend.copyWith(
      delta: position.delta,
      batteryPct: position.batteryPct,
      lastSeenAt: DateTime.fromMillisecondsSinceEpoch(packet.timestampSec * 1000),
      positionUpdatedAt:
          DateTime.fromMillisecondsSinceEpoch(packet.timestampSec * 1000),
      hops: packet.hopCount,
    );
    final friends = [..._snapshot.friends]..[idx] = updated;
    _snapshot = _copySnapshot(friends: friends);
    notifyListeners();
    unawaited(_store.upsertFriend(updated));
  }

  /// Moves a friend's marker from a decrypted position update. The sender is
  /// identified by the packet's senderKeyId (authenticated as AEAD data), not
  /// by the neighbour that handed us the packet: a friend relaying someone
  /// else's position must not move. Only for hopCount 0 is the neighbour the
  /// sender itself.
  void _applyFriendPosition(
    WireMeshPacket packet,
    String peerId,
    ({GeoDelta4 delta, int batteryPct, bool needsHelp}) position,
  ) {
    if (_disposed) return;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (packet.timestampSec > nowSec + 120) return; // from the future
    final keyHex = packet.senderKeyIdHex;
    if (keyHex == WireCodec.bytesToHex(_mySenderKeyId)) return;
    if (packet.timestampSec < (_lastPositionSec[keyHex] ?? 0)) return;

    final idx = _snapshot.friends.indexWhere((f) =>
        f.ephemeralIdHex == keyHex ||
        (packet.hopCount == 0 && f.id == peerId));
    if (idx == -1) return; // a squad member who is not a friend: ignore
    _lastPositionSec[keyHex] = packet.timestampSec;

    final friend = _snapshot.friends[idx];
    final updated = friend.copyWith(
      delta: position.delta,
      batteryPct: position.batteryPct,
      lastSeenAt: DateTime.fromMillisecondsSinceEpoch(packet.timestampSec * 1000),
      positionUpdatedAt:
          DateTime.fromMillisecondsSinceEpoch(packet.timestampSec * 1000),
      hops: packet.hopCount,
    );
    final friends = [..._snapshot.friends]..[idx] = updated;
    _snapshot = _copySnapshot(friends: friends);
    notifyListeners();
    unawaited(_store.upsertFriend(updated));
  }

  Future<bool> _verifySelfSignedSos(WireMeshPacket packet) async {
    final pub = WireCodec.sosSenderPublicKey(packet.payload);
    if (pub == null) return false;
    final keyId = await _crypto.computeSenderKeyId(pub);
    if (!constantTimeEquals(keyId, packet.senderKeyId)) return false;
    return _crypto.verifyPacketSignature(packet, pub);
  }

  String _resolvePeerName(String peerId, String senderKeyIdHex) {
    for (final f in _snapshot.friends) {
      if (f.id == peerId || f.ephemeralIdHex == senderKeyIdHex) return f.name;
    }
    return 'Node-$senderKeyIdHex';
  }

  Future<void> _publishLocalBeacon() async {
    if (_disposed) return;
    final unixSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final ephem = await _crypto.computeEphemeralNodeId(_myIdentitySeed, unixSec);
    final squadTag = await _crypto.computeSquadTag(_squadRootKey, ephem);
    // The beacon is broadcast in clear to anyone in Bluetooth range, so it
    // never carries coordinates. Friends get them from publishEncryptedPosition.
    const delta = _hiddenGeo;

    final frame = BeaconFrame(
      isSos: _snapshot.sos.active,
      isLostPhone: false,
      isRelayEligible: _snapshot.telemetry.relayRole == RelayRole.relay,
      flashSyncActive: _snapshot.me.flashSyncActive,
      isCharging: _snapshot.telemetry.isCharging,
      batteryBucket: BeaconFrame.batteryPctToBucket(_snapshot.telemetry.batteryPct),
      zoneId: _nearestZoneId(_snapshot.me.delta),
      ephemeralNodeId: ephem,
      geoDelta: delta,
      neighborCount: _snapshot.telemetry.activeBlePeers.clamp(0, 255),
      flashColorHue: (_snapshot.me.flashHue * 255 / 360).round().clamp(0, 255),
      squadTag: squadTag,
    );
    await _transport.updateLocalBeacon(frame.encode());
  }

  Future<void> _queueAndSendWirePacket(WireMeshPacket packet) async {
    if (_disposed) return;
    final raw = packet.encode();
    _router.enqueueOutbound(packet);
    await _store.recordSeenMsgId(
      packet.msgIdHex,
      DateTime.now().millisecondsSinceEpoch,
    );
    if (_disposed) return;
    await _store.enqueueOutboundPacket(
      StoredOutboundPacket(
        msgIdHex: packet.msgIdHex,
        priority: packet.priority,
        rawBytes: raw,
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (_disposed) return;
    await _flushOutboundQueue();
  }

  Future<void> _flushOutboundQueue() async {
    if (_disposed || !_initialized) return;
    final activePeers = _transport.connectedPeerCount;
    if (activePeers == 0) {
      // Sparse DTN Store-Carry-Forward: keep packets persisted in SQLite until
      // at least 1 neighbor enters BLE/Nearby range.
      return;
    }

    final policy = MeshRegimePolicy.forNeighbors(activePeers);
    final batch = _router.drainOutbound(maxCount: 6);
    if (batch.isEmpty) return;

    final peers = _snapshot.friends
        .map(
          (f) => PeerRouteHint(
            peerId: f.id,
            delta: f.delta,
            isRelayEligible: f.batteryPct >= policy.minRelayBatteryPct,
          ),
        )
        .toList();

    for (final pkt in batch) {
      if (_disposed) return; // the store is closed after dispose()
      final raw = pkt.encode();
      final selectedPeers = _router.selectForwardPeers(
        packet: pkt,
        myDelta: _snapshot.me.delta,
        peers: peers,
        maxFanout: policy.maxRelayFanout,
      );
      if (_transport.isNativeHardware ||
          selectedPeers.isEmpty ||
          pkt.priority == QoSPriority.criticalP0 ||
          pkt.priority == QoSPriority.highP1) {
        await _transport.broadcastPacket(
          raw,
          slot: _positionSlots.remove(pkt.msgIdHex),
        );
      } else {
        for (final target in selectedPeers) {
          await _transport.sendPacketToPeer(
            target.peerId,
            raw,
            slot: _positionSlots[pkt.msgIdHex],
          );
        }
      }
      if (_disposed) return;
      if (_disposed) return;
      await _store.deleteOutboundPacket(pkt.msgIdHex);
    }

    _snapshot = _copySnapshot(
      telemetry: _snapshot.telemetry.copyWith(
        seenCacheSize: _router.seenCacheSize,
        packetsForwarded: _router.packetsForwarded,
        packetsDeduped: _router.packetsDeduped,
        packetsRateLimited: _router.packetsRateLimited,
      ),
    );
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> _appendUiMessage(MeshMessage msg, {bool triggerNotify = true}) async {
    if (_disposed) return;
    if (_snapshot.messages.any((m) => m.msgId == msg.msgId)) return;

    await _store.saveMessage(msg);
    if (_disposed) return;

    final fromOther = msg.senderId != _snapshot.me.id;
    AppNotification? notif;
    if (fromOther && triggerNotify && _snapshot.me.notificationsEnabled) {
      notif = AppNotification(
        id: 'notif-${msg.msgId}',
        title: msg.senderName,
        body: msg.text,
        conversationId: msg.conversationId,
        isOfficial: msg.type == PacketType.officialAlert,
        isSos: msg.type == PacketType.sos,
        createdAt: DateTime.now(),
        read: false,
      );
      await _store.saveNotification(notif);
      if (_disposed) return;
      _scheduleBannerDismiss();
      LocalPushBridge.showPush(title: notif.title, body: notif.body);
    }

    // Re-read the latest _snapshot synchronously AFTER all awaits so
    // concurrent updates (e.g. _recordGroupMember or another incoming message)
    // are never overwritten by a stale pre-await copy.
    if (_snapshot.messages.any((m) => m.msgId == msg.msgId)) return;
    final updated = [..._snapshot.messages, msg]..sort((a, b) {
        if (a.priority != b.priority &&
            (a.priority == QoSPriority.criticalP0 ||
                b.priority == QoSPriority.criticalP0)) {
          return a.priority.index.compareTo(b.priority.index);
        }
        return a.timestamp.compareTo(b.timestamp);
      });

    final updatedConvs = _snapshot.conversations.map((c) {
      if (c.id == msg.conversationId && fromOther) {
        final nextC = c.copyWith(unreadCount: c.unreadCount + 1);
        unawaited(_store.upsertConversation(nextC));
        return nextC;
      }
      return c;
    }).toList();

    final nextBanner = notif ?? _snapshot.activeBanner;
    final nextNotifications = notif != null
        ? [notif, ..._snapshot.notifications]
        : _snapshot.notifications;

    _snapshot = _copySnapshot(
      conversations: updatedConvs,
      messages: updated,
      activeBanner: nextBanner,
      notifications: nextNotifications,
      telemetry: _snapshot.telemetry.copyWith(seenCacheSize: _router.seenCacheSize),
    );
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _scheduleBannerDismiss() {
    _bannerTimer?.cancel();
    if (!_autoTick) return;
    _bannerTimer = Timer(const Duration(milliseconds: 4500), dismissNotificationBanner);
  }

  @override
  void sendMessage(String conversationId, String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final convIdx =
        _snapshot.conversations.indexWhere((c) => c.id == conversationId);
    if (convIdx != -1 && _snapshot.conversations[convIdx].readOnly) return;

    unawaited(_sendEncryptedChatAsync(conversationId, trimmed, subtype: 0));
  }

  Future<void> _sendEncryptedChatAsync(
    String conversationId,
    String text, {
    required int subtype,
  }) async {
    final msgIdBytes = _crypto.randomBytes(8);
    final msgIdHex = WireCodec.bytesToHex(msgIdBytes);
    final packetType =
        subtype == 1 ? PacketType.squadLocation : PacketType.squadChat;

    await _appendUiMessage(
      MeshMessage(
        msgId: msgIdHex,
        conversationId: conversationId,
        type: packetType,
        priority: QoSPriority.normalP2,
        ttl: 6,
        hopCount: 0,
        senderId: _snapshot.me.id,
        senderName: 'Tu',
        text: text,
        timestamp: DateTime.now(),
        verifiedEd25519: false,
        encryptedE2EE: true,
        hopTrace: [
          subtype == 1 ? 'Tu (Smart Meeting)' : 'Tu (AES-256-GCM)',
          '${_snapshot.telemetry.activeBlePeers} peers',
        ],
      ),
    );

    if (!_initialized) return;

    // 1-to-1 E2EE DirectMessage (X25519 ephemeral + personal static auth) for QR contacts
    // (covers both normal chat subtype=0 and Smart Meeting location subtype=1).
    if ((subtype == 0 || subtype == 1) && conversationId.startsWith('dm:')) {
      final contactId = conversationId.substring(3);
      final keyHex = contactId.startsWith('f-') ? contactId.substring(2) : contactId;
      final contact = _qrContacts[keyHex] ?? _qrContacts[contactId];
      if (contact != null) {
        await _ensureE2eeReady();
        final cipher = _dmCipher;
        final maxTextBytes =
            subtype == 1 ? DmCipher.maxPlaintext - 2 : DmCipher.maxPlaintext;
        final rawText = WireCodec.encodeUtf8Bounded(text, maxTextBytes);
        final plainBytes = subtype == 1
            ? Uint8List.fromList([0, 1, ...rawText])
            : rawText;
        if (cipher != null) {
          final sealed = await cipher.seal(
            recipient: contact.identity,
            plaintext: plainBytes,
            priority: QoSPriority.normalP2,
            ttl: 8,
            geoHint: MeshPacket.unknownGeo,
            msgId: msgIdBytes,
          );
          await _queueAndSendWirePacket(WireMeshPacket.decode(sealed.encode()));
          return;
        }
      }
    }

    final plain = WireCodec.encodeSquadPlaintext(
      conversationId: conversationId,
      subtype: subtype,
      text: text,
    );
    final stub = WireMeshPacket(
      type: packetType,
      priority: QoSPriority.normalP2,
      ttl: 6,
      hopCount: 0,
      msgIdBytes: msgIdBytes,
      senderKeyId: _mySenderKeyId,
      timestampSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      // Plaintext header: never put the sender's position here.
      geoHint: _hiddenGeo,
      payload: Uint8List(0),
    );
    final rootKey = _groupSquadKeys[conversationId]?.rootKey ?? _squadRootKey;
    final enc = await _crypto.encryptSquadPayload(
      squadRootKey: rootKey,
      plaintext: plain,
      aad: stub.aeadAad(),
    );
    await _queueAndSendWirePacket(
      WireMeshPacket(
        type: stub.type,
        priority: stub.priority,
        ttl: stub.ttl,
        hopCount: stub.hopCount,
        msgIdBytes: stub.msgIdBytes,
        senderKeyId: stub.senderKeyId,
        timestampSec: stub.timestampSec,
        geoHint: stub.geoHint,
        payload: enc,
      ),
    );
  }

  @override
  void sendSquadMessage(String text) => sendMessage('group:squad-bp42', text);

  @override
  void sendQuickStatus(String conversationId, String status) =>
      sendMessage(conversationId, status);

  @override
  void markConversationRead(String conversationId) {
    _snapshot = _copySnapshot(
      conversations: _snapshot.conversations
          .map((c) => c.id == conversationId ? c.copyWith(unreadCount: 0) : c)
          .toList(),
      notifications: _snapshot.notifications
          .map((n) => n.conversationId == conversationId
              ? n.copyWith(read: true)
              : n)
          .toList(),
    );
    notifyListeners();
    if (_initialized) {
      for (final c in _snapshot.conversations) {
        if (c.id == conversationId) {
          unawaited(_store.upsertConversation(c));
        }
      }
      unawaited(_store.markConversationNotificationsRead(conversationId));
    }
  }

  @override
  String createGroup(String title) {
    final clean = title.trim().isEmpty ? 'Grup Nou' : title.trim();
    final id = 'group:${WireCodec.bytesToHex(_crypto.randomBytes(3))}';
    final newConv = Conversation(
      id: id,
      kind: ConversationKind.group,
      title: clean,
      subtitle: 'Grup privat · E2EE',
      avatarText: clean.length >= 2
          ? clean.substring(0, 2).toUpperCase()
          : clean.toUpperCase(),
      unreadCount: 0,
      memberIds: [_snapshot.me.id],
      adminKeyIdHex: _mySenderKeyId.length == 4
          ? WireCodec.bytesToHex(_mySenderKeyId)
          : null,
    );
    _snapshot = _copySnapshot(conversations: [newConv, ..._snapshot.conversations]);
    notifyListeners();
    unawaited(_initGroupKeyAsync(id, clean));
    if (_initialized) {
      unawaited(_store.upsertConversation(newConv));
    }
    return id;
  }

  Future<void> _initGroupKeyAsync(String conversationId, String title) async {
    final epoch = _rekeyEpoch;
    await _ensureE2eeReady();
    if (_disposed ||
        epoch != _rekeyEpoch ||
        !_snapshot.conversations.any((c) => c.id == conversationId)) {
      return;
    }
    if (_mySenderKeyId.length == 4) {
      final adminHex = WireCodec.bytesToHex(_mySenderKeyId);
      final idx =
          _snapshot.conversations.indexWhere((c) => c.id == conversationId);
      if (idx != -1 && _snapshot.conversations[idx].adminKeyIdHex == null) {
        final updated = [..._snapshot.conversations];
        updated[idx] = updated[idx].copyWith(adminKeyIdHex: adminHex);
        _snapshot = _copySnapshot(conversations: updated);
        if (_initialized) {
          unawaited(_store.upsertConversation(updated[idx]));
        }
        notifyListeners();
      }
    }
    final key = await SquadKey.fromRootKey(_squadRootKey);
    if (_disposed ||
        epoch != _rekeyEpoch ||
        !_snapshot.conversations.any((c) => c.id == conversationId)) {
      return;
    }
    _groupSquadKeys[conversationId] = key;
    try {
      await _keyVault.saveSquad(conversationId, key, name: title);
    } on Object catch (_) {}
  }

  @override
  void triggerSos({String description = ''}) {
    final note = description.trim();
    final medZones = _snapshot.zones
        .where((z) => z.kind == ZoneKind.medical || z.kind == ZoneKind.lostFound)
        .toList();
    var nearest = medZones.first;
    var bestDist = 1 << 30;
    for (final z in medZones) {
      final d = distanceMeters(_snapshot.me.delta, z.delta);
      if (d < bestDist) {
        bestDist = d;
        nearest = z;
      }
    }

    final delta = _snapshot.me.delta;
    final card = _snapshot.me.medicalCard;
    final msgIdBytes = _crypto.randomBytes(8);
    final sosId = 'sos-${WireCodec.bytesToHex(msgIdBytes.sublist(0, 4))}';
    final dxStr = delta.dx >= 0 ? '+${delta.dx}' : '${delta.dx}';
    final dyStr = delta.dy >= 0 ? '+${delta.dy}' : '${delta.dy}';

    final sosNotif = AppNotification(
      id: 'notif-$sosId',
      // The zones exist only on the Costinești map.
      title: isCostinestiMap ? 'SOS trimis către ${nearest.name}' : 'SOS trimis',
      body: isCostinestiMap
          ? 'Echipajul de prim ajutor (${bestDist}m) și prietenii tăi au primit poziția.'
          : 'Telefoanele din jur și prietenii tăi au primit poziția ta.',
      conversationId: 'group:squad-bp42',
      isOfficial: false,
      isSos: true,
      createdAt: DateTime.now(),
      read: false,
    );

    _snapshot = _copySnapshot(
      activeBanner: _snapshot.me.notificationsEnabled ? sosNotif : null,
      notifications: [sosNotif, ..._snapshot.notifications],
      sos: SosState(
        active: true,
        sentAt: DateTime.now(),
        lastPacketId: sosId,
        nearestSecurityZone: nearest.name,
        nearestSecurityDistM: bestDist,
        hopsToGateway: 2,
      ),
    );
    if (_snapshot.me.notificationsEnabled) {
      _scheduleBannerDismiss();
      LocalPushBridge.showPush(title: sosNotif.title, body: sosNotif.body);
    }

    unawaited(
      _appendUiMessage(
        MeshMessage(
          msgId: sosId,
          conversationId:
              _snapshot.conversations.any((c) => c.id == 'group:squad-bp42')
                  ? 'group:squad-bp42'
                  : 'channel:official',
          type: PacketType.sos,
          priority: QoSPriority.criticalP0,
          ttl: 12,
          hopCount: 0,
          senderId: _snapshot.me.id,
          senderName: 'SOS URGENT (Tu)',
          text:
              '${note.isEmpty ? '' : '„$note” • '}SOS @ (${dxStr}m, ${dyStr}m) • Grupa ${card.bloodType} • Alergii: ${card.allergies.isEmpty ? 'niciuna' : card.allergies}',
          timestamp: DateTime.now(),
          verifiedEd25519: true,
          encryptedE2EE: false,
          hopTrace: ['Tu (P0 Critical)', 'Ed25519 Signed', nearest.name],
        ),
        triggerNotify: false,
      ),
    );

    if (_initialized && _myKeyPair != null) {
      unawaited(_broadcastSignedSos(msgIdBytes, note));
    }
  }

  /// What the receiver of an SOS reads: who, where (distance and direction
  /// from this phone, nearest zone, coordinates) and the medical card.
  String _describeSos(
    ({
      String senderName,
      String bloodType,
      String allergies,
      String emergencyNote,
      String description,
    }) sos,
    GeoDelta4? at,
  ) {
    final parts = <String>['SOS'];
    if (sos.description.trim().isNotEmpty) {
      parts.add('„${sos.description.trim()}”');
    }
    if (at == null) {
      parts.add('poziție necunoscută');
    } else {
      final me = _snapshot.me.delta;
      parts.add(
          'la ${distanceMeters(me, at)} m spre ${cardinalDirection(bearingDegrees(me, at))}');
      FestivalZone? nearest;
      var best = 1 << 30;
      for (final z in _snapshot.zones) {
        final d = distanceMeters(at, z.delta);
        if (d < best) {
          best = d;
          nearest = z;
        }
      }
      // The zones exist only on the Costinești map.
      if (isCostinestiMap && nearest != null && best <= 150) {
        parts.add('lângă ${nearest.name} ($best m)');
      }
      final gps = deltaToLatLng(at);
      parts.add(
          'GPS ${gps.latitude.toStringAsFixed(5)}, ${gps.longitude.toStringAsFixed(5)}');
    }
    parts.add('Grupa ${sos.bloodType.isEmpty ? '?' : sos.bloodType}');
    parts.add('Alergii: ${sos.allergies.isEmpty ? 'niciuna' : sos.allergies}');
    if (sos.emergencyNote.trim().isNotEmpty) {
      parts.add('Notă: ${sos.emergencyNote.trim()}');
    }
    return parts.join(' • ');
  }

  Future<void> _broadcastSignedSos(Uint8List msgIdBytes, String description) async {
    final payload = WireCodec.encodeSosPayload(
      senderPublicKey: _myPubKey,
      senderName: _snapshot.me.fullName,
      bloodType: _snapshot.me.medicalCard.bloodType,
      allergies: _snapshot.me.medicalCard.allergies,
      emergencyNote: _snapshot.me.medicalCard.conditions,
      description: description,
    );
    final unsigned = WireMeshPacket(
      type: PacketType.sos,
      priority: QoSPriority.criticalP0,
      ttl: 12,
      hopCount: 0,
      msgIdBytes: msgIdBytes,
      senderKeyId: _mySenderKeyId,
      timestampSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      // Where the sender is, in clear and on purpose: whoever gets an SOS
      // must be able to find the person. It is the one packet that does this.
      geoHint: _snapshot.me.delta,
      payload: payload,
      signature: Uint8List(kEd25519SignatureBytes),
    );
    final signed = await _crypto.signPacket(unsigned, _myKeyPair!);
    await _queueAndSendWirePacket(signed);
    await _publishLocalBeacon();
  }

  @override
  void cancelSos() {
    _snapshot = _copySnapshot(sos: const SosState(active: false));
    notifyListeners();
    if (_initialized) {
      unawaited(_publishLocalBeacon());
    }
  }

  @override
  void toggleFindMeFlash([String? targetFriendId]) {
    final nextActive = !_snapshot.me.flashSyncActive;
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(flashSyncActive: nextActive),
      friends: _snapshot.friends
          .map((f) => targetFriendId == null || f.id == targetFriendId
              ? f.copyWith(flashSyncActive: nextActive)
              : f)
          .toList(),
    );
    notifyListeners();
    if (_initialized) {
      unawaited(_publishLocalBeacon());
    }
  }

  @override
  void toggleGhostMode() {
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(ghostMode: !_snapshot.me.ghostMode),
    );
    notifyListeners();
    if (_initialized) {
      unawaited(_persistIdentity());
      unawaited(_publishLocalBeacon());
      // Leaving ghost mode: let friends see you again right away.
      if (!_snapshot.me.ghostMode) {
        _positionThrottle.reset();
        unawaited(publishEncryptedPosition());
      }
    }
  }

  @override
  void toggleAutoBatterySaver() {
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(autoBatterySaver: !_snapshot.me.autoBatterySaver),
    );
    notifyListeners();
    if (_initialized) unawaited(_persistIdentity());
  }

  @override
  void toggleNotifications() {
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(
        notificationsEnabled: !_snapshot.me.notificationsEnabled,
      ),
    );
    notifyListeners();
    if (_initialized) unawaited(_persistIdentity());
  }

  @override
  void setLanguage(AppLanguage language) {
    if (_snapshot.me.language == language) return;
    _snapshot = _copySnapshot(me: _snapshot.me.copyWith(language: language));
    notifyListeners();
    if (_initialized) unawaited(_persistIdentity());
  }

  @override
  void dismissNotificationBanner() {
    if (_snapshot.activeBanner == null) return;
    _bannerTimer?.cancel();
    _snapshot = _copySnapshot(clearBanner: true);
    notifyListeners();
  }

  @override
  void markAllNotificationsRead() {
    _snapshot = _copySnapshot(
      notifications:
          _snapshot.notifications.map((n) => n.copyWith(read: true)).toList(),
    );
    notifyListeners();
    if (_initialized) unawaited(_store.markAllNotificationsRead());
  }

  @override
  void simulateIncomingMessage() {
    if (_initialized && _transport is LoopbackSimTransport) {
      final sim = _transport as LoopbackSimTransport;
      unawaited(
        sim.emitEncryptedSquadChat(
          peerIndex: 0,
          conversationId: 'dm:f-alex',
          text: 'Suntem pe stânga la Main Stage, hai încoace!',
        ),
      );
      return;
    }
    unawaited(
      _appendUiMessage(
        MeshMessage(
          msgId: 'in-${WireCodec.bytesToHex(_crypto.randomBytes(4))}',
          conversationId: 'dm:f-alex',
          type: PacketType.squadChat,
          priority: QoSPriority.normalP2,
          ttl: 5,
          hopCount: 2,
          senderId: 'f-alex',
          senderName: 'Alex',
          text: 'Suntem pe stânga la Main Stage, hai încoace!',
          timestamp: DateTime.now(),
          verifiedEd25519: false,
          encryptedE2EE: true,
          hopTrace: const ['Alex', 'Tu'],
        ),
      ),
    );
  }

  @override
  void proposeSmartMeeting(String conversationId, MeetingRecommendation rec) {
    final l10n = L10n(_snapshot.me.language);
    final meeting = ActiveMeeting(
      zoneName: rec.zoneName,
      delta: rec.delta,
      proposedBy: _snapshot.me.fullName,
      createdAt: DateTime.now(),
    );
    _snapshot = _copySnapshot(activeMeeting: meeting);
    notifyListeners();
    unawaited(
      _sendEncryptedChatAsync(
        conversationId,
        l10n.meetingProposedMsg(rec.zoneName, rec.avgDistM),
        subtype: 1,
      ),
    );
  }

  @override
  void clearActiveMeeting() {
    _snapshot = _copySnapshot(clearMeeting: true);
    notifyListeners();
  }

  @override
  void completeOnboarding({required String firstName, required String lastName}) {
    final cleanFirst = firstName.trim();
    final cleanLast = lastName.trim();
    if (cleanFirst.isEmpty || cleanLast.isEmpty) return;

    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(
        firstName: cleanFirst,
        lastName: cleanLast,
        needsOnboarding: false,
      ),
    );
    notifyListeners();
    if (_initialized) {
      unawaited(_persistIdentity());
      unawaited(_publishLocalBeacon());
      if (_transport.isNativeHardware) {
        unawaited(_startHardwareAfterOnboarding());
      }
    }
  }

  Future<void> _startHardwareAfterOnboarding() async {
    if (_disposed || !_initialized) return;
    await _transport.requestPermissions();
    if (_disposed) return;
    await _transport.start(displayName: _snapshot.me.fullName);
    await _publishLocalBeacon();
  }

  @override
  void removeFriend(String friendId) {
    final target =
        _snapshot.friends.where((f) => f.id == friendId).firstOrNull;
    if (target == null) return;

    final targetKeyId =
        _qrContacts[target.ephemeralIdHex]?.identity.keyId ??
            _tryParseHex4(target.ephemeralIdHex);
    final oldKp = _myKeyPair;
    final oldSenderKeyId = Uint8List.fromList(_mySenderKeyId);

    _qrContacts.remove(target.ephemeralIdHex);
    _qrContacts.remove(friendId);
    _friendPubKeys.remove(target.ephemeralIdHex);
    final dmId = 'dm:$friendId';

    _snapshot = _copySnapshot(
      friends: _snapshot.friends.where((f) => f.id != friendId).toList(),
      conversations:
          _snapshot.conversations.where((c) => c.id != dmId).toList(),
      messages:
          _snapshot.messages.where((m) => m.conversationId != dmId).toList(),
    );
    notifyListeners();

    unawaited(
      _removeFriendWithNoticeAsync(
        friendId: friendId,
        contactId: 'c-${target.ephemeralIdHex}',
        dmId: dmId,
        targetKeyId: targetKeyId,
        signingKeyPair: oldKp,
        senderKeyId: oldSenderKeyId,
      ),
    );
  }

  Uint8List? _tryParseHex4(String hex) {
    if (hex.length != 8) return null;
    try {
      return Uint8List.fromList([
        for (var i = 0; i < 8; i += 2)
          int.parse(hex.substring(i, i + 2), radix: 16),
      ]);
    } catch (_) {
      return null;
    }
  }

  Future<void> _removeFriendWithNoticeAsync({
    required String friendId,
    required String contactId,
    required String dmId,
    required Uint8List? targetKeyId,
    required SimpleKeyPair? signingKeyPair,
    required Uint8List senderKeyId,
  }) async {
    await _broadcastSignedUnfriend(
      targetKeyId: targetKeyId,
      signingKeyPair: signingKeyPair,
      senderKeyId: senderKeyId,
    );
    try {
      await _keyVault.removeContact(contactId);
      await _keyVault.removeContact(friendId);
    } on Object catch (_) {}
    if (_initialized && !_disposed) {
      await _store.deleteFriend(friendId);
      await _store.deleteConversation(dmId);
    }
  }

  @override
  bool isGroupAdmin(String conversationId) {
    final conv = _snapshot.conversations
        .where((c) => c.id == conversationId && c.kind == ConversationKind.group)
        .firstOrNull;
    if (conv == null || _mySenderKeyId.length != 4) return false;
    return conv.adminKeyIdHex == WireCodec.bytesToHex(_mySenderKeyId);
  }

  @override
  void deleteGroup(String conversationId) {
    if (!isGroupAdmin(conversationId)) return;
    final oldKp = _myKeyPair;
    final oldPub = Uint8List.fromList(_myPubKey);
    final oldSenderKeyId = Uint8List.fromList(_mySenderKeyId);

    _groupSquadKeys.remove(conversationId);
    _snapshot = _copySnapshot(
      conversations: _snapshot.conversations
          .where((c) => c.id != conversationId)
          .toList(),
      messages: _snapshot.messages
          .where((m) => m.conversationId != conversationId)
          .toList(),
    );
    notifyListeners();
    unawaited(
      _leaveGroupWithNoticeAsync(
        conversationId: conversationId,
        packetType: PacketType.groupDelete,
        signingKeyPair: oldKp,
        senderPublicKey: oldPub,
        senderKeyId: oldSenderKeyId,
      ),
    );
  }

  @override
  void leaveGroup(String conversationId) {
    final target = _snapshot.conversations
        .where((c) => c.id == conversationId && c.kind == ConversationKind.group)
        .firstOrNull;
    if (target == null) return;

    final oldKp = _myKeyPair;
    final oldPub = Uint8List.fromList(_myPubKey);
    final oldSenderKeyId = Uint8List.fromList(_mySenderKeyId);

    _groupSquadKeys.remove(conversationId);
    _snapshot = _copySnapshot(
      conversations: _snapshot.conversations
          .where((c) => c.id != conversationId)
          .toList(),
      messages: _snapshot.messages
          .where((m) => m.conversationId != conversationId)
          .toList(),
    );
    notifyListeners();
    unawaited(
      _leaveGroupWithNoticeAsync(
        conversationId: conversationId,
        signingKeyPair: oldKp,
        senderPublicKey: oldPub,
        senderKeyId: oldSenderKeyId,
      ),
    );
  }

  Future<void> _leaveGroupWithNoticeAsync({
    required String conversationId,
    PacketType packetType = PacketType.groupLeave,
    required SimpleKeyPair? signingKeyPair,
    required Uint8List senderPublicKey,
    required Uint8List senderKeyId,
  }) async {
    await _broadcastSignedGroupLeave(
      conversationId: conversationId,
      packetType: packetType,
      signingKeyPair: signingKeyPair,
      senderPublicKey: senderPublicKey,
      senderKeyId: senderKeyId,
    );
    try {
      await _keyVault.removeSquad(conversationId);
    } on Object catch (_) {}
    if (_initialized && !_disposed) {
      await _store.deleteConversation(conversationId);
    }
  }

  @override
  void disconnectAllFriends() {
    final groupIds = _snapshot.conversations
        .where((c) => c.kind == ConversationKind.group)
        .map((c) => c.id)
        .toList();
    if (_snapshot.friends.isEmpty && groupIds.isEmpty) return;

    final hadFriends = _snapshot.friends.isNotEmpty;
    final oldKp = _myKeyPair;
    final oldPub = Uint8List.fromList(_myPubKey);
    final oldSenderKeyId = Uint8List.fromList(_mySenderKeyId);
    final contactIds = [
      for (final c in _qrContacts.values) c.id,
      ..._qrContacts.keys,
    ];
    final officialOnly = _snapshot.conversations
        .where((c) => c.id == 'channel:official')
        .toList();
    _qrContacts.clear();
    _friendPubKeys.clear();
    _groupSquadKeys.clear();
    _rekeyEpoch++;
    _router.resetAllState();

    _snapshot = _copySnapshot(
      friends: const [],
      conversations: officialOnly,
      messages: _snapshot.messages
          .where((m) => m.conversationId == 'channel:official')
          .toList(),
      notifications: const [],
      clearBanner: true,
      clearMeeting: true,
      telemetry: _snapshot.telemetry.copyWith(seenCacheSize: 0),
    );
    notifyListeners();
    unawaited(
      _disconnectAllPersistenceAsync(
        contactIds: contactIds,
        groupIds: groupIds,
        hadFriends: hadFriends,
        signingKeyPair: oldKp,
        senderPublicKey: oldPub,
        senderKeyId: oldSenderKeyId,
      ),
    );
  }

  Future<void> _disconnectAllPersistenceAsync({
    required List<String> contactIds,
    required List<String> groupIds,
    required bool hadFriends,
    required SimpleKeyPair? signingKeyPair,
    required Uint8List senderPublicKey,
    required Uint8List senderKeyId,
  }) async {
    if (hadFriends) {
      await _broadcastSignedUnfriend(
        targetKeyId: null,
        signingKeyPair: signingKeyPair,
        senderKeyId: senderKeyId,
      );
    }
    for (final gid in groupIds) {
      await _broadcastSignedGroupLeave(
        conversationId: gid,
        signingKeyPair: signingKeyPair,
        senderPublicKey: senderPublicKey,
        senderKeyId: senderKeyId,
      );
    }
    for (final id in contactIds) {
      try {
        await _keyVault.removeContact(id);
      } on Object catch (_) {}
    }
    for (final gid in groupIds) {
      try {
        await _keyVault.removeSquad(gid);
      } on Object catch (_) {}
    }
    if (_initialized && !_disposed) {
      await _store.wipeAllHistoryAndKeys();
      for (final c in _snapshot.conversations) {
        await _store.upsertConversation(c);
      }
    }
  }

  @override
  void updateProfile({required String firstName, required String lastName}) {
    final cleanFirst =
        firstName.trim().isEmpty ? _snapshot.me.firstName : firstName.trim();
    final cleanLast =
        lastName.trim().isEmpty ? _snapshot.me.lastName : lastName.trim();
    if (cleanFirst.isEmpty || cleanLast.isEmpty) return;
    if (cleanFirst == _snapshot.me.firstName &&
        cleanLast == _snapshot.me.lastName &&
        !_snapshot.me.needsOnboarding) {
      return;
    }

    // Capture old signing identity & connections so we can notify friends
    // and groups BEFORE rotating our keys.
    final hadFriends = _snapshot.friends.isNotEmpty;
    final oldGroupIds = _snapshot.conversations
        .where((c) => c.kind == ConversationKind.group)
        .map((c) => c.id)
        .toList();
    final oldKp = _myKeyPair;
    final oldPub = Uint8List.fromList(_myPubKey);
    final oldSenderKeyId = Uint8List.fromList(_mySenderKeyId);

    final officialOnly = _snapshot.conversations
        .where((c) => c.id == 'channel:official')
        .toList();
    _qrContacts.clear();
    _friendPubKeys.clear();
    _groupSquadKeys.clear();
    _squadRootKey = _crypto.randomBytes(32);
    _rekeyEpoch++;
    final rekeyEpoch = _rekeyEpoch;
    _positionThrottle.reset();
    _router.resetAllState();

    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(
        firstName: cleanFirst,
        lastName: cleanLast,
        needsOnboarding: false,
      ),
      friends: const [],
      conversations: officialOnly,
      messages: const [],
      notifications: const [],
      clearBanner: true,
      clearMeeting: true,
      sos: const SosState(active: false),
      telemetry: _snapshot.telemetry.copyWith(seenCacheSize: 0),
    );
    notifyListeners();
    if (_initialized) {
      unawaited(
        _burnAndRekeyAsync(
          cleanFirst,
          cleanLast,
          epoch: rekeyEpoch,
          hadFriends: hadFriends,
          oldGroupIds: oldGroupIds,
          oldSigningKeyPair: oldKp,
          oldPublicKey: oldPub,
          oldSenderKeyId: oldSenderKeyId,
        ),
      );
    }
  }

  Future<void> _burnAndRekeyAsync(
    String firstName,
    String lastName, {
    required int epoch,
    bool hadFriends = false,
    List<String> oldGroupIds = const [],
    SimpleKeyPair? oldSigningKeyPair,
    Uint8List? oldPublicKey,
    Uint8List? oldSenderKeyId,
  }) async {
    // 1. Broadcast signed unfriend + groupLeave using OLD identity BEFORE wiping keys,
    // so previous friends drop us from their friends list & groups!
    if (hadFriends && oldSigningKeyPair != null && oldSenderKeyId != null) {
      await _broadcastSignedUnfriend(
        targetKeyId: null,
        signingKeyPair: oldSigningKeyPair,
        senderKeyId: oldSenderKeyId,
      );
    }
    if (oldSigningKeyPair != null &&
        oldPublicKey != null &&
        oldSenderKeyId != null) {
      for (final gid in oldGroupIds) {
        await _broadcastSignedGroupLeave(
          conversationId: gid,
          signingKeyPair: oldSigningKeyPair,
          senderPublicKey: oldPublicKey,
          senderKeyId: oldSenderKeyId,
        );
      }
    }
    if (_disposed) return;
    final newSeed = _crypto.randomBytes(32);
    final newKp = await _crypto.keyPairFromSeed(newSeed);
    final newPub = await _crypto.publicKeyBytes(newKp);
    final newKeyId = await _crypto.computeSenderKeyId(newPub);
    final newSquadKey = _crypto.randomBytes(32);
    if (_disposed || epoch != _rekeyEpoch) return;
    final keyHex = WireCodec.bytesToHex(newKeyId);
    final newUserId = 'me-$keyHex';
    final newSquadCode =
        'BP26-NEON-${WireCodec.bytesToHex(newKeyId.sublist(0, 2)).toUpperCase()}';

    _myIdentitySeed = newSeed;
    _myKeyPair = newKp;
    _myPubKey = newPub;
    _mySenderKeyId = newKeyId;
    _squadRootKey = newSquadKey;
    _qrContacts.clear();
    _groupSquadKeys.clear();
    _lastPositionSec.clear();
    _e2eeIdentity = null;
    _e2eeInitFuture = null;
    try {
      await _keyVault.wipe();
    } on Object catch (_) {}
    final freshQrId = Identity.fromSeeds(
      dhSeed: Uint8List.fromList(
        await Hkdf(hmac: Hmac.sha256(), outputLength: 32)
            .deriveKey(
              secretKey: SecretKey(_myIdentitySeed),
              nonce: const <int>[],
              info: utf8.encode('crowdhops-x25519-from-identity-v1'),
            )
            .then((k) => k.extractBytes()),
      ),
      signSeed: _myIdentitySeed,
    );
    _e2eeIdentity = await freshQrId;
    _dmCipher = DmCipher(_e2eeIdentity!);

    await _store.wipeAllHistoryAndKeys();
    for (final c in _snapshot.conversations) {
      await _store.upsertConversation(c);
    }

    final unixSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final newEphem = await _crypto.computeEphemeralNodeId(_myIdentitySeed, unixSec);

    _snapshot = _copySnapshot(
      me: LocalUserState(
        id: newUserId,
        firstName: firstName,
        lastName: lastName,
        delta: _snapshot.me.delta,
        headingDeg: _snapshot.me.headingDeg,
        ghostMode: _snapshot.me.ghostMode,
        autoBatterySaver: _snapshot.me.autoBatterySaver,
        notificationsEnabled: _snapshot.me.notificationsEnabled,
        language: _snapshot.me.language,
        flashSyncActive: _snapshot.me.flashSyncActive,
        flashHue: _snapshot.me.flashHue,
        squadCode: newSquadCode,
        medicalCard: _snapshot.me.medicalCard,
      ),
      telemetry: _snapshot.telemetry.copyWith(
        ephemeralIdHex: WireCodec.bytesToHex(newEphem),
        seenCacheSize: 0,
      ),
    );
    await _persistIdentity();
    await _publishLocalBeacon();
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void notifyLostItemFoundByName() {
    final full = _snapshot.me.fullName;
    final text =
        '$full, un obiect pierdut pe numele tău (portofel / act) a fost predat la cortul Lost & Found (lângă Intrare). Te așteptăm cu buletinul!';
    if (_initialized && _transport is LoopbackSimTransport) {
      unawaited(
        (_transport as LoopbackSimTransport).emitOfficialAlertPacket(
          text: text,
          subtype: 1,
        ),
      );
      return;
    }
    injectOfficialAlert(text);
  }

  @override
  void toggleLostPhone(String friendId) {
    final idx = _snapshot.friends.indexWhere((f) => f.id == friendId);
    if (idx == -1) return;
    final target = _snapshot.friends[idx];
    final nextLost = !target.isLostPhone;

    // Private AirTag BLE status: never broadcast to Squad group chat.
    _snapshot = _copySnapshot(
      friends: _snapshot.friends
          .map((f) => f.id == friendId ? f.copyWith(isLostPhone: nextLost) : f)
          .toList(),
    );
    notifyListeners();
    if (_initialized) {
      unawaited(_store.upsertFriend(_snapshot.friends[idx]));
    }
  }

  @override
  void reportZoneVibe(int zoneId, {required bool isHype}) {
    final idx = _snapshot.zones.indexWhere((z) => z.id == zoneId);
    if (idx == -1) return;
    _snapshot = _copySnapshot(
      zones: _snapshot.zones
          .map(
            (z) => z.id == zoneId
                ? z.copyWith(
                    hypeVotes: isHype ? z.hypeVotes + 1 : z.hypeVotes,
                    crowdedVotes: isHype ? z.crowdedVotes : z.crowdedVotes + 1,
                    estimatedWaitMin:
                        isHype ? z.estimatedWaitMin : z.estimatedWaitMin + 2,
                  )
                : z,
          )
          .toList(),
    );
    notifyListeners();
  }

  @override
  void updateMedicalCard(MedicalCard card) {
    _snapshot = _copySnapshot(me: _snapshot.me.copyWith(medicalCard: card));
    notifyListeners();
    if (_initialized) unawaited(_persistIdentity());
  }

  @override
  void setBatteryPct(int pct) {
    final clamped = pct.clamp(0, 100);
    final prevRole = _snapshot.telemetry.relayRole;
    final nextRole = _snapshot.me.autoBatterySaver
        ? computeRelayRole(
            clamped,
            _snapshot.telemetry.isCharging,
            prevRole,
          )
        : RelayRole.relay;
    _snapshot = _copySnapshot(
      telemetry: _snapshot.telemetry.copyWith(
        batteryPct: clamped,
        relayRole: nextRole,
      ),
    );
    notifyListeners();
    if (_initialized) {
      unawaited(_publishLocalBeacon());
      // Entering Last Breath (<= 15%): send final position immediately before battery dies.
      if (nextRole == RelayRole.lastBreath &&
          prevRole != RelayRole.lastBreath) {
        unawaited(flushLastKnownLocation());
      }
    }
  }

  @override
  void setCharging(bool charging) {
    final nextRole = _snapshot.me.autoBatterySaver
        ? computeRelayRole(
            _snapshot.telemetry.batteryPct,
            charging,
            _snapshot.telemetry.relayRole,
          )
        : RelayRole.relay;
    _snapshot = _copySnapshot(
      telemetry: _snapshot.telemetry.copyWith(
        isCharging: charging,
        relayRole: nextRole,
      ),
    );
    notifyListeners();
    if (_initialized) unawaited(_publishLocalBeacon());
  }

  @override
  void setHeadingDeg(double deg) {
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(headingDeg: (deg % 360 + 360) % 360),
    );
    notifyListeners();
  }

  @override
  void setMyDelta(GeoDelta4 delta) {
    _hasLocationFix = true;
    final clamped = clampGeoDelta4(delta.dx, delta.dy);
    String? nearestAnchorName;
    var bestAnchorDist = 45;
    for (final z in _snapshot.zones) {
      if (!z.hasAnchorBeacon) continue;
      final d = distanceMeters(clamped, z.delta);
      if (d < bestAnchorDist) {
        bestAnchorDist = d;
        nearestAnchorName = '${z.name} Beacon';
      }
    }
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(delta: clamped),
      telemetry: _snapshot.telemetry.copyWith(
        anchorCorrected: nearestAnchorName != null,
        nearestAnchorName: nearestAnchorName,
        clearAnchorName: nearestAnchorName == null,
      ),
    );
    notifyListeners();
    if (_initialized) {
      unawaited(_publishLocalBeacon());
      if (!_snapshot.me.ghostMode) {
        if (_positionThrottle.shouldSend(clamped, _clock())) {
          unawaited(publishEncryptedPosition());
        } else {
          // A move inside the minimum interval goes out as soon as it ends,
          // not at the next heartbeat.
          _positionSoonTimer ??= Timer(_positionThrottle.minInterval, () {
            _positionSoonTimer = null;
            unawaited(_maybePublishPosition());
          });
        }
      }
    }
  }

  @override
  void setNetworkMode(NetworkMode mode) {
    _snapshot = _copySnapshot(
      telemetry: _snapshot.telemetry.copyWith(networkMode: mode),
    );
    notifyListeners();
  }

  @override
  void injectOfficialAlert(String text, {bool spoofed = false}) {
    unawaited(_injectOfficialAlertAsync(text, spoofed: spoofed));
  }

  Future<void> _injectOfficialAlertAsync(String text, {bool spoofed = false}) async {
    if (_initialized && _transport is LoopbackSimTransport) {
      await (_transport as LoopbackSimTransport).emitOfficialAlertPacket(
        text: text,
        spoofed: spoofed,
      );
      return;
    }

    if (spoofed) {
      _router.packetsRateLimited++;
      _snapshot = _copySnapshot(
        telemetry: _snapshot.telemetry.copyWith(
          packetsRateLimited: _router.packetsRateLimited,
        ),
      );
      notifyListeners();
      return;
    }

    await _appendUiMessage(
      MeshMessage(
        msgId: 'org-${WireCodec.bytesToHex(_crypto.randomBytes(4))}',
        conversationId: 'channel:official',
        type: PacketType.officialAlert,
        priority: QoSPriority.highP1,
        ttl: 10,
        hopCount: 1,
        senderId: 'org-bp-root',
        senderName: 'Beach, Please! Official & SOS',
        text: text,
        timestamp: DateTime.now(),
        verifiedEd25519: true,
        encryptedE2EE: false,
        hopTrace: const ['Organizer Key (Ed25519)', 'Gateway-Stage', 'Tu'],
      ),
    );
  }

  @override
  void stepSimulation() {
    if (_initialized && _transport is LoopbackSimTransport) {
      unawaited((_transport as LoopbackSimTransport).emitBeaconWave());
      return;
    }
    final now = DateTime.now();
    final movedFriends = <FriendNode>[];
    for (var i = 0; i < _snapshot.friends.length; i++) {
      final f = _snapshot.friends[i];
      if (f.isLostPhone || f.batteryPct <= 10) {
        movedFriends.add(f);
        continue;
      }
      final angle = i * 2.1 + now.second * 0.4;
      movedFriends.add(
        f.copyWith(
          delta: clampGeoDelta4(
            f.delta.dx + (math.cos(angle) * 3).round(),
            f.delta.dy + (math.sin(angle) * 3).round(),
          ),
          lastSeenAt: now.subtract(Duration(seconds: (i + 1) * 2)),
        ),
      );
    }
    _snapshot = _copySnapshot(friends: movedFriends);
    notifyListeners();
  }

  Future<void> _persistIdentity() async {
    if (!_initialized) return;
    await _store.saveIdentity(
      StoredIdentity(
        userId: _snapshot.me.id,
        identitySeed: _myIdentitySeed,
        signingPubKey: _myPubKey,
        squadRootKey: _squadRootKey,
        squadId: _snapshot.me.squadCode,
        firstName: _snapshot.me.firstName,
        lastName: _snapshot.me.lastName,
        language: _snapshot.me.language,
        ghostMode: _snapshot.me.ghostMode,
        autoBatterySaver: _snapshot.me.autoBatterySaver,
        notificationsEnabled: _snapshot.me.notificationsEnabled,
        medicalCard: _snapshot.me.medicalCard,
      ),
    );
  }

  MeshSnapshot _copySnapshot({
    LocalUserState? me,
    List<FriendNode>? friends,
    List<FestivalZone>? zones,
    List<Conversation>? conversations,
    List<MeshMessage>? messages,
    AppNotification? activeBanner,
    bool clearBanner = false,
    List<AppNotification>? notifications,
    ActiveMeeting? activeMeeting,
    bool clearMeeting = false,
    SosState? sos,
    MeshTelemetry? telemetry,
    List<PendingFriendRequest>? pendingFriendRequests,
  }) {
    return MeshSnapshot(
      me: me ?? _snapshot.me,
      friends: friends ?? _snapshot.friends,
      zones: zones ?? _snapshot.zones,
      conversations: conversations ?? _snapshot.conversations,
      messages: messages ?? _snapshot.messages,
      activeBanner:
          clearBanner ? null : (activeBanner ?? _snapshot.activeBanner),
      notifications: notifications ?? _snapshot.notifications,
      activeMeeting:
          clearMeeting ? null : (activeMeeting ?? _snapshot.activeMeeting),
      sos: sos ?? _snapshot.sos,
      telemetry: telemetry ?? _snapshot.telemetry,
      pendingFriendRequests:
          pendingFriendRequests ?? _snapshot.pendingFriendRequests,
    );
  }

  MeshSnapshot _buildInitialSeedSnapshot() {
    final now = DateTime.now();
    final officialAlertMsg = MeshMessage(
      msgId: 'official-01',
      conversationId: 'channel:official',
      type: PacketType.officialAlert,
      priority: QoSPriority.highP1,
      ttl: 8,
      hopCount: 2,
      senderId: 'org-bp-root',
      senderName: 'Beach, Please! Official & SOS',
      text:
          'Alertă meteo: rafale de vânt dinspre mare în următoarele 20 min. Evitați structurile înalte și urmați indicațiile echipelor de siguranță.',
      timestamp: now.subtract(const Duration(minutes: 3)),
      verifiedEd25519: true,
      encryptedE2EE: false,
      hopTrace: const ['Gateway-Main', 'Relay-7f02', 'Tu'],
    );
    final initialMessages = _requireOnboarding
        ? <MeshMessage>[officialAlertMsg]
        : <MeshMessage>[
            officialAlertMsg,
            MeshMessage(
              msgId: 'chat-01',
              conversationId: 'group:squad-bp42',
              type: PacketType.squadChat,
              priority: QoSPriority.normalP2,
              ttl: 5,
              hopCount: 2,
              senderId: 'f-alex',
              senderName: 'Alex',
              text: 'Suntem în fața turnului stânga, lângă luminile neon.',
              timestamp: now.subtract(const Duration(seconds: 75)),
              verifiedEd25519: false,
              encryptedE2EE: true,
              hopTrace: const ['Alex', 'Relay-c812', 'Tu'],
            ),
            MeshMessage(
              msgId: 'chat-02',
              conversationId: 'group:squad-bp42',
              type: PacketType.squadChat,
              priority: QoSPriority.normalP2,
              ttl: 5,
              hopCount: 3,
              senderId: 'f-mara',
              senderName: 'Mara',
              text:
                  'Nu veniți la Bar #1 (coadă ~26m). La Bar #4 merge în 3 minute.',
              timestamp: now.subtract(const Duration(seconds: 35)),
              verifiedEd25519: false,
              encryptedE2EE: true,
              hopTrace: const ['Mara', 'Relay-11aa', 'Relay-7f02', 'Tu'],
            ),
            MeshMessage(
              msgId: 'dm-alex-1',
              conversationId: 'dm:f-alex',
              type: PacketType.squadChat,
              priority: QoSPriority.normalP2,
              ttl: 5,
              hopCount: 1,
              senderId: 'f-alex',
              senderName: 'Alex',
              text: 'Îți țin loc lângă gard, dă-mi ping când vii!',
              timestamp: now.subtract(const Duration(seconds: 48)),
              verifiedEd25519: false,
              encryptedE2EE: true,
              hopTrace: const ['Alex', 'Tu'],
            ),
            MeshMessage(
              msgId: 'dm-mara-1',
              conversationId: 'dm:f-mara',
              type: PacketType.squadChat,
              priority: QoSPriority.normalP2,
              ttl: 5,
              hopCount: 2,
              senderId: 'me-local',
              senderName: 'Tu',
              text: 'Ia-mi și mie o apă dacă e liber la Bar #4 🙏',
              timestamp: now.subtract(const Duration(seconds: 95)),
              verifiedEd25519: false,
              encryptedE2EE: true,
              hopTrace: const ['Tu', 'Mara'],
            ),
          ];

    return MeshSnapshot(
      me: LocalUserState(
        id: 'me-local',
        firstName: _requireOnboarding ? '' : 'Andrei',
        lastName: _requireOnboarding ? '' : 'Popescu',
        delta: const GeoDelta4(dx: -35, dy: -15),
        headingDeg: 18,
        ghostMode: false,
        autoBatterySaver: true,
        notificationsEnabled: true,
        language: AppLanguage.ro,
        flashSyncActive: false,
        flashHue: 155,
        squadCode: 'BP26-NEON-7C4D',
        medicalCard: _requireOnboarding
            ? const MedicalCard(
                bloodType: '',
                allergies: '',
                conditions: '',
                emergencyContact: '',
              )
            : const MedicalCard(
                bloodType: 'A+',
                allergies: 'Penicilină',
                conditions: 'Astm ușor (inhalator în rucsac)',
                emergencyContact: 'Alex (+40 722 000 112)',
              ),
        needsOnboarding: _requireOnboarding,
      ),
      friends: _requireOnboarding
          ? const []
          : [
              FriendNode(
                id: 'f-alex',
                name: 'Alex',
                ephemeralIdHex: 'a94f12c0',
                delta: const GeoDelta4(dx: -115, dy: -65),
                batteryPct: 64,
                lastSeenAt: now.subtract(const Duration(seconds: 4)),
                hops: 2,
                rssi: -71,
                isLostPhone: false,
                flashSyncActive: false,
                flashHue: 155,
                quickStatus: 'Față Main Stage — stânga',
              ),
              FriendNode(
                id: 'f-mara',
                name: 'Mara',
                ephemeralIdHex: '3b81e704',
                delta: const GeoDelta4(dx: 135, dy: 85),
                batteryPct: 48,
                lastSeenAt: now.subtract(const Duration(seconds: 11)),
                hops: 3,
                rssi: -82,
                isLostPhone: false,
                flashSyncActive: false,
                flashHue: 155,
                quickStatus: 'La Bar #4, e liber!',
              ),
              FriendNode(
                id: 'f-vlad',
                name: 'Vlad',
                ephemeralIdHex: '7f02c9d1',
                delta: const GeoDelta4(dx: 20, dy: 15),
                batteryPct: 12,
                lastSeenAt: now.subtract(const Duration(seconds: 28)),
                hops: 1,
                rssi: -63,
                isLostPhone: false,
                flashSyncActive: false,
                flashHue: 155,
                quickStatus: 'Baterie critică (12%)',
                lastBreathNote: 'Lângă turnul de sunet',
              ),
            ],
      zones: [
        FestivalZone(
          id: 1,
          name: 'Main Stage',
          kind: ZoneKind.stage,
          delta: const GeoDelta4(dx: -135, dy: -75),
          neighborDensity: _requireOnboarding ? 0 : 242,
          estimatedWaitMin: _requireOnboarding ? 0 : 0,
          hypeVotes: _requireOnboarding ? 0 : 184,
          crowdedVotes: _requireOnboarding ? 0 : 61,
          hasAnchorBeacon: true,
        ),
        FestivalZone(
          id: 2,
          name: 'Essence Stage',
          kind: ZoneKind.stage,
          delta: const GeoDelta4(dx: -30, dy: 165),
          neighborDensity: _requireOnboarding ? 0 : 138,
          estimatedWaitMin: 0,
          hypeVotes: _requireOnboarding ? 0 : 92,
          crowdedVotes: _requireOnboarding ? 0 : 14,
          hasAnchorBeacon: true,
        ),
        FestivalZone(
          id: 3,
          name: 'Bar Central #1',
          kind: ZoneKind.bar,
          delta: const GeoDelta4(dx: 25, dy: 25),
          neighborDensity: _requireOnboarding ? 0 : 175,
          estimatedWaitMin: _requireOnboarding ? 0 : 26,
          hypeVotes: _requireOnboarding ? 0 : 11,
          crowdedVotes: _requireOnboarding ? 0 : 48,
          hasAnchorBeacon: true,
        ),
        FestivalZone(
          id: 4,
          name: 'Bar Nord #4',
          kind: ZoneKind.bar,
          delta: const GeoDelta4(dx: 145, dy: 95),
          neighborDensity: _requireOnboarding ? 0 : 34,
          estimatedWaitMin: _requireOnboarding ? 0 : 3,
          hypeVotes: _requireOnboarding ? 0 : 29,
          crowdedVotes: _requireOnboarding ? 0 : 4,
          hasAnchorBeacon: true,
        ),
        FestivalZone(
          id: 5,
          name: 'Cort Prim Ajutor',
          kind: ZoneKind.medical,
          delta: const GeoDelta4(dx: -175, dy: 55),
          neighborDensity: _requireOnboarding ? 0 : 19,
          estimatedWaitMin: _requireOnboarding ? 0 : 2,
          hypeVotes: 0,
          crowdedVotes: 0,
          hasAnchorBeacon: true,
        ),
        FestivalZone(
          id: 6,
          name: 'Intrare / Lost & Found',
          kind: ZoneKind.lostFound,
          delta: const GeoDelta4(dx: 220, dy: -35),
          neighborDensity: _requireOnboarding ? 0 : 68,
          estimatedWaitMin: _requireOnboarding ? 0 : 5,
          hypeVotes: _requireOnboarding ? 0 : 4,
          crowdedVotes: _requireOnboarding ? 0 : 9,
          hasAnchorBeacon: true,
        ),
      ],
      conversations: _requireOnboarding
          ? const [
              Conversation(
                id: 'channel:official',
                kind: ConversationKind.channel,
                title: 'Beach, Please! Official & SOS',
                subtitle: 'Urgențe SOS & obiecte găsite · doar citire',
                avatarText: 'BP',
                verified: true,
                readOnly: true,
                unreadCount: 1,
              ),
            ]
          : const [
              Conversation(
                id: 'channel:official',
                kind: ConversationKind.channel,
                title: 'Beach, Please! Official & SOS',
                subtitle: 'Urgențe SOS & obiecte găsite · doar citire',
                avatarText: 'BP',
                verified: true,
                readOnly: true,
                unreadCount: 1,
              ),
              Conversation(
                id: 'group:squad-bp42',
                kind: ConversationKind.group,
                title: 'Squad #BP42',
                subtitle: 'Grup privat · Tu, Alex, Mara, Vlad',
                avatarText: 'SQ',
                unreadCount: 2,
              ),
              Conversation(
                id: 'dm:f-alex',
                kind: ConversationKind.dm,
                title: 'Alex',
                subtitle: 'DM · E2EE',
                avatarText: 'AL',
                unreadCount: 1,
                friendId: 'f-alex',
              ),
              Conversation(
                id: 'dm:f-mara',
                kind: ConversationKind.dm,
                title: 'Mara',
                subtitle: 'DM · E2EE',
                avatarText: 'MA',
                unreadCount: 0,
                friendId: 'f-mara',
              ),
              Conversation(
                id: 'dm:f-vlad',
                kind: ConversationKind.dm,
                title: 'Vlad',
                subtitle: 'Baterie scăzută (12%)',
                avatarText: 'VL',
                unreadCount: 0,
                friendId: 'f-vlad',
              ),
            ],
      messages: initialMessages,
      notifications: _requireOnboarding
          ? [
              AppNotification(
                id: 'notif-init-1',
                title: 'Beach, Please! Official & SOS',
                body: 'Alertă meteo: rafale de vânt dinspre mare în 20 min.',
                conversationId: 'channel:official',
                isOfficial: true,
                isSos: false,
                createdAt: now.subtract(const Duration(minutes: 3)),
                read: false,
              ),
            ]
          : [
              AppNotification(
                id: 'notif-init-1',
                title: 'Beach, Please! Official & SOS',
                body: 'Alertă meteo: rafale de vânt dinspre mare în 20 min.',
                conversationId: 'channel:official',
                isOfficial: true,
                isSos: false,
                createdAt: now.subtract(const Duration(minutes: 3)),
                read: false,
              ),
              AppNotification(
                id: 'notif-init-2',
                title: 'Alex',
                body: 'Îți țin loc lângă gard, dă-mi ping când vii!',
                conversationId: 'dm:f-alex',
                isOfficial: false,
                isSos: false,
                createdAt: now.subtract(const Duration(seconds: 48)),
                read: false,
              ),
            ],
      sos: const SosState(active: false),
      telemetry: MeshTelemetry(
        batteryPct: 68,
        isCharging: false,
        relayRole: RelayRole.relay,
        networkMode: NetworkMode.meshOffline,
        activeBlePeers: _requireOnboarding ? 0 : 19,
        seenCacheSize: _requireOnboarding ? 0 : 5,
        packetsForwarded: 0,
        packetsDeduped: 0,
        packetsRateLimited: 0,
        ephemeralIdHex: '5e29a1b8',
        gnssSyncAccuracyMs: 24,
        anchorCorrected: !_requireOnboarding,
        nearestAnchorName: _requireOnboarding ? null : 'Main Stage Beacon',
      ),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _flushTimer?.cancel();
    _positionTimer?.cancel();
    _positionSoonTimer?.cancel();
    _bannerTimer?.cancel();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    if (_initialized) {
      _transport.dispose();
      unawaited(_store.close());
    }
    super.dispose();
  }
}
