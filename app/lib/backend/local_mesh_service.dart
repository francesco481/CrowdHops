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

/// The squad key every install shared before each phone generated its own.
/// It protects nothing; a stored identity that still holds it gets a fresh
/// random key at start-up. Tests and the simulator may still pass it in.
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
  Uint8List _squadRootKey = Uint8List.fromList(kDefaultSquadRootKey);
  Uint8List _organizerPubKey = Uint8List(32);
  final Map<String, Uint8List> _friendPubKeys = {};

  /// The group every install starts with, encrypted with [_squadRootKey].
  static const String _defaultGroupId = 'group:squad-bp42';
  static const GeoDelta4 _unknownGeo =
      GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel);

  final PositionShareThrottle _positionThrottle;
  Timer? _positionTimer;

  /// Sender clock (seconds) of the newest position applied per sender key.
  final Map<String, int> _lastPositionSec = {};

  Identity? _e2eeIdentity;
  DmCipher? _dmCipher;
  final Map<String, Contact> _qrContacts = {};
  final Map<String, SquadKey> _groupSquadKeys = {};
  Future<Identity>? _e2eeInitFuture;

  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _flushTimer;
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
    PositionShareThrottle? positionThrottle,
    bool requireOnboarding = false,
  })  : _crypto = crypto ?? MeshCrypto(),
        _positionThrottle = positionThrottle ?? PositionShareThrottle(),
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

    // Load organizer public key (pinned in binary for Ed25519 Official & SOS verification).
    final orgKp = await _crypto.keyPairFromSeed(kDemoOrganizerPrivateSeed);
    _organizerPubKey = await _crypto.publicKeyBytes(orgKp);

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
        squadRootKey: _crypto.randomBytes(32),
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

    _myIdentitySeed = identity.identitySeed;
    _myKeyPair = await _crypto.keyPairFromSeed(_myIdentitySeed);
    _myPubKey = identity.signingPubKey;
    _mySenderKeyId = await _crypto.computeSenderKeyId(_myPubKey);
    _squadRootKey = identity.squadRootKey;
    if (listEquals(_squadRootKey, kDefaultSquadRootKey)) {
      // Installed before per-phone keys: every such phone held the same key.
      _squadRootKey = _crypto.randomBytes(32);
      await _store.saveIdentity(identity.copyWith(squadRootKey: _squadRootKey));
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
              ));

    final transport = _transport;
    if (transport is LoopbackSimTransport) {
      // The simulated friends are in this phone's squad.
      transport.squadRootKey = _squadRootKey;
    }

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

    await _transport.start(displayName: _snapshot.me.fullName);
    await _ensureE2eeReady();
    await _publishLocalBeacon();

    if (_autoTick) {
      _flushTimer = Timer.periodic(
        const Duration(milliseconds: 1200),
        (_) => unawaited(_flushOutboundQueue()),
      );
      _positionTimer = Timer.periodic(
        const Duration(seconds: 20),
        (_) => unawaited(_sharePosition()),
      );
    }

    _initialized = true;
    if (!_disposed) {
      notifyListeners();
      unawaited(_sharePosition());
    }
  }

  /// One identity on the wire: the key in a friend's QR code is also the key
  /// that signs this phone's SOS and names it as the sender of its packets.
  /// Otherwise a friend could neither verify the SOS nor tell who wrote a
  /// group message.
  void _adoptIdentity(Identity identity) {
    _e2eeIdentity = identity;
    _dmCipher = DmCipher(identity);
    _myKeyPair = identity.signKeyPair;
    _myPubKey = identity.publicIdentity.signPublicKey;
    _mySenderKeyId = identity.publicIdentity.keyId;
  }

  Future<Identity> _ensureE2eeReady() {
    if (_e2eeIdentity != null) return Future.value(_e2eeIdentity!);
    return _e2eeInitFuture ??= _initE2eeVault();
  }

  Future<Identity> _initE2eeVault() async {
    Identity identity;
    var savedContacts = const <Contact>[];
    var savedSquads = const <String, SquadKey>{};
    var savedSquadNames = const <String, String>{};
    try {
      identity = await _keyVault.loadOrCreateIdentity();
      savedContacts = await _keyVault.loadContacts();
      savedSquads = await _keyVault.loadSquads();
      savedSquadNames = await _keyVault.loadSquadNames();
    } on Object catch (e) {
      debugPrint('CrowdHops: secure storage unavailable ($e); using ephemeral E2EE keys');
      identity = await Identity.generate();
    }

    _adoptIdentity(identity);
    if (_snapshot.conversations.any((c) => c.id == _defaultGroupId)) {
      _groupSquadKeys[_defaultGroupId] ??=
          await SquadKey.fromRootKey(_squadRootKey);
    }
    _groupSquadKeys.addAll(savedSquads);

    var changed = false;
    var nextFriends = [..._snapshot.friends];
    var nextConvs = [..._snapshot.conversations];
    final l10n = L10n(_snapshot.me.language);

    for (final c in savedContacts) {
      _qrContacts[c.id] = c;
      _friendPubKeys[c.identity.keyIdHex] = c.identity.signPublicKey;
      if (!nextFriends.any((f) => f.id == c.id)) {
        final words = c.name.split(' ').where((w) => w.isNotEmpty).toList();
        final initials = words.take(2).map((w) => w[0]).join().toUpperCase();
        nextFriends.add(
          FriendNode(
            id: c.id,
            name: c.name,
            ephemeralIdHex: c.identity.keyIdHex,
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
        if (!nextConvs.any((conv) => conv.id == 'dm:${c.id}')) {
          nextConvs.add(
            Conversation(
              id: 'dm:${c.id}',
              kind: ConversationKind.dm,
              title: c.name,
              subtitle: 'DM · E2EE',
              avatarText: initials.isEmpty ? '?' : initials,
              unreadCount: 0,
              friendId: c.id,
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

  @override
  Future<String> myContactCode() async {
    final identity = await _ensureE2eeReady();
    return ContactCode.encode(
      name: _snapshot.me.fullName,
      identity: identity.publicIdentity,
    );
  }

  @override
  Future<FriendAddResult> addFriendFromCode(String code) async {
    final contact = await ContactCode.parse(code);
    final identity = await _ensureE2eeReady();
    final mine = identity.publicIdentity;
    if (constantTimeEquals(
        contact.identity.signPublicKey, mine.signPublicKey)) {
      throw const FormatException('This is your own code');
    }

    final alreadyKnown = _snapshot.friends.any((f) => f.id == contact.id);
    _qrContacts[contact.id] = contact;
    _friendPubKeys[contact.identity.keyIdHex] = contact.identity.signPublicKey;

    if (!alreadyKnown && !_disposed) {
      final words = contact.name.split(' ').where((w) => w.isNotEmpty).toList();
      final initials = words.take(2).map((w) => w[0]).join().toUpperCase();
      final l10n = L10n(_snapshot.me.language);
      final friend = FriendNode(
        id: contact.id,
        name: contact.name,
        ephemeralIdHex: contact.identity.keyIdHex,
        delta: _snapshot.me.delta,
        batteryPct: 100,
        lastSeenAt: DateTime.now(),
        hops: 0,
        rssi: -55,
        isLostPhone: false,
        flashSyncActive: false,
        flashHue: 155,
        quickStatus: l10n.addedByQr,
      );
      final conv = Conversation(
        id: 'dm:${contact.id}',
        kind: ConversationKind.dm,
        title: contact.name,
        subtitle: 'DM · E2EE',
        avatarText: initials.isEmpty ? '?' : initials,
        unreadCount: 0,
        friendId: contact.id,
      );
      _snapshot = _copySnapshot(
        friends: [..._snapshot.friends, friend],
        conversations: [..._snapshot.conversations, conv],
      );
      notifyListeners();
      if (_initialized) {
        unawaited(_store.saveFriendPubKey(
            contact.identity.keyIdHex, contact.identity.signPublicKey));
        unawaited(_store.upsertFriend(friend));
        unawaited(_store.upsertConversation(conv));
      }
    }

    try {
      await _keyVault.saveContact(contact);
    } on Object catch (e) {
      debugPrint('CrowdHops: could not save contact ($e)');
    }

    unawaited(_sharePosition(force: true));
    return FriendAddResult(
      friendId: contact.id,
      name: contact.name,
      alreadyKnown: alreadyKnown,
      safetyCode: await safetyCode(mine, contact.identity),
    );
  }

  @override
  Future<String> groupInviteCode(String conversationId) async {
    final conv = _snapshot.conversations
        .where((c) => c.id == conversationId)
        .firstOrNull;
    if (conv == null || conv.kind != ConversationKind.group) {
      throw ArgumentError.value(conversationId, 'conversationId', 'not a group');
    }
    await _ensureE2eeReady();
    var squad = _groupSquadKeys[conversationId];
    if (squad == null) {
      squad = await SquadKey.generate();
      _groupSquadKeys[conversationId] = squad;
      try {
        await _keyVault.saveSquad(conversationId, squad, name: conv.title);
      } on Object catch (e) {
        debugPrint('CrowdHops: could not save squad key ($e)');
      }
    }
    return GroupInviteCode.encode(name: conv.title, squad: squad);
  }

  @override
  Future<GroupJoinResult> joinGroupFromCode(String code) async {
    final invite = await GroupInviteCode.parse(code);
    await _ensureE2eeReady();

    for (final entry in _groupSquadKeys.entries) {
      if (entry.value.groupTag == invite.squad.groupTag) {
        final title = _snapshot.conversations
                .where((c) => c.id == entry.key)
                .map((c) => c.title)
                .firstOrNull ??
            invite.name;
        return GroupJoinResult(
          conversationId: entry.key,
          name: title,
          alreadyMember: true,
        );
      }
    }

    final id = 'group:${invite.squad.groupTag.substring(0, 12)}';
    _groupSquadKeys[id] = invite.squad;

    if (!_disposed && !_snapshot.conversations.any((c) => c.id == id)) {
      final words = invite.name.split(' ').where((w) => w.isNotEmpty).toList();
      final initials = words.take(2).map((w) => w[0]).join().toUpperCase();
      final conv = Conversation(
        id: id,
        kind: ConversationKind.group,
        title: invite.name,
        subtitle: 'Grup privat · E2EE',
        avatarText: initials.isEmpty ? 'GR' : initials,
        unreadCount: 0,
      );
      _snapshot = _copySnapshot(
        conversations: [conv, ..._snapshot.conversations],
      );
      notifyListeners();
      if (_initialized) {
        unawaited(_store.upsertConversation(conv));
      }
    }

    try {
      await _keyVault.saveSquad(id, invite.squad, name: invite.name);
    } on Object catch (e) {
      debugPrint('CrowdHops: could not save squad key ($e)');
    }

    unawaited(_sharePosition(force: true));
    return GroupJoinResult(
      conversationId: id,
      name: invite.name,
      alreadyMember: false,
    );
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
    _friendPubKeys[keyIdHex] = parsed.peerSigningPubKey;
    await _store.saveFriendPubKey(keyIdHex, parsed.peerSigningPubKey);

    final friendId = 'f-$keyIdHex';
    if (!_snapshot.friends.any((f) => f.id == friendId)) {
      final friend = FriendNode(
        id: friendId,
        name: parsed.peerName,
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
        title: parsed.peerName,
        subtitle: 'DM · E2EE',
        avatarText: parsed.peerName.length >= 2
            ? parsed.peerName.substring(0, 2).toUpperCase()
            : parsed.peerName.toUpperCase(),
        unreadCount: 0,
        friendId: friendId,
      );
      await _store.upsertConversation(conv);
      _snapshot = _copySnapshot(
        friends: [..._snapshot.friends, friend],
        conversations: [..._snapshot.conversations, conv],
      );
      notifyListeners();
    }
    return true;
  }

  void _onPeerCountChanged(int count) {
    if (_disposed) return;
    final prev = _snapshot.telemetry.activeBlePeers;
    _snapshot = _copySnapshot(
      telemetry: _snapshot.telemetry.copyWith(activeBlePeers: count),
    );
    notifyListeners();
    if (count > 0 && count > prev) {
      unawaited(_flushOutboundQueue());
      unawaited(_sharePosition(force: true));
    }
  }

  void _onInboundBeacon(InboundBeaconEvent event) {
    if (_disposed) return;
    final frame = event.frame;
    final now = DateTime.now();

    var changed = false;
    final updatedFriends = _snapshot.friends.map((f) {
      if (f.id == event.peerId || f.ephemeralIdHex == frame.ephemeralIdHex) {
        changed = true;
        // A beacon is unsigned and anyone can send one, so its coordinates
        // are ignored: positions come only from encrypted packets
        // (_applySharedPosition).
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

    // Update nearby zone density passively from beacon frames.
    final updatedZones = _snapshot.zones.map((z) {
      if (z.id == frame.zoneId && frame.neighborCount > 0) {
        final blended = ((z.neighborDensity * 3 + frame.neighborCount) / 4).round();
        return FestivalZone(
          id: z.id,
          name: z.name,
          kind: z.kind,
          delta: z.delta,
          neighborDensity: blended,
          estimatedWaitMin: z.estimatedWaitMin,
          hypeVotes: z.hypeVotes,
          crowdedVotes: z.crowdedVotes,
          hasAnchorBeacon: z.hasAnchorBeacon,
        );
      }
      return z;
    }).toList();

    if (changed) {
      _snapshot = _copySnapshot(friends: updatedFriends, zones: updatedZones);
      notifyListeners();
    }
  }

  Future<void> _onInboundPacket(InboundPacketEvent event) async {
    if (_disposed) return;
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
      } else {
        final pub = _friendPubKeys[packet.senderKeyIdHex] ?? _myPubKey;
        signatureVerified = await _crypto.verifyPacketSignature(packet, pub);
      }
    }
    if (_disposed) return;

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

    if (_disposed) return;
    await _applyDecodedPacketToState(
      packet: packet,
      signatureVerified: signatureVerified,
      peerId: event.peerId,
    );

    if (_disposed) return;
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
        // The conversation, on this phone, of the key that opened the packet.
        String? keyConvId = plain == null ? null : _defaultGroupId;
        if (plain == null) {
          for (final entry in _groupSquadKeys.entries) {
            plain = await _crypto.decryptSquadPayload(
              squadRootKey: entry.value.rootKey,
              payload: packet.payload,
              aad: packet.aeadAad(),
            );
            if (plain != null) {
              keyConvId = entry.key;
              break;
            }
          }
        }
        if (plain == null) return;
        final decoded = WireCodec.decodeSquadPlaintext(plain);
        if (decoded.subtype == SharedPosition.squadSubtype) {
          final position = SharedPosition.tryParse(decoded.text);
          // The header's sender id is covered by the encryption (AAD); a
          // payload that names someone else is dropped.
          if (position != null &&
              position.keyIdHex == packet.senderKeyIdHex) {
            await _applySharedPosition(
              position,
              friendId: 'c-${position.keyIdHex}',
              sentAt: ts,
              directPeerId: _transport is LoopbackSimTransport &&
                      packet.hopCount == 0
                  ? peerId
                  : null,
              // Someone new appears only through a group this phone shows.
              allowNew: _snapshot.conversations.any((c) => c.id == keyConvId),
            );
          }
          return;
        }
        // Each phone names a group conversation on its own (the creator and
        // the one who joined by QR use different ids), so a group message
        // belongs to the local conversation of its key, not to the id the
        // sender wrote.
        final conversationId =
            keyConvId != null && decoded.conversationId.startsWith('group:')
                ? keyConvId
                : decoded.conversationId;
        final senderName = _resolvePeerName(peerId, packet.senderKeyIdHex);
        await _appendUiMessage(
          MeshMessage(
            msgId: packet.msgIdHex,
            conversationId: conversationId,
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
          if (opened.text.startsWith(SharedPosition.dmPrefix)) {
            final position = SharedPosition.tryParse(
                opened.text.substring(SharedPosition.dmPrefix.length));
            if (position != null &&
                position.keyIdHex == sender.identity.keyIdHex) {
              await _applySharedPosition(
                position,
                friendId: sender.id,
                sentAt: ts,
              );
            }
            return;
          }
          await _appendUiMessage(
            MeshMessage(
              msgId: packet.msgIdHex,
              conversationId: 'dm:${sender.id}',
              type: PacketType.directMessage,
              priority: packet.priority,
              ttl: packet.ttl,
              hopCount: packet.hopCount,
              senderId: sender.id,
              senderName: sender.name,
              text: opened.text,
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
        await _appendUiMessage(
          MeshMessage(
            msgId: packet.msgIdHex,
            conversationId:
                _snapshot.conversations.any((c) => c.id == _defaultGroupId)
                    ? _defaultGroupId
                    : 'channel:official',
            type: PacketType.sos,
            priority: QoSPriority.criticalP0,
            ttl: packet.ttl,
            hopCount: packet.hopCount,
            senderId: peerId,
            senderName: 'SOS URGENT (${sos.senderName})',
            text: 'SOS • Grupa ${sos.bloodType} • ${sos.allergies}',
            timestamp: ts,
            verifiedEd25519: signatureVerified,
            encryptedE2EE: false,
            hopTrace: [sos.senderName, 'P0 Critical', 'Tu'],
          ),
        );
        break;

      case PacketType.zonePulse:
        final zp = WireCodec.decodeZonePulse(packet.payload);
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
    }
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
    // Every phone nearby can read a beacon, so it carries the zone only. The
    // exact position goes to friends and groups, encrypted (_sharePosition).
    final ghost = _snapshot.me.ghostMode;

    final frame = BeaconFrame(
      isSos: _snapshot.sos.active,
      isLostPhone: false,
      isRelayEligible: _snapshot.telemetry.relayRole == RelayRole.relay,
      flashSyncActive: _snapshot.me.flashSyncActive,
      isCharging: _snapshot.telemetry.isCharging,
      batteryBucket: BeaconFrame.batteryPctToBucket(_snapshot.telemetry.batteryPct),
      zoneId: ghost ? 0 : _nearestZoneId(_snapshot.me.delta),
      ephemeralNodeId: ephem,
      geoDelta: _unknownGeo,
      neighborCount: _snapshot.telemetry.activeBlePeers.clamp(0, 255),
      flashColorHue: (_snapshot.me.flashHue * 255 / 360).round().clamp(0, 255),
      squadTag: squadTag,
    );
    await _transport.updateLocalBeacon(frame.encode());
  }

  /// Zone 0 means "no zone": ghost mode, or too far from every zone.
  int _nearestZoneId(GeoDelta4 delta) {
    var bestId = 0;
    var bestDist = 400;
    for (final z in _snapshot.zones) {
      final d = distanceMeters(delta, z.delta);
      if (d < bestDist && z.id >= 0 && z.id <= 31) {
        bestDist = d;
        bestId = z.id;
      }
    }
    return bestId;
  }

  /// Sends this phone's exact position to every group it is in and to every
  /// QR friend, each copy encrypted for its readers only. Sent straight to
  /// the transport: a position is worthless once a newer one exists, so it is
  /// not kept in the store-and-forward queue.
  Future<void> _sharePosition({bool force = false}) async {
    if (_disposed || !_initialized || !hasLocationFix || _snapshot.me.ghostMode) {
      return;
    }
    if (_transport.connectedPeerCount == 0) return;
    final now = DateTime.now();
    final delta = _snapshot.me.delta;
    if (!force && !_positionThrottle.shouldSend(delta, now)) return;
    _positionThrottle.markSent(delta, now);

    final me = await _ensureE2eeReady();
    final text = SharedPosition(
      delta: delta,
      batteryPct: _snapshot.telemetry.batteryPct,
      keyIdHex: me.publicIdentity.keyIdHex,
      name: _snapshot.me.fullName,
    ).encode();
    final unixSec = now.millisecondsSinceEpoch ~/ 1000;
    // The slot rotates with the 15-minute beacon id, so the stored position
    // cannot be followed for longer than a beacon.
    final slotBase = 'pos-${WireCodec.bytesToHex(
      await _crypto.computeEphemeralNodeId(_myIdentitySeed, unixSec),
    )}';

    final groups = <String, Uint8List>{
      if (_snapshot.conversations.any((c) => c.id == _defaultGroupId))
        _defaultGroupId: _squadRootKey,
    };
    for (final entry in _groupSquadKeys.entries) {
      groups.putIfAbsent(entry.key, () => entry.value.rootKey);
    }
    var index = 0;
    for (final entry in groups.entries) {
      final stub = WireMeshPacket(
        type: PacketType.squadLocation,
        priority: QoSPriority.normalP2,
        ttl: 6,
        hopCount: 0,
        msgIdBytes: _crypto.randomBytes(8),
        senderKeyId: _mySenderKeyId,
        timestampSec: unixSec,
        geoHint: _unknownGeo,
        payload: Uint8List(0),
      );
      final enc = await _crypto.encryptSquadPayload(
        squadRootKey: entry.value,
        plaintext: WireCodec.encodeSquadPlaintext(
          conversationId: entry.key,
          subtype: SharedPosition.squadSubtype,
          text: text,
        ),
        aad: stub.aeadAad(),
      );
      await _sendPositionPacket(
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
        slot: '$slotBase-g${index++}',
      );
    }

    final cipher = _dmCipher;
    if (cipher == null) return;
    index = 0;
    for (final contact in _qrContacts.values.toList()) {
      final sealed = await cipher.seal(
        recipient: contact.identity,
        plaintext: utf8.encode('${SharedPosition.dmPrefix}$text'),
        priority: QoSPriority.normalP2,
        ttl: 6,
        geoHint: _unknownGeo,
      );
      await _sendPositionPacket(
        WireMeshPacket.decode(sealed.encode()),
        slot: '$slotBase-d${index++}',
      );
    }
  }

  Future<void> _sendPositionPacket(
    WireMeshPacket packet, {
    required String slot,
  }) async {
    if (_disposed) return;
    // Seen, so that a copy relayed back by a neighbour is dropped.
    _router.seedSeenIds([packet.msgIdHex]);
    await _transport.broadcastPacket(packet.encode(), slot: slot);
  }

  /// Puts a friend's decrypted position on the map. A group member who is
  /// not a QR friend yet appears under the name they sent.
  Future<void> _applySharedPosition(
    SharedPosition position, {
    required String friendId,
    required DateTime sentAt,
    String? directPeerId,
    bool allowNew = true,
  }) async {
    if (_disposed) return;
    if (position.keyIdHex == _e2eeIdentity?.publicIdentity.keyIdHex) return;
    final now = DateTime.now();
    // A clock far ahead would block every later, honest position.
    if (sentAt.isAfter(now.add(const Duration(minutes: 2)))) return;
    final seenAt = sentAt.isAfter(now) ? now : sentAt;
    // A relayed copy can arrive after a newer position.
    final sentSec = sentAt.millisecondsSinceEpoch ~/ 1000;
    if (sentSec < (_lastPositionSec[position.keyIdHex] ?? 0)) return;
    _lastPositionSec[position.keyIdHex] = sentSec;

    final friends = [..._snapshot.friends];
    // By key, never by the phone that relayed the packet. Only when the
    // packet came straight from its sender does that link name the friend
    // (the simulator's friends are known by link, not by key).
    var at = friends.indexWhere(
      (f) => f.id == friendId || f.ephemeralIdHex == position.keyIdHex,
    );
    if (at == -1 && directPeerId != null) {
      at = friends.indexWhere((f) => f.id == directPeerId);
    }
    final FriendNode friend;
    if (at == -1) {
      if (!allowNew) return;
      friend = FriendNode(
        id: friendId,
        name: position.name,
        ephemeralIdHex: position.keyIdHex,
        delta: position.delta,
        batteryPct: position.batteryPct,
        lastSeenAt: seenAt,
        positionUpdatedAt: seenAt,
        hops: 1,
        rssi: -65,
        isLostPhone: false,
        flashSyncActive: false,
        flashHue: 155,
        quickStatus: '',
      );
      friends.add(friend);
    } else {
      final heardAt = friends[at].lastSeenAt;
      friend = friends[at].copyWith(
        delta: position.delta,
        batteryPct: position.batteryPct,
        lastSeenAt: seenAt.isAfter(heardAt) ? seenAt : heardAt,
        positionUpdatedAt: seenAt,
      );
      friends[at] = friend;
    }
    _snapshot = _copySnapshot(friends: friends);
    notifyListeners();
    await _store.upsertFriend(friend);
  }

  Future<void> _queueAndSendWirePacket(WireMeshPacket packet) async {
    final raw = packet.encode();
    _router.enqueueOutbound(packet);
    await _store.recordSeenMsgId(
      packet.msgIdHex,
      DateTime.now().millisecondsSinceEpoch,
    );
    await _store.enqueueOutboundPacket(
      StoredOutboundPacket(
        msgIdHex: packet.msgIdHex,
        priority: packet.priority,
        rawBytes: raw,
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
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
      if (selectedPeers.isEmpty ||
          pkt.priority == QoSPriority.criticalP0 ||
          pkt.priority == QoSPriority.highP1) {
        await _transport.broadcastPacket(raw);
      } else {
        for (final target in selectedPeers) {
          await _transport.sendPacketToPeer(target.peerId, raw);
        }
      }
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
    if (_snapshot.messages.any((m) => m.msgId == msg.msgId)) return;
    final updated = [..._snapshot.messages, msg]..sort((a, b) {
        if (a.priority != b.priority &&
            (a.priority == QoSPriority.criticalP0 ||
                b.priority == QoSPriority.criticalP0)) {
          return a.priority.index.compareTo(b.priority.index);
        }
        return a.timestamp.compareTo(b.timestamp);
      });

    await _store.saveMessage(msg);

    final fromOther = msg.senderId != _snapshot.me.id;
    final updatedConvs = _snapshot.conversations.map((c) {
      if (c.id == msg.conversationId && fromOther) {
        final nextC = c.copyWith(unreadCount: c.unreadCount + 1);
        unawaited(_store.upsertConversation(nextC));
        return nextC;
      }
      return c;
    }).toList();

    AppNotification? nextBanner = _snapshot.activeBanner;
    var nextNotifications = _snapshot.notifications;
    if (fromOther && triggerNotify && _snapshot.me.notificationsEnabled) {
      final notif = AppNotification(
        id: 'notif-${msg.msgId}',
        title: msg.senderName,
        body: msg.text,
        conversationId: msg.conversationId,
        isOfficial: msg.type == PacketType.officialAlert,
        isSos: msg.type == PacketType.sos,
        createdAt: DateTime.now(),
        read: false,
      );
      nextBanner = notif;
      nextNotifications = [notif, ..._snapshot.notifications];
      await _store.saveNotification(notif);
      _scheduleBannerDismiss();
      LocalPushBridge.showPush(title: notif.title, body: notif.body);
    }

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

    // 1-to-1 E2EE DirectMessage (X25519 ephemeral) for QR-exchanged contacts
    if (subtype == 0 && conversationId.startsWith('dm:')) {
      final contactId = conversationId.substring(3);
      final contact = _qrContacts[contactId];
      if (contact != null) {
        await _ensureE2eeReady();
        final cipher = _dmCipher;
        final textBytes = utf8.encode(text);
        if (cipher != null && textBytes.length <= DmCipher.maxPlaintext) {
          final sealed = await cipher.seal(
            recipient: contact.identity,
            plaintext: textBytes,
            priority: QoSPriority.normalP2,
            ttl: 8,
            geoHint: _unknownGeo,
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
      geoHint: _unknownGeo,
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
    await _ensureE2eeReady();
    final key = await SquadKey.generate();
    _groupSquadKeys[conversationId] = key;
    try {
      await _keyVault.saveSquad(conversationId, key, name: title);
    } on Object catch (_) {}
  }

  @override
  void triggerSos() {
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
      title: 'SOS trimis către ${nearest.name}',
      body: 'Echipajul de prim ajutor (${bestDist}m) și prietenii tăi au primit poziția.',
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
          conversationId: 'group:squad-bp42',
          type: PacketType.sos,
          priority: QoSPriority.criticalP0,
          ttl: 12,
          hopCount: 0,
          senderId: _snapshot.me.id,
          senderName: 'SOS URGENT (Tu)',
          text:
              'SOS @ (${dxStr}m, ${dyStr}m) • Grupa ${card.bloodType} • Alergii: ${card.allergies.isEmpty ? 'niciuna' : card.allergies}',
          timestamp: DateTime.now(),
          verifiedEd25519: true,
          encryptedE2EE: false,
          hopTrace: ['Tu (P0 Critical)', 'Ed25519 Signed', nearest.name],
        ),
        triggerNotify: false,
      ),
    );

    if (_initialized && _myKeyPair != null) {
      unawaited(_broadcastSignedSos(msgIdBytes, nearest));
    }
  }

  Future<void> _broadcastSignedSos(Uint8List msgIdBytes, FestivalZone nearest) async {
    final payload = WireCodec.encodeSosPayload(
      senderName: _snapshot.me.fullName,
      bloodType: _snapshot.me.medicalCard.bloodType,
      allergies: _snapshot.me.medicalCard.allergies,
      emergencyNote: _snapshot.me.medicalCard.conditions,
    );
    final unsigned = WireMeshPacket(
      type: PacketType.sos,
      priority: QoSPriority.criticalP0,
      ttl: 12,
      hopCount: 0,
      msgIdBytes: msgIdBytes,
      senderKeyId: _mySenderKeyId,
      timestampSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      geoHint: nearest.delta,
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
      unawaited(_sharePosition(force: true));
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
    }
  }

  @override
  void removeFriend(String friendId) {
    final target =
        _snapshot.friends.where((f) => f.id == friendId).firstOrNull;
    if (target == null) return;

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

    unawaited(_removeFriendPersistenceAsync(friendId, dmId));
  }

  Future<void> _removeFriendPersistenceAsync(String friendId, String dmId) async {
    try {
      await _keyVault.removeContact(friendId);
    } on Object catch (_) {}
    if (_initialized) {
      await _store.deleteFriend(friendId);
      await _store.deleteConversation(dmId);
    }
  }

  @override
  void leaveGroup(String conversationId) {
    final target = _snapshot.conversations
        .where((c) => c.id == conversationId && c.kind == ConversationKind.group)
        .firstOrNull;
    if (target == null) return;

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
    unawaited(_leaveGroupPersistenceAsync(conversationId));
  }

  Future<void> _leaveGroupPersistenceAsync(String conversationId) async {
    try {
      await _keyVault.removeSquad(conversationId);
    } on Object catch (_) {}
    if (_initialized) {
      await _store.deleteConversation(conversationId);
    }
  }

  @override
  void disconnectAllFriends() {
    final hasGroups = _snapshot.conversations
        .any((c) => c.kind == ConversationKind.group);
    if (_snapshot.friends.isEmpty && !hasGroups) return;

    final contactIds = _qrContacts.keys.toList();
    final groupIds = _snapshot.conversations
        .where((c) => c.kind == ConversationKind.group)
        .map((c) => c.id)
        .toList();
    final officialOnly = _snapshot.conversations
        .where((c) => c.id == 'channel:official')
        .toList();
    _qrContacts.clear();
    _friendPubKeys.clear();
    _groupSquadKeys.clear();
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
    unawaited(_disconnectAllPersistenceAsync(contactIds, groupIds));
  }

  Future<void> _disconnectAllPersistenceAsync(
    List<String> contactIds,
    List<String> groupIds,
  ) async {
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
    if (_initialized) {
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

    // Before changing first/last name, disconnect from all friends and leave all groups,
    // burn local chat history, and rotate cryptographic keys.
    final officialOnly = _snapshot.conversations
        .where((c) => c.id == 'channel:official')
        .toList();
    _qrContacts.clear();
    _friendPubKeys.clear();
    _groupSquadKeys.clear();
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
      unawaited(_burnAndRekeyAsync(cleanFirst, cleanLast));
    }
  }

  Future<void> _burnAndRekeyAsync(String firstName, String lastName) async {
    final newSeed = _crypto.randomBytes(32);
    final newKp = await _crypto.keyPairFromSeed(newSeed);
    final newPub = await _crypto.publicKeyBytes(newKp);
    final newKeyId = await _crypto.computeSenderKeyId(newPub);
    final newSquadKey = _crypto.randomBytes(32);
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
    try {
      await _keyVault.wipe();
      final freshE2ee = await _keyVault.loadOrCreateIdentity();
      _adoptIdentity(freshE2ee);
    } on Object catch (_) {
      final freshE2ee = await Identity.generate();
      _adoptIdentity(freshE2ee);
    }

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
    final nextRole = _snapshot.me.autoBatterySaver
        ? computeRelayRole(
            clamped,
            _snapshot.telemetry.isCharging,
            _snapshot.telemetry.relayRole,
          )
        : RelayRole.relay;
    _snapshot = _copySnapshot(
      telemetry: _snapshot.telemetry.copyWith(
        batteryPct: clamped,
        relayRole: nextRole,
      ),
    );
    notifyListeners();
    if (_initialized) unawaited(_publishLocalBeacon());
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
      unawaited(_sharePosition());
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
      zones: const [
        FestivalZone(
          id: 1,
          name: 'Main Stage',
          kind: ZoneKind.stage,
          delta: GeoDelta4(dx: -135, dy: -75),
          neighborDensity: 242,
          estimatedWaitMin: 0,
          hypeVotes: 184,
          crowdedVotes: 61,
          hasAnchorBeacon: true,
        ),
        FestivalZone(
          id: 2,
          name: 'Essence Stage',
          kind: ZoneKind.stage,
          delta: GeoDelta4(dx: -30, dy: 165),
          neighborDensity: 138,
          estimatedWaitMin: 0,
          hypeVotes: 92,
          crowdedVotes: 14,
          hasAnchorBeacon: true,
        ),
        FestivalZone(
          id: 3,
          name: 'Bar Central #1',
          kind: ZoneKind.bar,
          delta: GeoDelta4(dx: 25, dy: 25),
          neighborDensity: 175,
          estimatedWaitMin: 26,
          hypeVotes: 11,
          crowdedVotes: 48,
          hasAnchorBeacon: true,
        ),
        FestivalZone(
          id: 4,
          name: 'Bar Nord #4',
          kind: ZoneKind.bar,
          delta: GeoDelta4(dx: 145, dy: 95),
          neighborDensity: 34,
          estimatedWaitMin: 3,
          hypeVotes: 29,
          crowdedVotes: 4,
          hasAnchorBeacon: true,
        ),
        FestivalZone(
          id: 5,
          name: 'Cort Prim Ajutor',
          kind: ZoneKind.medical,
          delta: GeoDelta4(dx: -175, dy: 55),
          neighborDensity: 19,
          estimatedWaitMin: 2,
          hypeVotes: 0,
          crowdedVotes: 0,
          hasAnchorBeacon: true,
        ),
        FestivalZone(
          id: 6,
          name: 'Intrare / Lost & Found',
          kind: ZoneKind.lostFound,
          delta: GeoDelta4(dx: 220, dy: -35),
          neighborDensity: 68,
          estimatedWaitMin: 5,
          hypeVotes: 4,
          crowdedVotes: 9,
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
      telemetry: const MeshTelemetry(
        batteryPct: 68,
        isCharging: false,
        relayRole: RelayRole.relay,
        networkMode: NetworkMode.meshOffline,
        activeBlePeers: 19,
        seenCacheSize: 5,
        packetsForwarded: 0,
        packetsDeduped: 0,
        packetsRateLimited: 0,
        ephemeralIdHex: '5e29a1b8',
        gnssSyncAccuracyMs: 24,
        anchorCorrected: true,
        nearestAnchorName: 'Main Stage Beacon',
      ),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _flushTimer?.cancel();
    _positionTimer?.cancel();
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
