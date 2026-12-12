import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:crowdhops/backend/crypto/mesh_crypto.dart';
import 'package:crowdhops/backend/local_mesh_service.dart';
import 'package:crowdhops/backend/protocol/wire_codec.dart';
import 'package:crowdhops/backend/routing/mesh_router.dart';
import 'package:crowdhops/backend/storage/local_store.dart';
import 'package:crowdhops/backend/transport/loopback_sim_transport.dart';
import 'package:crowdhops/backend/transport/mesh_transport.dart';
import 'package:crowdhops/domain/models.dart';

class _InMemoryRadioBus {
  final List<_RadioEndpointTransport> nodes = [];
  final List<Uint8List> capturedPackets = [];
  void broadcast(String fromId, Uint8List bytes) {
    capturedPackets.add(Uint8List.fromList(bytes));
    for (final n in nodes) {
      if (n.nodeId != fromId) {
        n.deliverPacket(fromId, bytes);
      }
    }
  }
}

class _RadioEndpointTransport implements MeshTransport {
  final String nodeId;
  final _InMemoryRadioBus bus;
  final _beaconCtrl = StreamController<InboundBeaconEvent>.broadcast();
  final _packetCtrl = StreamController<InboundPacketEvent>.broadcast();
  final _peerCountCtrl = StreamController<int>.broadcast();
  final _gnssCtrl = StreamController<GeoDelta4>.broadcast();

  _RadioEndpointTransport(this.nodeId, this.bus) {
    bus.nodes.add(this);
  }

  void deliverPacket(String fromId, Uint8List raw) {
    _packetCtrl.add(InboundPacketEvent(peerId: fromId, rawPacket: raw));
  }

  @override
  Stream<InboundBeaconEvent> get inboundBeacons => _beaconCtrl.stream;
  @override
  Stream<InboundPacketEvent> get inboundPackets => _packetCtrl.stream;
  @override
  Stream<int> get peerCountStream => _peerCountCtrl.stream;
  @override
  Stream<GeoDelta4> get gnssDeltaStream => _gnssCtrl.stream;
  @override
  bool get isNativeHardware => false;
  @override
  int get connectedPeerCount => bus.nodes.length - 1;
  @override
  Future<bool> requestPermissions() async => true;
  @override
  Future<void> start({required String displayName}) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> updateLocalBeacon(Uint8List beaconFrame18) async {}
  @override
  Future<void> broadcastPacket(Uint8List packetBytes, {String? slot}) async {
    bus.broadcast(nodeId, packetBytes);
  }
  @override
  Future<void> sendPacketToPeer(String peerId, Uint8List packetBytes, {String? slot}) async {
    bus.broadcast(nodeId, packetBytes);
  }
  @override
  void dispose() {
    bus.nodes.remove(this);
    _beaconCtrl.close();
    _packetCtrl.close();
    _peerCountCtrl.close();
    _gnssCtrl.close();
  }
}

void main() {
  sqfliteFfiInit();

  test('BeaconFrame encodes/decodes bit-for-bit in 18 bytes with Ghost sentinel', () {
    final frame = BeaconFrame(
      isSos: true,
      isLostPhone: false,
      isRelayEligible: true,
      flashSyncActive: true,
      isCharging: false,
      batteryBucket: 5,
      zoneId: 4,
      ephemeralNodeId: Uint8List.fromList([0xAA, 0xBB, 0xCC, 0xDD]),
      geoDelta: const GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel),
      neighborCount: 210,
      flashColorHue: 180,
      squadTag: Uint8List.fromList([1, 2, 3, 4, 5, 6]),
    );
    final raw = frame.encode();
    expect(raw.length, kBeaconFrameBytes);

    final decoded = BeaconFrame.decode(raw);
    expect(decoded.version, 1);
    expect(decoded.isSos, true);
    expect(decoded.isLostPhone, false);
    expect(decoded.isRelayEligible, true);
    expect(decoded.flashSyncActive, true);
    expect(decoded.isCharging, false);
    expect(decoded.batteryBucket, 5);
    expect(decoded.zoneId, 4);
    expect(decoded.isGhostLocation, true);
    expect(decoded.neighborCount, 210);
    expect(decoded.flashColorHue, 180);
    expect(decoded.ephemeralIdHex, 'aabbccdd');
  });

  test('Relay-safe Ed25519 signature survives ttl/hopCount mutations across hops', () async {
    final crypto = MeshCrypto();
    final seed = Uint8List.fromList(List<int>.generate(32, (i) => i + 10));
    final kp = await crypto.keyPairFromSeed(seed);
    final pub = await crypto.publicKeyBytes(kp);
    final keyId = await crypto.computeSenderKeyId(pub);

    final unsigned = WireMeshPacket(
      type: PacketType.sos,
      priority: QoSPriority.criticalP0,
      ttl: 12,
      hopCount: 0,
      msgIdBytes: Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
      senderKeyId: keyId,
      timestampSec: 1797070000,
      geoHint: const GeoDelta4(dx: -120, dy: 45),
      payload: WireCodec.encodeSosPayload(
        senderPublicKey: pub,
        senderName: 'Andrei Popescu',
        bloodType: 'A+',
        allergies: 'Penicilină',
        emergencyNote: 'Astm',
      ),
      signature: Uint8List(kEd25519SignatureBytes),
    );
    final signed = await crypto.signPacket(unsigned, kp);
    expect(signed.encode().length <= kMaxMeshPacketBytes, true);

    final forwarded = signed.copyForwarded().copyForwarded();
    expect(forwarded.ttl, 10);
    expect(forwarded.hopCount, 2);

    final decoded = WireMeshPacket.decode(forwarded.encode());
    expect(await crypto.verifyPacketSignature(decoded, pub), true);

    final wrongKp = await crypto.keyPairFromSeed(crypto.randomBytes(32));
    final wrongPub = await crypto.publicKeyBytes(wrongKp);
    expect(await crypto.verifyPacketSignature(decoded, wrongPub), false);
  });

  test('Squad AES-256-GCM encryption verifies header AAD and QR invite', () async {
    final crypto = MeshCrypto();
    final kp = await crypto.keyPairFromSeed(crypto.randomBytes(32));
    final pub = await crypto.publicKeyBytes(kp);
    final keyId = await crypto.computeSenderKeyId(pub);
    final squadKey = crypto.randomBytes(32);

    final stub = WireMeshPacket(
      type: PacketType.squadChat,
      priority: QoSPriority.normalP2,
      ttl: 6,
      hopCount: 0,
      msgIdBytes: crypto.randomBytes(8),
      senderKeyId: keyId,
      timestampSec: 1797071000,
      geoHint: const GeoDelta4(dx: 10, dy: -20),
      payload: Uint8List(0),
    );
    final plain = WireCodec.encodeSquadPlaintext(
      conversationId: 'dm:f-alex',
      subtype: 0,
      text: 'Ne vedem la Bar Nord #4!',
    );
    final enc = await crypto.encryptSquadPayload(
      squadRootKey: squadKey,
      plaintext: plain,
      aad: stub.aeadAad(),
    );
    final decrypted = await crypto.decryptSquadPayload(
      squadRootKey: squadKey,
      payload: enc,
      aad: stub.aeadAad(),
    );
    expect(decrypted, isNotNull);
    final decoded = WireCodec.decodeSquadPlaintext(decrypted!);
    expect(decoded.conversationId, 'dm:f-alex');
    expect(decoded.text, 'Ne vedem la Bar Nord #4!');

    // Tampered header AAD must fail GCM tag verification.
    final badAad = Uint8List.fromList(stub.aeadAad())..[0] = 0xFF;
    expect(
      await crypto.decryptSquadPayload(
        squadRootKey: squadKey,
        payload: enc,
        aad: badAad,
      ),
      isNull,
    );

    final qr = crypto.buildQrInviteUri(
      squadId: 'BP26-NEON-7C4D',
      squadRootKey: squadKey,
      mySigningPubKey: pub,
      myName: 'Andrei Popescu',
    );
    final parsed = crypto.parseQrInviteUri(qr);
    expect(parsed, isNotNull);
    expect(parsed!.peerName, 'Andrei Popescu');
    expect(parsed.squadRootKey, squadKey);
  });

  test('MeshRouter enforces QoS order, dedup, anti-flood rate limit, and digest', () {
    final router = MeshRouter(maxSeenCache: 100, bucketCapacity: 2, refillTokensPerSec: 0);
    WireMeshPacket mkPkt(PacketType t, QoSPriority p, int idByte, {int sender = 1}) {
      return WireMeshPacket(
        type: t,
        priority: p,
        ttl: 5,
        hopCount: 0,
        msgIdBytes: Uint8List.fromList([0, 0, 0, 0, 0, 0, 0, idByte]),
        senderKeyId: Uint8List.fromList([0, 0, 0, sender]),
        timestampSec: 1797071000,
        geoHint: const GeoDelta4(dx: 0, dy: 0),
        payload: Uint8List.fromList([1, 2, 3]),
        signature: WireMeshPacket.requiresSignature(t)
            ? Uint8List(kEd25519SignatureBytes)
            : null,
      );
    }

    final p3 = mkPkt(PacketType.zonePulse, QoSPriority.backgroundP3, 1);
    final p2 = mkPkt(PacketType.squadChat, QoSPriority.normalP2, 2);
    final p1 = mkPkt(PacketType.officialAlert, QoSPriority.highP1, 3);
    final p0 = mkPkt(PacketType.sos, QoSPriority.criticalP0, 4);

    router.enqueueOutbound(p3);
    router.enqueueOutbound(p2);
    router.enqueueOutbound(p1);
    router.enqueueOutbound(p0);

    final drained = router.drainOutbound(maxCount: 4);
    expect(drained.map((e) => e.priority), [
      QoSPriority.criticalP0,
      QoSPriority.highP1,
      QoSPriority.normalP2,
      QoSPriority.backgroundP3,
    ]);

    // Dedup check
    expect(
      router.evaluateInbound(
        packet: p2,
        signatureVerified: true,
        relayRole: RelayRole.relay,
        batteryPct: 80,
        isCharging: false,
      ),
      IngressDecision.dropDuplicate,
    );

    // Rate-limit spammer sender=99 after burst=2
    final now = DateTime.now();
    for (var i = 10; i < 13; i++) {
      final decision = router.evaluateInbound(
        packet: mkPkt(PacketType.squadChat, QoSPriority.normalP2, i, sender: 99),
        signatureVerified: true,
        relayRole: RelayRole.relay,
        batteryPct: 80,
        isCharging: false,
        now: now,
      );
      if (i < 12) {
        expect(decision, IngressDecision.acceptLocalAndForward);
      } else {
        expect(decision, IngressDecision.dropRateLimited);
      }
    }

    final digest = MeshRouter.decodeDigest(router.encodeRecentDigest(maxIds: 16));
    expect(digest.contains(p0.msgIdHex), true);
  });

  test('SqliteMeshStore persists identity, messages, and Store-and-Forward queue', () async {
    final store = SqliteMeshStore(
      factory: databaseFactoryFfi,
      dbPath: inMemoryDatabasePath,
    );
    await store.init();

    final id = StoredIdentity(
      userId: 'me-1',
      identitySeed: Uint8List(32),
      signingPubKey: Uint8List(32),
      squadRootKey: Uint8List(32),
      squadId: 'BP26-TEST',
      firstName: 'Radu',
      lastName: 'Pop',
      language: AppLanguage.ro,
      ghostMode: false,
      autoBatterySaver: true,
      notificationsEnabled: true,
      medicalCard: const MedicalCard(
        bloodType: 'O+',
        allergies: 'Niciuna',
        conditions: '',
        emergencyContact: '112',
      ),
    );
    await store.saveIdentity(id);
    final loadedId = await store.loadIdentity();
    expect(loadedId?.firstName, 'Radu');
    expect(loadedId?.lastName, 'Pop');

    await store.enqueueOutboundPacket(
      StoredOutboundPacket(
        msgIdHex: '00000000000000aa',
        priority: QoSPriority.criticalP0,
        rawBytes: Uint8List.fromList([1, 2, 3]),
        createdAtMs: 12345,
      ),
    );
    final queue = await store.loadOutboundQueue();
    expect(queue.length, 1);
    expect(queue.first.priority, QoSPriority.criticalP0);
    await store.close();
  });

  test('LocalMeshService integrates SQLite + Crypto + Router + Wire transport end-to-end', () async {
    final crypto = MeshCrypto();
    final transport = LoopbackSimTransport(
      crypto: crypto,
      squadRootKey: kDefaultSquadRootKey,
      autoTick: false,
    );
    final service = LocalMeshService(
      crypto: crypto,
      transport: transport,
      storeFactory: () async => SqliteMeshStore(
        factory: databaseFactoryFfi,
        dbPath: inMemoryDatabasePath,
      ),
      autoTick: false,
      // The loopback's virtual friends use the test key; share it.
      initialSquadKey: kDefaultSquadRootKey,
    );
    await service.initialize();
    expect(service.isInitialized, true);

    // 1. Valid vs Spoofed Ed25519 Official Alert over wire transport
    final beforeInvalid = service.router.packetsInvalidSignature;
    await transport.emitOfficialAlertPacket(text: 'Fake Alert', spoofed: true);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(service.router.packetsInvalidSignature, beforeInvalid + 1);
    expect(service.snapshot.messages.any((m) => m.text == 'Fake Alert'), false);

    await transport.emitOfficialAlertPacket(text: 'Evacuare Poarta B', spoofed: false);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(service.snapshot.messages.any((m) => m.text == 'Evacuare Poarta B'), true);

    // 2. Real AES-256-GCM incoming Squad DM
    await transport.emitEncryptedSquadChat(
      peerIndex: 0,
      conversationId: 'dm:f-alex',
      text: 'Mesaj criptat E2EE',
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(
      service.snapshot.messages.any(
        (m) => m.text == 'Mesaj criptat E2EE' && m.encryptedE2EE,
      ),
      true,
    );

    // 3. QR friend exchange
    final qr = service.buildQrInviteUri();
    expect(qr.startsWith('crowdhops://invite?'), true);
    expect(await service.acceptQrInvite(qr), true);

    // 4. Private LostPhone toggle does not broadcast to Squad group chat
    final squadBefore = service.snapshot.messages
        .where((m) => m.conversationId == 'group:squad-bp42')
        .length;
    service.toggleLostPhone('f-alex');
    expect(service.snapshot.friends.first.isLostPhone, true);
    expect(
      service.snapshot.messages
          .where((m) => m.conversationId == 'group:squad-bp42')
          .length,
      squadBefore,
    );

    // 5. Changing first/last name disconnects all friends, leaves all groups, & rotates keys
    final oldUserId = service.snapshot.me.id;
    final oldSquadCode = service.snapshot.me.squadCode;
    final oldQr = service.buildQrInviteUri();
    final extraGroupId = service.createGroup('Afterparty');
    expect(service.snapshot.messages.isNotEmpty, true);
    expect(service.snapshot.friends.isNotEmpty, true);
    expect(
      service.snapshot.conversations.any((c) => c.id == extraGroupId),
      true,
    );

    // Leaving a group individually works
    service.leaveGroup(extraGroupId);
    expect(
      service.snapshot.conversations.any((c) => c.id == extraGroupId),
      false,
    );

    // Renaming disconnects remaining friends & leaves remaining groups before rotating keys
    service.updateProfile(firstName: 'Mihai', lastName: 'Stan');
    for (var i = 0; i < 40 && service.snapshot.me.id == oldUserId; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }

    expect(service.snapshot.me.firstName, 'Mihai');
    expect(service.snapshot.me.lastName, 'Stan');
    expect(service.snapshot.friends, isEmpty);
    expect(service.snapshot.messages, isEmpty);
    expect(service.snapshot.notifications, isEmpty);
    expect(service.snapshot.conversations.length, 1);
    expect(service.snapshot.conversations.first.id, 'channel:official');
    expect(service.snapshot.me.id, isNot(oldUserId));
    expect(service.snapshot.me.squadCode, isNot(oldSquadCode));
    expect(service.buildQrInviteUri(), isNot(oldQr));

    // Old squad packets from previous friends can no longer be decrypted after key rotation.
    await transport.emitEncryptedSquadChat(
      peerIndex: 0,
      conversationId: 'dm:f-alex',
      text: 'Mesaj catre vechiul cont',
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(
      service.snapshot.messages.any((m) => m.text == 'Mesaj catre vechiul cont'),
      false,
    );

    service.dispose();
  });

  test('Adaptive MeshRouter switches between Sparse (10k scattered) and UltraDense (100k concert)', () {
    expect(MeshRegimePolicy.classify(4), CrowdRegime.sparse);
    expect(MeshRegimePolicy.classify(25), CrowdRegime.balanced);
    expect(MeshRegimePolicy.classify(120), CrowdRegime.ultraDense);

    final sparsePolicy = MeshRegimePolicy.forNeighbors(4);
    final densePolicy = MeshRegimePolicy.forNeighbors(120);
    expect(sparsePolicy.beaconIntervalMs < densePolicy.beaconIntervalMs, true);
    expect(sparsePolicy.maxRelayFanout > densePolicy.maxRelayFanout, true);
    expect(sparsePolicy.minRelayBatteryPct < densePolicy.minRelayBatteryPct, true);

    final router = MeshRouter(maxSeenCache: 200, bucketCapacity: 20, refillTokensPerSec: 1);
    final chatPkt = WireMeshPacket(
      type: PacketType.squadChat,
      priority: QoSPriority.normalP2,
      ttl: 8,
      hopCount: 0,
      msgIdBytes: Uint8List.fromList([0, 0, 0, 0, 0, 0, 0, 0x77]),
      senderKeyId: Uint8List.fromList([0, 0, 0, 1]),
      timestampSec: 1797071000,
      geoHint: const GeoDelta4(dx: 0, dy: 0),
      payload: Uint8List.fromList([1, 2, 3]),
    );

    // In 100k ultraDense mode, phone with 50% battery does NOT relay P2 (min=60%),
    // whereas P0 SOS bypasses down to >5%.
    final dense50Decision = router.evaluateInbound(
      packet: chatPkt,
      signatureVerified: true,
      relayRole: RelayRole.relay,
      batteryPct: 50,
      isCharging: false,
      activeNeighbors: 120,
    );
    expect(dense50Decision, IngressDecision.acceptLocalOnly);

    // Super-node with 85% battery queues forward, then cancels via Trickle when neighbor echoes it (k=2).
    final chatPkt2 = WireMeshPacket(
      type: PacketType.squadChat,
      priority: QoSPriority.normalP2,
      ttl: 8,
      hopCount: 0,
      msgIdBytes: Uint8List.fromList([0, 0, 0, 0, 0, 0, 0, 0x88]),
      senderKeyId: Uint8List.fromList([0, 0, 0, 2]),
      timestampSec: 1797071000,
      geoHint: const GeoDelta4(dx: 0, dy: 0),
      payload: Uint8List.fromList([1, 2, 3]),
    );
    expect(
      router.evaluateInbound(
        packet: chatPkt2,
        signatureVerified: true,
        relayRole: RelayRole.relay,
        batteryPct: 85,
        isCharging: false,
        activeNeighbors: 120,
      ),
      IngressDecision.acceptLocalAndForward,
    );
    expect(router.pendingOutboundCount, 1);

    // Overhearing the same packet relayed by another neighbor triggers Trickle suppression (k=2).
    router.evaluateInbound(
      packet: chatPkt2,
      signatureVerified: true,
      relayRole: RelayRole.relay,
      batteryPct: 85,
      isCharging: false,
      activeNeighbors: 120,
    );
    expect(router.packetsSuppressedTrickle, 1);
    expect(router.pendingOutboundCount, 0);
  });

  test('LocalMeshService supports QR friend exchange, safety codes, and group QR invites', () async {
    final crypto = MeshCrypto();
    final alice = LocalMeshService(
      crypto: crypto,
      transport: LoopbackSimTransport(
        crypto: crypto,
        squadRootKey: kDefaultSquadRootKey,
        autoTick: false,
      ),
      storeFactory: () async => InMemoryMeshStore(),
      autoTick: false,
    );
    final bob = LocalMeshService(
      crypto: crypto,
      transport: LoopbackSimTransport(
        crypto: crypto,
        squadRootKey: kDefaultSquadRootKey,
        autoTick: false,
      ),
      storeFactory: () async => InMemoryMeshStore(),
      autoTick: false,
    );
    await Future.wait([alice.initialize(), bob.initialize()]);

    // Friend QR key exchange & symmetric safety code
    final aliceCode = await alice.myContactCode();
    final bobCode = await bob.myContactCode();
    expect(aliceCode.startsWith('crowdhops://friend?'), true);

    final resA = await alice.addFriendFromCode(bobCode);
    final resB = await bob.addFriendFromCode(aliceCode);
    expect(resA.alreadyKnown, false);
    expect(resB.alreadyKnown, false);
    expect(resA.safetyCode, resB.safetyCode);
    expect(alice.snapshot.conversations.any((c) => c.id == 'dm:${resA.friendId}'), true);

    // Group QR invite & join
    final groupId = alice.createGroup('Afterparty Cort');
    final inviteCode = await alice.groupInviteCode(groupId);
    expect(inviteCode.startsWith('crowdhops://join?'), true);

    final joined = await bob.joinGroupFromCode(inviteCode);
    expect(joined.alreadyMember, false);
    expect(joined.name, 'Afterparty Cort');
    expect(bob.snapshot.conversations.any((c) => c.id == joined.conversationId), true);

    final joinedAgain = await bob.joinGroupFromCode(inviteCode);
    expect(joinedAgain.alreadyMember, true);

    alice.dispose();
    bob.dispose();
  });

  test('LocalMeshService requires onboarding on fresh install and persists name', () async {
    final store = InMemoryMeshStore();
    final crypto = MeshCrypto();
    final firstRun = LocalMeshService(
      crypto: crypto,
      transport: LoopbackSimTransport(
        crypto: crypto,
        squadRootKey: kDefaultSquadRootKey,
        autoTick: false,
      ),
      storeFactory: () async => store,
      autoTick: false,
      requireOnboarding: true,
    );
    await firstRun.initialize();
    expect(firstRun.snapshot.me.needsOnboarding, true);
    expect(firstRun.snapshot.me.fullName, isEmpty);
    expect(firstRun.snapshot.friends, isEmpty);
    expect(firstRun.snapshot.conversations.length, 1);
    expect(firstRun.snapshot.conversations.first.id, 'channel:official');

    firstRun.completeOnboarding(firstName: 'Maria', lastName: 'Dobre');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(firstRun.snapshot.me.needsOnboarding, false);
    expect(firstRun.snapshot.me.fullName, 'Maria Dobre');
    firstRun.dispose();

    // Second launch using the same persisted store skips onboarding.
    final secondRun = LocalMeshService(
      crypto: crypto,
      transport: LoopbackSimTransport(
        crypto: crypto,
        squadRootKey: kDefaultSquadRootKey,
        autoTick: false,
      ),
      storeFactory: () async => store,
      autoTick: false,
      requireOnboarding: true,
    );
    await secondRun.initialize();
    expect(secondRun.snapshot.me.needsOnboarding, false);
    expect(secondRun.snapshot.me.fullName, 'Maria Dobre');
    secondRun.dispose();
  });

  test('1-scan QR sends offline friendHandshake popup and enables bidirectional E2EE DMs', () async {
    final bus = _InMemoryRadioBus();
    final alice = LocalMeshService(
      transport: _RadioEndpointTransport('alice-ble', bus),
      storeFactory: () async => InMemoryMeshStore(),
      autoTick: false,
      requireOnboarding: true,
    );
    final bob = LocalMeshService(
      transport: _RadioEndpointTransport('bob-ble', bus),
      storeFactory: () async => InMemoryMeshStore(),
      autoTick: false,
      requireOnboarding: true,
    );
    await Future.wait([alice.initialize(), bob.initialize()]);
    alice.completeOnboarding(firstName: 'Alice', lastName: 'Pop');
    bob.completeOnboarding(firstName: 'Bob', lastName: 'Ionescu');

    // Only Bob scans Alice's QR code (1 scan total!)
    final aliceQr = await alice.myContactCode();
    final bobAdd = await bob.addFriendFromCode(aliceQr);
    await Future<void>.delayed(const Duration(milliseconds: 60));

    // Alice automatically receives a friend request popup with identical 8-digit safety code
    expect(alice.snapshot.pendingFriendRequests.length, 1);
    final req = alice.snapshot.pendingFriendRequests.first;
    expect(req.name, 'Bob Ionescu');
    expect(req.safetyCode, bobAdd.safetyCode);

    // Alice taps Accept -> both are now E2EE friends
    await alice.acceptFriendRequest(req.contactId);
    expect(alice.snapshot.pendingFriendRequests, isEmpty);
    expect(alice.snapshot.friends.any((f) => f.name == 'Bob Ionescu'), true);

    // Bidirectional X25519 E2EE DMs work immediately without a second scan!
    final bobDmToAlice = 'dm:${bobAdd.friendId}';
    bob.sendMessage(bobDmToAlice, 'Salut Alice, merge 1-scan!');
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(
      alice.snapshot.messages.any(
        (m) => m.text == 'Salut Alice, merge 1-scan!' && m.encryptedE2EE,
      ),
      true,
    );

    final aliceFriendBob = alice.snapshot.friends.firstWhere((f) => f.name == 'Bob Ionescu');
    alice.sendMessage('dm:${aliceFriendBob.id}', 'Super Bob, te vad!');
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(
      bob.snapshot.messages.any(
        (m) => m.text == 'Super Bob, te vad!' && m.encryptedE2EE,
      ),
      true,
    );

    alice.dispose();
    bob.dispose();
  });

  test('1-to-1 personal X25519 keys encrypt offline live Map/Radar location and Smart Meeting', () async {
    final bus = _InMemoryRadioBus();
    final alice = LocalMeshService(
      transport: _RadioEndpointTransport('alice-ble', bus),
      storeFactory: () async => InMemoryMeshStore(),
      autoTick: false,
      requireOnboarding: true,
    );
    final bob = LocalMeshService(
      transport: _RadioEndpointTransport('bob-ble', bus),
      storeFactory: () async => InMemoryMeshStore(),
      autoTick: false,
      requireOnboarding: true,
    );
    final charlie = LocalMeshService(
      transport: _RadioEndpointTransport('charlie-stranger', bus),
      storeFactory: () async => InMemoryMeshStore(),
      autoTick: false,
      requireOnboarding: true,
    );
    await Future.wait([alice.initialize(), bob.initialize(), charlie.initialize()]);
    alice.completeOnboarding(firstName: 'Alice', lastName: 'Pop');
    bob.completeOnboarding(firstName: 'Bob', lastName: 'Ionescu');
    charlie.completeOnboarding(firstName: 'Charlie', lastName: 'Strainer');

    // 1-scan QR pairing + offline accept: zero shared group keys needed.
    final aliceQr = await alice.myContactCode();
    final bobAdd = await bob.addFriendFromCode(aliceQr);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await alice.acceptFriendRequest(alice.snapshot.pendingFriendRequests.first.contactId);

    // 1. Live Map/Radar position encrypted via Alice's personal X25519 key to Bob.
    bus.capturedPackets.clear();
    alice.setMyDelta(const GeoDelta4(dx: 145, dy: -92));
    await alice.publishEncryptedPosition();
    await Future<void>.delayed(const Duration(milliseconds: 80));

    final bobViewOfAlice =
        bob.snapshot.friends.firstWhere((f) => f.id == bobAdd.friendId);
    expect(bobViewOfAlice.delta.dx, 145);
    expect(bobViewOfAlice.delta.dy, -92);
    // Position pings update Map/Radar silently without spamming DM chat history.
    expect(bob.snapshot.messages.where((m) => m.conversationId == 'dm:${bobAdd.friendId}'), isEmpty);

    // Every wire packet in transit hides clear coordinates from strangers / relays.
    for (final raw in bus.capturedPackets) {
      final wire = WireMeshPacket.decode(raw);
      expect(wire.geoHint.dx, kGhostCoordSentinel);
      expect(wire.geoHint.dy, kGhostCoordSentinel);
    }
    expect(charlie.snapshot.friends, isEmpty);

    // 2. 1-to-1 Smart Meeting proposal in DM sealed with personal X25519 key.
    final bobMessagesBefore = bob.snapshot.messages.length;
    final aliceFriendBob = alice.snapshot.friends.firstWhere((f) => f.name == 'Bob Ionescu');
    alice.proposeSmartMeeting(
      'dm:${aliceFriendBob.id}',
      const MeetingRecommendation(
        zoneId: 1,
        zoneName: 'Main Stage',
        delta: GeoDelta4(dx: 80, dy: 40),
        avgDistM: 95,
        maxDistM: 120,
        neighborDensity: 25,
        memberDistances: {'Bob': 95},
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));

    final bobDmMsgs = bob.snapshot.messages
        .where((m) => m.conversationId == 'dm:${bobAdd.friendId}')
        .toList();
    expect(bobDmMsgs.length, 1);
    expect(bobDmMsgs.first.type, PacketType.squadLocation);
    expect(bobDmMsgs.first.encryptedE2EE, true);
    expect(bobDmMsgs.first.text, contains('Main Stage'));
    // Stranger cannot decrypt Alice's 1-to-1 Smart Meeting proposal.
    expect(charlie.snapshot.messages.any((m) => m.text.contains('Main Stage')), false);
    expect(charlie.snapshot.messages.where((m) => m.type != PacketType.officialAlert), isEmpty);
    expect(bob.snapshot.messages.length, bobMessagesBefore + 1);

    alice.dispose();
    bob.dispose();
    charlie.dispose();
  });

  test('Signed unfriend & account burn remove you from friend list too; forged unfriend rejected',
      () async {
    final bus = _InMemoryRadioBus();
    final alice = LocalMeshService(
      transport: _RadioEndpointTransport('alice-ble', bus),
      storeFactory: () async => InMemoryMeshStore(),
      autoTick: false,
      requireOnboarding: true,
    );
    final bob = LocalMeshService(
      transport: _RadioEndpointTransport('bob-ble', bus),
      storeFactory: () async => InMemoryMeshStore(),
      autoTick: false,
      requireOnboarding: true,
    );
    await Future.wait([alice.initialize(), bob.initialize()]);
    alice.completeOnboarding(firstName: 'Alice', lastName: 'Pop');
    bob.completeOnboarding(firstName: 'Bob', lastName: 'Ionescu');

    final aliceQr = await alice.myContactCode();
    await bob.addFriendFromCode(aliceQr);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await alice.acceptFriendRequest(alice.snapshot.pendingFriendRequests.first.contactId);
    expect(bob.snapshot.friends.any((f) => f.name == 'Alice Pop'), true);
    expect(alice.snapshot.friends.any((f) => f.name == 'Bob Ionescu'), true);

    // 1. A stranger forging an unfriend packet claiming to be Alice is rejected by Ed25519!
    final crypto = MeshCrypto();
    final attackerKp = await crypto.keyPairFromSeed(crypto.randomBytes(32));
    final aliceOnBob = bob.snapshot.friends.firstWhere((f) => f.name == 'Alice Pop');
    final aliceKeyBytes = Uint8List.fromList([
      for (var i = 0; i < 8; i += 2)
        int.parse(aliceOnBob.ephemeralIdHex.substring(i, i + 2), radix: 16),
    ]);
    final forgedUnsigned = WireMeshPacket(
      type: PacketType.unfriend,
      priority: QoSPriority.highP1,
      ttl: 6,
      hopCount: 0,
      msgIdBytes: crypto.randomBytes(8),
      senderKeyId: aliceKeyBytes,
      timestampSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      geoHint: const GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel),
      payload: WireCodec.encodeUnfriendPayload(targetKeyId: null),
    );
    final forged = await crypto.signPacket(forgedUnsigned, attackerKp);
    bus.broadcast('attacker-ble', forged.encode());
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(bob.snapshot.friends.any((f) => f.name == 'Alice Pop'), true);

    // 2. Alice burns/renames her account -> signed unfriend(all) sent before rekey -> Bob removes Alice too!
    alice.updateProfile(firstName: 'Elena', lastName: 'Noua');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(alice.snapshot.friends, isEmpty);
    expect(bob.snapshot.friends, isEmpty);
    expect(bob.snapshot.conversations.any((c) => c.kind == ConversationKind.dm), false);

    alice.dispose();
    bob.dispose();
  });

  test('Group leave keeps group with >=2 members and auto-deletes when only 1 person remains',
      () async {
    final bus = _InMemoryRadioBus();
    final alice = LocalMeshService(
      transport: _RadioEndpointTransport('alice-ble', bus),
      storeFactory: () async => InMemoryMeshStore(),
      autoTick: false,
      requireOnboarding: true,
    );
    final bob = LocalMeshService(
      transport: _RadioEndpointTransport('bob-ble', bus),
      storeFactory: () async => InMemoryMeshStore(),
      autoTick: false,
      requireOnboarding: true,
    );
    final carol = LocalMeshService(
      transport: _RadioEndpointTransport('carol-ble', bus),
      storeFactory: () async => InMemoryMeshStore(),
      autoTick: false,
      requireOnboarding: true,
    );
    await Future.wait([alice.initialize(), bob.initialize(), carol.initialize()]);
    alice.completeOnboarding(firstName: 'Alice', lastName: 'A');
    bob.completeOnboarding(firstName: 'Bob', lastName: 'B');
    carol.completeOnboarding(firstName: 'Carol', lastName: 'C');

    final groupId = alice.createGroup('Plaja Squad');
    final invite = await alice.groupInviteCode(groupId);
    await bob.joinGroupFromCode(invite);
    await carol.joinGroupFromCode(invite);

    // Bob and Carol say hi so Alice tracks all 3 members in the group.
    bob.sendMessage(groupId, 'Salut de la Bob');
    carol.sendMessage(groupId, 'Salut de la Carol');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final aliceGroup = alice.snapshot.conversations.firstWhere((c) => c.id == groupId);
    expect(aliceGroup.memberIds.length, 3);

    // Carol leaves -> 2 members remain (Alice + Bob) -> group stays alive on Alice!
    carol.leaveGroup(groupId);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(carol.snapshot.conversations.any((c) => c.id == groupId), false);
    expect(alice.snapshot.conversations.any((c) => c.id == groupId), true);
    expect(
      alice.snapshot.conversations.firstWhere((c) => c.id == groupId).memberIds.length,
      2,
    );

    // Bob leaves -> only 1 person (Alice) remains -> group is automatically deleted on Alice!
    bob.leaveGroup(groupId);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(bob.snapshot.conversations.any((c) => c.id == groupId), false);
    expect(alice.snapshot.conversations.any((c) => c.id == groupId), false);

    alice.dispose();
    bob.dispose();
    carol.dispose();
  });

  test('Only group admin can delete a group for everyone offline; non-admin attempts are rejected', () async {
    final bus = _InMemoryRadioBus();
    final alice = LocalMeshService(
      transport: _RadioEndpointTransport('alice-ble', bus),
      storeFactory: () async => InMemoryMeshStore(),
      autoTick: false,
      requireOnboarding: true,
    );
    final bob = LocalMeshService(
      transport: _RadioEndpointTransport('bob-ble', bus),
      storeFactory: () async => InMemoryMeshStore(),
      autoTick: false,
      requireOnboarding: true,
    );
    final carol = LocalMeshService(
      transport: _RadioEndpointTransport('carol-ble', bus),
      storeFactory: () async => InMemoryMeshStore(),
      autoTick: false,
      requireOnboarding: true,
    );
    await Future.wait([alice.initialize(), bob.initialize(), carol.initialize()]);
    alice.completeOnboarding(firstName: 'Alice', lastName: 'Admin');
    bob.completeOnboarding(firstName: 'Bob', lastName: 'Member');
    carol.completeOnboarding(firstName: 'Carol', lastName: 'Member');

    final groupId = alice.createGroup('VIP Squad');
    final invite = await alice.groupInviteCode(groupId);
    await bob.joinGroupFromCode(invite);
    await carol.joinGroupFromCode(invite);

    expect(alice.isGroupAdmin(groupId), true);
    expect(bob.isGroupAdmin(groupId), false);
    expect(carol.isGroupAdmin(groupId), false);

    // Non-admin Bob calling deleteGroup() does nothing locally or remotely.
    bob.deleteGroup(groupId);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(alice.snapshot.conversations.any((c) => c.id == groupId), true);
    expect(bob.snapshot.conversations.any((c) => c.id == groupId), true);
    expect(carol.snapshot.conversations.any((c) => c.id == groupId), true);

    // Even a validly Ed25519-signed groupDelete from a non-admin attacker is ignored!
    final crypto = MeshCrypto();
    final attackerSeed = crypto.randomBytes(32);
    final attackerKp = await crypto.keyPairFromSeed(attackerSeed);
    final attackerPub = Uint8List.fromList((await attackerKp.extractPublicKey()).bytes);
    final attackerId = await crypto.computeSenderKeyId(attackerPub);
    final forgedDelete = await crypto.signPacket(
      WireMeshPacket(
        type: PacketType.groupDelete,
        priority: QoSPriority.highP1,
        ttl: 6,
        hopCount: 0,
        msgIdBytes: crypto.randomBytes(8),
        senderKeyId: attackerId,
        timestampSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        geoHint: const GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel),
        payload: WireCodec.encodeGroupDeletePayload(
          adminPublicKey: attackerPub,
          conversationId: groupId,
        ),
      ),
      attackerKp,
    );
    bus.broadcast('attacker-ble', forgedDelete.encode());
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(alice.snapshot.conversations.any((c) => c.id == groupId), true);
    expect(bob.snapshot.conversations.any((c) => c.id == groupId), true);
    expect(carol.snapshot.conversations.any((c) => c.id == groupId), true);

    // Now Admin Alice deletes the group -> removed offline on Alice, Bob, and Carol!
    alice.deleteGroup(groupId);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(alice.snapshot.conversations.any((c) => c.id == groupId), false);
    expect(bob.snapshot.conversations.any((c) => c.id == groupId), false);
    expect(carol.snapshot.conversations.any((c) => c.id == groupId), false);

    alice.dispose();
    bob.dispose();
    carol.dispose();
  });

  test('Native hardware transport requests permissions on onboarding, sends once per packet, and bounds long E2EE DMs', () async {
    final bus = _InMemoryRadioBus();
    final nativeA = _TrackingNativeEndpointTransport('native-a', bus);
    final nativeB = _RadioEndpointTransport('native-b', bus);

    final alice = LocalMeshService(
      transport: nativeA,
      storeFactory: () async => InMemoryMeshStore(),
      autoTick: false,
      requireOnboarding: true,
    );
    final bob = LocalMeshService(
      transport: nativeB,
      storeFactory: () async => InMemoryMeshStore(),
      autoTick: false,
      requireOnboarding: true,
    );
    await Future.wait([alice.initialize(), bob.initialize()]);

    // Before onboarding completes, native permissions are not popped prematurely.
    expect(nativeA.permissionRequests, 0);
    alice.completeOnboarding(firstName: 'Alice', lastName: 'Native');
    bob.completeOnboarding(firstName: 'Bob', lastName: 'Native');
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(nativeA.permissionRequests, 1);
    expect(nativeA.startCalls, greaterThanOrEqualTo(2));

    // Pair Alice <-> Bob via 1-scan QR so Alice has a QR friend in _snapshot.friends.
    final bobQr = await bob.myContactCode();
    await alice.addFriendFromCode(bobQr);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await bob.acceptFriendRequest(bob.snapshot.pendingFriendRequests.first.contactId);

    nativeA.broadcastCount = 0;
    nativeA.targetedCount = 0;

    // Send a DM longer than 103 bytes -> must truncate UTF-8 cleanly, use DmCipher,
    // broadcast exactly once on native hardware, and arrive intact at Bob!
    final aliceFriend = alice.snapshot.friends.first;
    final longText = List.filled(140, 'A').join();
    alice.sendMessage('dm:${aliceFriend.id}', longText);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(nativeA.broadcastCount, 1);
    expect(nativeA.targetedCount, 0);
    final bobDm = bob.snapshot.messages.where((m) => m.type == PacketType.directMessage).toList();
    expect(bobDm, hasLength(1));
    expect(bobDm.first.text.length, 103);

    alice.dispose();
    bob.dispose();
  });
}

class _TrackingNativeEndpointTransport extends _RadioEndpointTransport {
  int permissionRequests = 0;
  int startCalls = 0;
  int broadcastCount = 0;
  int targetedCount = 0;

  _TrackingNativeEndpointTransport(super.nodeId, super.bus);

  @override
  bool get isNativeHardware => true;

  @override
  Future<bool> requestPermissions() async {
    permissionRequests++;
    return true;
  }

  @override
  Future<void> start({required String displayName}) async {
    startCalls++;
  }

  @override
  Future<void> broadcastPacket(Uint8List packetBytes, {String? slot}) async {
    broadcastCount++;
    await super.broadcastPacket(packetBytes);
  }

  @override
  Future<void> sendPacketToPeer(String peerId, Uint8List packetBytes, {String? slot}) async {
    targetedCount++;
    await super.sendPacketToPeer(peerId, packetBytes);
  }
}
