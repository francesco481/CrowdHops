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
import 'seed_snapshot.dart';
import 'storage/local_store.dart';
import 'storage/local_store_factory.dart';
import 'transport/loopback_sim_transport.dart';
import 'transport/mesh_transport.dart';

part 'service/state.dart';
part 'service/zones.dart';
part 'service/identity.dart';
part 'service/outbound.dart';
part 'service/positions.dart';
part 'service/messages.dart';
part 'service/friends.dart';
part 'service/groups.dart';
part 'service/sos.dart';
part 'service/inbound.dart';
part 'service/profile.dart';

/// A fixed squad key for TESTS ONLY (pass it as `initialSquadKey`). It is
/// public, so it must never protect real data: each install generates a
/// random squad key, shared only through the group invite QR code. Installs
/// that still hold this key are moved to a random one at startup.
final Uint8List kDefaultSquadRootKey = Uint8List.fromList(
  List<int>.generate(32, (i) => (0x7C + i * 3) & 0xFF),
);

/// The app's on-device backend: everything between the interface and the
/// radio. It owns the state the UI draws ([snapshot]) and turns every user
/// action into encrypted or signed packets, and every received packet back
/// into state.
///
/// Built from parts that know nothing of each other:
/// - [LocalMeshStore]: what survives a restart (SQLite on a phone).
/// - [MeshCrypto], `DmCipher`, `SquadKey`: Ed25519, X25519, AES-256-GCM, HKDF.
/// - `WireCodec`: the bytes of beacons and packets
///   (`docs/protocol/app-packets.md`).
/// - [MeshRouter]: priorities, duplicates, per-sender rate limit, forwarding.
/// - [MeshTransport]: what carries the bytes. On a phone the mesh v1 protocol
///   over Bluetooth LE; on web, desktop and in tests the loopback simulator.
///
/// The class itself only starts and stops things. What it does lives in the
/// files of `service/`, one per subject, each a mixin over the shared state
/// in `service/state.dart`.
class LocalMeshService extends _ServiceState
    with
        _Zones,
        _Identity,
        _Outbound,
        _Positions,
        _Messages,
        _Friends,
        _Groups,
        _Sos,
        _Inbound,
        _Profile {
  LocalMeshService({
    super.crypto,
    super.router,
    super.keyVault,
    super.storeFactory,
    super.transport,
    super.autoTick,
    super.requireOnboarding,
    super.positionInterval,
    super.positionThrottle,
    @visibleForTesting super.clock,
    @visibleForTesting super.initialSquadKey,
  }) {
    unawaited(initialize());
  }

  @override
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

    final ephem = await _crypto.computeEphemeralNodeId(_myIdentitySeed, _unixSec);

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

    // No transport given: the simulator. A phone is given the mesh v1
    // transport where the app is put together (main.dart).
    _transport = _injectedTransport ??
        LoopbackSimTransport(
          crypto: _crypto,
          squadRootKey: _squadRootKey,
          autoTick: _autoTick,
          emitVirtualCrowd: !_requireOnboarding,
        );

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
        (_) {
          unawaited(_flushOutboundQueue());
          refreshSosProgress();
        },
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
