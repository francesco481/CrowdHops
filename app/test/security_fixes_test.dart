import 'dart:io';
import 'dart:typed_data';

import 'package:crowdhops/backend/crypto/mesh_crypto.dart';
import 'package:crowdhops/backend/local_mesh_service.dart';
import 'package:crowdhops/backend/protocol/wire_codec.dart';
import 'package:crowdhops/crypto/bytes.dart';
import 'package:crowdhops/crypto/group_invite.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_mesh.dart';

Future<Uint8List> squadKeyOf(Phone p) async => (await GroupInviteCode.parse(
        await p.service.groupInviteCode('group:squad-bp42')))
    .squad
    .rootKey;

WireMeshPacket lastOfType(Phone p, PacketType type) =>
    p.transport.sentPackets.lastWhere((x) => x.type == type);

/// Same packet with one payload byte flipped (signature unchanged).
WireMeshPacket tamperPayload(WireMeshPacket p, int index) {
  final payload = Uint8List.fromList(p.payload)..[index] ^= 0x01;
  return WireMeshPacket(
    type: p.type,
    priority: p.priority,
    ttl: p.ttl,
    hopCount: p.hopCount,
    msgIdBytes: p.msgIdBytes,
    senderKeyId: p.senderKeyId,
    timestampSec: p.timestampSec,
    geoHint: p.geoHint,
    payload: payload,
    signature: p.signature,
  );
}

void main() {
  sqfliteFfiInit();
  late Directory dir;
  final crypto = MeshCrypto();

  setUp(() => dir = Directory.systemTemp.createTempSync('crowdhops_sec_'));
  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // SQLite may still hold the file on Windows.
    }
  });

  group('1. no shared default group key', () {
    test('each install gets its own random group key', () async {
      final ana = await phone(dir, 'ana', sharedGroup: false);
      final bob = await phone(dir, 'bob', sharedGroup: false);
      final a = await squadKeyOf(ana);
      final b = await squadKeyOf(bob);
      expect(constantTimeEquals(a, kDefaultSquadRootKey), isFalse);
      expect(constantTimeEquals(b, kDefaultSquadRootKey), isFalse);
      expect(constantTimeEquals(a, b), isFalse);
      ana.service.dispose();
      bob.service.dispose();
    });

    test('another app user cannot read your location until invited', () async {
      final ana = await phone(dir, 'ana', sharedGroup: false);
      final bob = await phone(dir, 'bob', sharedGroup: false);
      final r = await bob.service.addFriendFromCode(await ana.service.myContactCode());
      const here = GeoDelta4(dx: 77, dy: 33);
      ana.service.setMyDelta(here);

      await ana.service.publishEncryptedPosition();
      bob.transport.deliver('n', lastOfType(ana, PacketType.squadLocation).encode());
      await settle();
      GeoDelta4 anaOnBob() =>
          bob.service.snapshot.friends.firstWhere((f) => f.id == r.friendId).delta;
      expect(anaOnBob().dx, isNot(here.dx), reason: 'not in Ana\'s group yet');

      await bob.service
          .joinGroupFromCode(await ana.service.groupInviteCode('group:squad-bp42'));
      await ana.service.publishEncryptedPosition();
      bob.transport.deliver('n', lastOfType(ana, PacketType.squadLocation).encode());
      await settle();
      expect(anaOnBob().dx, here.dx);
      ana.service.dispose();
      bob.service.dispose();
    });

    test('an install still on the old demo key is moved to a random key',
        () async {
      final old = await phone(dir, 'legacy'); // starts with the demo key
      expect(constantTimeEquals(await squadKeyOf(old), kDefaultSquadRootKey),
          isTrue);
      old.service.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final upgraded = await phone(dir, 'legacy', sharedGroup: false);
      expect(constantTimeEquals(await squadKeyOf(upgraded), kDefaultSquadRootKey),
          isFalse);
      upgraded.service.dispose();
    });
  });

  group('2. organizer private key not in the app', () {
    test('only the public key is pinned', () {
      expect(kOrganizerPublicKeyHex, matches(RegExp(r'^[0-9a-f]{64}$')));
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
        expect(f.readAsStringSync().contains('PrivateSeed'), isFalse,
            reason: f.path);
      }
    });

    test('a real phone rejects an alert signed by any other key', () async {
      final ana = await phone(dir, 'ana');
      final forger = await crypto.keyPairFromSeed(crypto.randomBytes(32));
      final forgerPub = await crypto.publicKeyBytes(forger);
      final unsigned = WireMeshPacket(
        type: PacketType.officialAlert,
        priority: QoSPriority.highP1,
        ttl: 10,
        hopCount: 0,
        msgIdBytes: crypto.randomBytes(8),
        senderKeyId: await crypto.computeSenderKeyId(forgerPub),
        timestampSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        geoHint: const GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel),
        payload: WireCodec.encodeOfficialPayload(subtype: 0, text: 'Evacuare falsă'),
        signature: Uint8List(kEd25519SignatureBytes),
      );
      final before = ana.service.router.packetsInvalidSignature;
      ana.transport.deliver('n', (await crypto.signPacket(unsigned, forger)).encode());
      await settle();
      expect(ana.service.router.packetsInvalidSignature, before + 1);
      expect(ana.service.snapshot.messages.any((m) => m.text == 'Evacuare falsă'),
          isFalse);
      ana.service.dispose();
    });
  });

  group('3. SOS reaches strangers', () {
    test('a stranger verifies, shows and relays your SOS', () async {
      final ana = await phone(dir, 'ana', sharedGroup: false);
      final stranger = await phone(dir, 'stranger', sharedGroup: false);
      ana.service.triggerSos();
      await settle();
      final sos = lastOfType(ana, PacketType.sos);
      expect(sos.encode().length, lessThanOrEqualTo(kMaxMeshPacketBytes));

      final before = stranger.service.router.packetsInvalidSignature;
      stranger.transport.deliver('ana-phone', sos.encode());
      await settle();
      expect(stranger.service.router.packetsInvalidSignature, before);
      expect(
        stranger.service.snapshot.messages
            .any((m) => m.type == PacketType.sos && m.msgId == sos.msgIdHex),
        isTrue,
      );
      expect(
        stranger.transport.sentPackets
            .any((p) => p.type == PacketType.sos && p.msgIdHex == sos.msgIdHex),
        isTrue,
        reason: 'the stranger must pass it on',
      );
      ana.service.dispose();
      stranger.service.dispose();
    });

    test('a modified SOS is dropped', () async {
      final ana = await phone(dir, 'ana', sharedGroup: false);
      final stranger = await phone(dir, 'stranger', sharedGroup: false);
      ana.service.triggerSos();
      await settle();
      final sos = lastOfType(ana, PacketType.sos);
      final tampered = tamperPayload(sos, sos.payload.length - 1);

      stranger.transport.deliver('x', tampered.encode());
      await settle();
      expect(
        stranger.service.snapshot.messages.any((m) => m.msgId == sos.msgIdHex),
        isFalse,
      );
      ana.service.dispose();
      stranger.service.dispose();
    });

    test('a forger cannot sign an SOS under someone else\'s id', () async {
      final ana = await phone(dir, 'ana', sharedGroup: false);
      final stranger = await phone(dir, 'stranger', sharedGroup: false);
      ana.service.triggerSos();
      await settle();
      final real = lastOfType(ana, PacketType.sos);

      // Mallory signs with her own key (embedded) but keeps Ana's id.
      final mallory = await crypto.keyPairFromSeed(crypto.randomBytes(32));
      final malloryPub = await crypto.publicKeyBytes(mallory);
      final forged = await crypto.signPacket(
        WireMeshPacket(
          type: PacketType.sos,
          priority: QoSPriority.criticalP0,
          ttl: 12,
          hopCount: 0,
          msgIdBytes: crypto.randomBytes(8),
          senderKeyId: real.senderKeyId,
          timestampSec: real.timestampSec,
          geoHint: real.geoHint,
          payload: WireCodec.encodeSosPayload(
            senderPublicKey: malloryPub,
            senderName: 'Ana',
            bloodType: '0',
            allergies: '',
            emergencyNote: 'fals',
          ),
          signature: Uint8List(kEd25519SignatureBytes),
        ),
        mallory,
      );
      final before = stranger.service.router.packetsInvalidSignature;
      stranger.transport.deliver('x', forged.encode());
      await settle();
      expect(stranger.service.router.packetsInvalidSignature, before + 1);
      ana.service.dispose();
      stranger.service.dispose();
    });

    test('SOS payload: key first, medical card after, decodes back', () {
      final pub = Uint8List.fromList(List.generate(32, (i) => i));
      final payload = WireCodec.encodeSosPayload(
        senderPublicKey: pub,
        senderName: 'Ana Pop',
        bloodType: 'A+',
        allergies: 'Penicilină',
        emergencyNote: 'Astm',
      );
      expect(payload.length, lessThanOrEqualTo(kMaxSignedPayloadBytes));
      expect(WireCodec.sosSenderPublicKey(payload), pub);
      final d = WireCodec.decodeSosPayload(payload);
      expect(d.senderName, 'Ana Pop');
      expect(d.bloodType, 'A+');
      expect(d.allergies, 'Penicilină');
      expect(d.emergencyNote, 'Astm');
    });
  });
}
