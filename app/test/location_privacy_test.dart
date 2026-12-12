import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crowdhops/backend/crypto/mesh_crypto.dart';
import 'package:crowdhops/backend/local_mesh_service.dart';
import 'package:crowdhops/backend/protocol/wire_codec.dart';
import 'package:crowdhops/backend/storage/local_store.dart';
import 'package:crowdhops/backend/transport/mesh_transport.dart';
import 'package:crowdhops/crypto/contact_code.dart';
import 'package:crowdhops/crypto/key_vault.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Records every byte a phone puts on air and lets the test deliver packets
/// and beacons to it, as a neighbour would.
class RecordingTransport implements MeshTransport {
  final beacons = <Uint8List>[];
  final sent = <Uint8List>[];
  final _beaconCtrl = StreamController<InboundBeaconEvent>.broadcast();
  final _packetCtrl = StreamController<InboundPacketEvent>.broadcast();
  final _peerCtrl = StreamController<int>.broadcast();
  final _gnssCtrl = StreamController<GeoDelta4>.broadcast();

  List<WireMeshPacket> get sentPackets =>
      sent.map(WireMeshPacket.decode).toList();

  void deliver(String fromPeer, Uint8List raw) =>
      _packetCtrl.add(InboundPacketEvent(peerId: fromPeer, rawPacket: raw));

  void deliverBeacon(String fromPeer, BeaconFrame frame) => _beaconCtrl
      .add(InboundBeaconEvent(peerId: fromPeer, frame: frame, rssi: -50));

  @override
  Stream<InboundBeaconEvent> get inboundBeacons => _beaconCtrl.stream;
  @override
  Stream<InboundPacketEvent> get inboundPackets => _packetCtrl.stream;
  @override
  Stream<int> get peerCountStream => _peerCtrl.stream;
  @override
  Stream<GeoDelta4> get gnssDeltaStream => _gnssCtrl.stream;
  @override
  bool get isNativeHardware => false;
  @override
  int get connectedPeerCount => 3;
  @override
  Future<bool> requestPermissions() async => true;
  @override
  Future<void> start({required String displayName}) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> updateLocalBeacon(Uint8List frame) async => beacons.add(frame);
  @override
  Future<void> broadcastPacket(Uint8List bytes) async => sent.add(bytes);
  @override
  Future<void> sendPacketToPeer(String peerId, Uint8List bytes) async =>
      sent.add(bytes);
  @override
  void dispose() {
    _beaconCtrl.close();
    _packetCtrl.close();
    _peerCtrl.close();
    _gnssCtrl.close();
  }
}

class Phone {
  Phone(this.service, this.transport);
  final LocalMeshService service;
  final RecordingTransport transport;
}

Future<Phone> phone(Directory dir, String name) async {
  final transport = RecordingTransport();
  final service = LocalMeshService(
    transport: transport,
    storeFactory: () async => SqliteMeshStore(
      factory: databaseFactoryFfi,
      dbPath: '${dir.path}/$name.db',
    ),
    autoTick: false,
    keyVault: KeyVault(MemorySecretStore()),
  );
  await service.initialize();
  return Phone(service, transport);
}

Uint8List hexBytes(String hex) => Uint8List.fromList([
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ]);

/// A position packet as another phone would send it.
Future<WireMeshPacket> positionPacket({
  required Uint8List squadKey,
  required Uint8List senderKeyId,
  required GeoDelta4 delta,
  int hopCount = 0,
  int? timestampSec,
}) async {
  final crypto = MeshCrypto();
  final stub = WireMeshPacket(
    type: PacketType.squadLocation,
    priority: QoSPriority.normalP2,
    ttl: 6 - hopCount,
    hopCount: hopCount,
    msgIdBytes: crypto.randomBytes(8),
    senderKeyId: senderKeyId,
    timestampSec: timestampSec ?? DateTime.now().millisecondsSinceEpoch ~/ 1000,
    geoHint: const GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel),
    payload: Uint8List(0),
  );
  final enc = await crypto.encryptSquadPayload(
    squadRootKey: squadKey,
    plaintext: WireCodec.encodePositionPlaintext(delta: delta, batteryPct: 70),
    aad: stub.aeadAad(),
  );
  return WireMeshPacket(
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
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 60));

bool isHidden(GeoDelta4 d) =>
    d.dx == kGhostCoordSentinel && d.dy == kGhostCoordSentinel;

void main() {
  sqfliteFfiInit();
  late Directory dir;
  const here = GeoDelta4(dx: 120, dy: -45);

  setUp(() => dir = Directory.systemTemp.createTempSync('crowdhops_loc_'));
  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // SQLite may still hold the file on Windows; temp cleanup handles it.
    }
  });

  group('what leaves the phone', () {
    test('the Bluetooth beacon never carries coordinates', () async {
      final ana = await phone(dir, 'ana');
      ana.service.setMyDelta(here);
      ana.service.setBatteryPct(80);
      await settle();

      expect(ana.transport.beacons, isNotEmpty);
      for (final raw in ana.transport.beacons) {
        expect(BeaconFrame.decode(raw).isGhostLocation, isTrue);
      }
      ana.service.dispose();
    });

    test('the position goes out encrypted with the squad key only', () async {
      final ana = await phone(dir, 'ana');
      ana.service.setMyDelta(here);
      await ana.service.publishEncryptedPosition();

      // The router may hand the same packet to several neighbours.
      final loc = {
        for (final p in ana.transport.sentPackets)
          if (p.type == PacketType.squadLocation) p.msgIdHex: p,
      };
      expect(loc, hasLength(1));
      final p = loc.values.single;
      expect(isHidden(p.geoHint), isTrue, reason: 'header must not leak it');

      // Bytes on air do not contain the coordinates in clear.
      final raw = p.encode();
      final dxBytes = [(here.dx >> 8) & 0xFF, here.dx & 0xFF,
          (here.dy >> 8) & 0xFF, here.dy & 0xFF];
      var found = false;
      for (var i = 0; i + 4 <= raw.length; i++) {
        if (raw[i] == dxBytes[0] && raw[i + 1] == dxBytes[1] &&
            raw[i + 2] == dxBytes[2] && raw[i + 3] == dxBytes[3]) {
          found = true;
        }
      }
      expect(found, isFalse);

      final crypto = MeshCrypto();
      final withKey = await crypto.decryptSquadPayload(
          squadRootKey: kDefaultSquadRootKey,
          payload: p.payload,
          aad: p.aeadAad());
      expect(WireCodec.decodePositionPlaintext(withKey!)!.delta.dx, here.dx);
      expect(WireCodec.decodePositionPlaintext(withKey)!.delta.dy, here.dy);

      final stranger = await crypto.decryptSquadPayload(
          squadRootKey: crypto.randomBytes(32),
          payload: p.payload,
          aad: p.aeadAad());
      expect(stranger, isNull);
      ana.service.dispose();
    });

    test('chat message headers do not carry the position', () async {
      final ana = await phone(dir, 'ana');
      ana.service.setMyDelta(here);
      ana.service.sendMessage('group:squad-bp42', 'salut');
      await settle();

      final chats = ana.transport.sentPackets
          .where((p) => p.type == PacketType.squadChat);
      expect(chats, isNotEmpty);
      expect(chats.every((p) => isHidden(p.geoHint)), isTrue);
      ana.service.dispose();
    });

    test('ghost mode sends no position at all', () async {
      final ana = await phone(dir, 'ana');
      ana.service.toggleGhostMode();
      await settle();
      await ana.service.publishEncryptedPosition();
      expect(
        ana.transport.sentPackets.where((p) => p.type == PacketType.squadLocation),
        isEmpty,
      );
      ana.service.dispose();
    });
  });

  group('what a friend sees', () {
    test('a friend gets the position, end to end between two phones',
        () async {
      final ana = await phone(dir, 'ana');
      final bob = await phone(dir, 'bob');
      final r = await bob.service.addFriendFromCode(await ana.service.myContactCode());

      ana.service.setMyDelta(here);
      await ana.service.publishEncryptedPosition();
      final packet = ana.transport.sentPackets
          .lastWhere((p) => p.type == PacketType.squadLocation);
      bob.transport.deliver('ble-neighbour', packet.encode());
      await settle();

      final anaOnBob =
          bob.service.snapshot.friends.firstWhere((f) => f.id == r.friendId);
      expect(anaOnBob.delta.dx, here.dx);
      expect(anaOnBob.delta.dy, here.dy);
      // Nothing about Ana appears in Bob's chat.
      expect(bob.service.snapshot.messages.any((m) => m.senderId == 'ble-neighbour'),
          isFalse);
      ana.service.dispose();
      bob.service.dispose();
    });

    test('a friend relaying someone else\'s position is not moved', () async {
      final ana = await phone(dir, 'ana');
      final carol = await phone(dir, 'carol');
      final bob = await phone(dir, 'bob');
      final rAna = await bob.service.addFriendFromCode(await ana.service.myContactCode());
      final rCarol =
          await bob.service.addFriendFromCode(await carol.service.myContactCode());
      final carolBefore = bob.service.snapshot.friends
          .firstWhere((f) => f.id == rCarol.friendId)
          .delta;

      final anaKey = (await ContactCode.parse(await ana.service.myContactCode()))
          .identity
          .keyId;
      final relayed = await positionPacket(
        squadKey: kDefaultSquadRootKey,
        senderKeyId: anaKey,
        delta: here,
        hopCount: 1,
      );
      // Carol's phone hands Bob a packet that Ana sent.
      bob.transport.deliver(rCarol.friendId, relayed.encode());
      await settle();

      final friends = bob.service.snapshot.friends;
      expect(friends.firstWhere((f) => f.id == rAna.friendId).delta.dx, here.dx);
      final carolAfter = friends.firstWhere((f) => f.id == rCarol.friendId).delta;
      expect(carolAfter.dx, carolBefore.dx);
      expect(carolAfter.dy, carolBefore.dy);
      ana.service.dispose();
      carol.service.dispose();
      bob.service.dispose();
    });

    test('wrong squad key, strangers and old positions change nothing',
        () async {
      final ana = await phone(dir, 'ana');
      final bob = await phone(dir, 'bob');
      final r = await bob.service.addFriendFromCode(await ana.service.myContactCode());
      final anaKey = hexBytes(r.friendId.substring(2));
      Future<GeoDelta4> anaOnBob() async {
        await settle();
        return bob.service.snapshot.friends.firstWhere((f) => f.id == r.friendId).delta;
      }

      final start = await anaOnBob();
      final crypto = MeshCrypto();

      // Encrypted with another group's key: unreadable, ignored.
      bob.transport.deliver('x', (await positionPacket(
        squadKey: crypto.randomBytes(32),
        senderKeyId: anaKey,
        delta: here,
      )).encode());
      expect((await anaOnBob()).dx, start.dx);

      // A squad member Bob never added as a friend: not shown.
      final friendsBefore = bob.service.snapshot.friends.length;
      bob.transport.deliver('x', (await positionPacket(
        squadKey: kDefaultSquadRootKey,
        senderKeyId: crypto.randomBytes(4),
        delta: here,
      )).encode());
      await settle();
      expect(bob.service.snapshot.friends.length, friendsBefore);

      // Newer position applies; an older one arriving late does not.
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      bob.transport.deliver('x', (await positionPacket(
        squadKey: kDefaultSquadRootKey,
        senderKeyId: anaKey,
        delta: here,
        timestampSec: now,
      )).encode());
      expect((await anaOnBob()).dx, here.dx);
      bob.transport.deliver('x', (await positionPacket(
        squadKey: kDefaultSquadRootKey,
        senderKeyId: anaKey,
        delta: const GeoDelta4(dx: -900, dy: 900),
        timestampSec: now - 60,
      )).encode());
      expect((await anaOnBob()).dx, here.dx);
      ana.service.dispose();
      bob.service.dispose();
    });

    test('coordinates in a beacon are ignored (beacons can be faked)',
        () async {
      final ana = await phone(dir, 'ana');
      final bob = await phone(dir, 'bob');
      final r = await bob.service.addFriendFromCode(await ana.service.myContactCode());
      final before =
          bob.service.snapshot.friends.firstWhere((f) => f.id == r.friendId).delta;

      bob.transport.deliverBeacon(
        r.friendId,
        BeaconFrame(
          isSos: false,
          isLostPhone: false,
          isRelayEligible: true,
          flashSyncActive: false,
          isCharging: false,
          batteryBucket: 5,
          zoneId: 1,
          ephemeralNodeId: Uint8List(4),
          geoDelta: const GeoDelta4(dx: 3000, dy: 3000),
          neighborCount: 1,
          flashColorHue: 0,
          squadTag: Uint8List(6),
        ),
      );
      await settle();
      final after =
          bob.service.snapshot.friends.firstWhere((f) => f.id == r.friendId).delta;
      expect(after.dx, before.dx);
      expect(after.dy, before.dy);
      ana.service.dispose();
      bob.service.dispose();
    });
  });

  test('position plaintext format round-trips and rejects other payloads', () {
    final plain = WireCodec.encodePositionPlaintext(
        delta: here, batteryPct: 64, needsHelp: true);
    final pos = WireCodec.decodePositionPlaintext(plain)!;
    expect(pos.delta.dx, here.dx);
    expect(pos.delta.dy, here.dy);
    expect(pos.batteryPct, 64);
    expect(pos.needsHelp, isTrue);

    final chat = WireCodec.encodeSquadPlaintext(
        conversationId: 'group:x', subtype: 0, text: 'hi');
    expect(WireCodec.decodePositionPlaintext(chat), isNull);
  });
}
