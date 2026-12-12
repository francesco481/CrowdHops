// Shared cryptographic test vectors (docs/CONTRACT.md: "Exemple comune de
// test"). Every CrowdHops implementation (this app, the Node simulation in
// sim/, a future native client) must reproduce docs/vectors/crypto.json
// byte for byte.
//
// Regenerate after an intentional format change:
//   CROWDHOPS_WRITE_VECTORS=1 flutter test test/crypto_vectors_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crowdhops/backend/crypto/mesh_crypto.dart';
import 'package:crowdhops/backend/protocol/wire_codec.dart';
import 'package:crowdhops/crypto/bytes.dart';
import 'package:crowdhops/crypto/contact_code.dart';
import 'package:crowdhops/crypto/dm_cipher.dart';
import 'package:crowdhops/crypto/group_invite.dart';
import 'package:crowdhops/crypto/identity.dart';
import 'package:crowdhops/crypto/mesh_packet.dart';
import 'package:crowdhops/crypto/squad_cipher.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

const vectorsPath = '../docs/vectors/crypto.json';

/// `count` bytes start, start+1, ... (mod 256): fixed, readable inputs.
Uint8List seq(int start, [int count = 32]) =>
    Uint8List.fromList(List.generate(count, (i) => (start + i) & 0xFF));

Uint8List unhex(String hex) => Uint8List.fromList([
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ]);

const hidden = GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel);
const timestampSec = 1797066000;

Future<Map<String, dynamic>> identityVector(Uint8List dh, Uint8List sign) async {
  final id = await Identity.fromSeeds(dhSeed: dh, signSeed: sign);
  return {
    'dhSeed': toHex(dh),
    'signSeed': toHex(sign),
    'x25519PublicKey': toHex(id.publicIdentity.dhPublicKey),
    'ed25519PublicKey': toHex(id.publicIdentity.signPublicKey),
    'keyId': id.publicIdentity.keyIdHex,
  };
}

/// A squad-encrypted packet exactly as LocalMeshService puts it on air.
Future<WireMeshPacket> squadWirePacket({
  required PacketType type,
  required Uint8List rootKey,
  required Uint8List nonce,
  required Uint8List senderKeyId,
  required Uint8List msgId,
  required Uint8List plaintext,
}) async {
  final stub = WireMeshPacket(
    type: type,
    priority: QoSPriority.normalP2,
    ttl: 6,
    hopCount: 0,
    msgIdBytes: msgId,
    senderKeyId: senderKeyId,
    timestampSec: timestampSec,
    geoHint: hidden,
    payload: Uint8List(0),
  );
  final enc = await MeshCrypto().encryptSquadPayload(
    squadRootKey: rootKey,
    plaintext: plaintext,
    aad: stub.aeadAad(),
    nonce: nonce,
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

Future<Map<String, dynamic>> computeVectors() async {
  final aliceDh = seq(0x01), aliceSign = seq(0x21);
  final bobDh = seq(0x41), bobSign = seq(0x61);
  final alice = await Identity.fromSeeds(dhSeed: aliceDh, signSeed: aliceSign);
  final bob = await Identity.fromSeeds(dhSeed: bobDh, signSeed: bobSign);
  final squadRoot = seq(0xC0);
  final squad = await SquadKey.fromRootKey(squadRoot);

  // Direct message Alice -> Bob (crypto/dm_cipher.dart).
  const dmText = 'Ne vedem la Main Stage';
  final dmMsgId = seq(0xA0, 8);
  final dmEph = seq(0x81);
  final dm = await DmCipher(alice).seal(
    recipient: bob.publicIdentity,
    plaintext: utf8.encode(dmText),
    now: DateTime.fromMillisecondsSinceEpoch(timestampSec * 1000, isUtc: true),
    msgId: dmMsgId,
    ephemeralSeed: dmEph,
  );

  // Squad chat and position, as sent over the real network.
  const conv = 'group:a1b2c3';
  const chatText = 'Am ajuns la poarta B';
  final chatPlain =
      WireCodec.encodeSquadPlaintext(conversationId: conv, subtype: 0, text: chatText);
  final chatNonce = seq(0xE0, 12);
  final chatMsgId = seq(0xB0, 8);
  final chat = await squadWirePacket(
    type: PacketType.squadChat,
    rootKey: squadRoot,
    nonce: chatNonce,
    senderKeyId: alice.publicIdentity.keyId,
    msgId: chatMsgId,
    plaintext: chatPlain,
  );

  const pos = GeoDelta4(dx: 120, dy: -45);
  final posPlain = WireCodec.encodePositionPlaintext(
      delta: pos, batteryPct: 64, needsHelp: false);
  final posNonce = seq(0xF0, 12);
  final posMsgId = seq(0xB8, 8);
  final position = await squadWirePacket(
    type: PacketType.squadLocation,
    rootKey: squadRoot,
    nonce: posNonce,
    senderKeyId: alice.publicIdentity.keyId,
    msgId: posMsgId,
    plaintext: posPlain,
  );

  // Signed SOS carrying the signer's public key.
  final crypto = MeshCrypto();
  final sosKp = await crypto.keyPairFromSeed(aliceSign);
  final sosPub = await crypto.publicKeyBytes(sosKp);
  final sosMsgId = seq(0xD0, 8);
  const sosGeo = GeoDelta4(dx: -175, dy: 55);
  final sos = await crypto.signPacket(
    WireMeshPacket(
      type: PacketType.sos,
      priority: QoSPriority.criticalP0,
      ttl: 12,
      hopCount: 0,
      msgIdBytes: sosMsgId,
      senderKeyId: await crypto.computeSenderKeyId(sosPub),
      timestampSec: timestampSec,
      geoHint: sosGeo,
      payload: WireCodec.encodeSosPayload(
        senderPublicKey: sosPub,
        senderName: 'Ana Pop',
        bloodType: 'A+',
        allergies: 'Penicilina',
        emergencyNote: 'Astm',
      ),
      signature: Uint8List(kEd25519SignatureBytes),
    ),
    sosKp,
  );

  return {
    'description': 'CrowdHops shared crypto test vectors. Byte strings are '
        'lowercase hex. Formats: spec/PROTOCOL.md. Regenerate: '
        'CROWDHOPS_WRITE_VECTORS=1 flutter test test/crypto_vectors_test.dart',
    'version': 1,
    'identities': {
      'alice': await identityVector(aliceDh, aliceSign),
      'bob': await identityVector(bobDh, bobSign),
    },
    'friendQrCode': {
      'identity': 'alice',
      'name': 'Ana Pop',
      'code': ContactCode.encode(name: 'Ana Pop', identity: alice.publicIdentity),
    },
    'safetyCode': {
      'a': 'alice',
      'b': 'bob',
      'code': await safetyCode(alice.publicIdentity, bob.publicIdentity),
    },
    'groupInvite': {
      'name': 'Plaja',
      'conversationId': conv,
      'rootKey': toHex(squadRoot),
      'groupTag': squad.groupTag,
      'squadEncKey': toHex(await squad.encKey.extractBytes()),
      'code': GroupInviteCode.encode(
          name: 'Plaja', squad: squad, conversationId: conv),
    },
    'directMessage': {
      'from': 'alice',
      'to': 'bob',
      'ephemeralSeed': toHex(dmEph),
      'msgId': toHex(dmMsgId),
      'timestampSec': timestampSec,
      'ttl': 8,
      'text': dmText,
      'recipientTag': toHex(dm.payload.sublist(0, DmCipher.tagLength)),
      'packet': toHex(dm.encode()),
    },
    'squadChat': {
      'rootKey': toHex(squadRoot),
      'nonce': toHex(chatNonce),
      'senderKeyId': alice.publicIdentity.keyIdHex,
      'msgId': toHex(chatMsgId),
      'timestampSec': timestampSec,
      'conversationId': conv,
      'text': chatText,
      'plaintext': toHex(chatPlain),
      'aad': toHex(chat.aeadAad()),
      'packet': toHex(chat.encode()),
    },
    'position': {
      'rootKey': toHex(squadRoot),
      'nonce': toHex(posNonce),
      'senderKeyId': alice.publicIdentity.keyIdHex,
      'msgId': toHex(posMsgId),
      'timestampSec': timestampSec,
      'dx': pos.dx,
      'dy': pos.dy,
      'batteryPct': 64,
      'needsHelp': false,
      'plaintext': toHex(posPlain),
      'packet': toHex(position.encode()),
    },
    'sos': {
      'signer': 'alice (Ed25519 seed = signSeed)',
      'msgId': toHex(sosMsgId),
      'timestampSec': timestampSec,
      'geoHint': {'dx': sosGeo.dx, 'dy': sosGeo.dy},
      'medicalCard': 'Ana Pop|A+|Penicilina|Astm',
      'payload': toHex(sos.payload),
      'packet': toHex(sos.encode()),
    },
  };
}

void main() {
  test('the app reproduces docs/vectors/crypto.json byte for byte', () async {
    final computed = await computeVectors();
    final file = File(vectorsPath);

    if (Platform.environment['CROWDHOPS_WRITE_VECTORS'] == '1') {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(
          '${const JsonEncoder.withIndent('  ').convert(computed)}\n');
    }
    expect(file.existsSync(), isTrue,
        reason: 'run with CROWDHOPS_WRITE_VECTORS=1 to create it');
    final stored = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    expect(computed, equals(stored));
  });

  test('the stored vectors decrypt and verify (receiving direction)', () async {
    final v = jsonDecode(File(vectorsPath).readAsStringSync())
        as Map<String, dynamic>;
    final ids = v['identities'] as Map<String, dynamic>;
    Future<Identity> load(String who) {
      final i = ids[who] as Map<String, dynamic>;
      return Identity.fromSeeds(
          dhSeed: unhex(i['dhSeed'] as String),
          signSeed: unhex(i['signSeed'] as String));
    }

    final alice = await load('alice');
    final bob = await load('bob');

    // Bob opens the DM; Alice's friend QR code gives him her keys.
    final dm = v['directMessage'] as Map<String, dynamic>;
    final aliceFromQr = await ContactCode.parse(
        (v['friendQrCode'] as Map<String, dynamic>)['code'] as String);
    final opened = await DmCipher(bob).open(
        MeshPacket.decode(unhex(dm['packet'] as String)),
        [aliceFromQr.identity]);
    expect(opened?.text, dm['text']);
    expect(opened!.sender.keyId, alice.publicIdentity.keyId);

    // A group member (key from the invite) reads chat and position.
    final invite = await GroupInviteCode.parse(
        (v['groupInvite'] as Map<String, dynamic>)['code'] as String);
    for (final name in ['squadChat', 'position']) {
      final s = v[name] as Map<String, dynamic>;
      final p = WireMeshPacket.decode(unhex(s['packet'] as String));
      final plain = await MeshCrypto().decryptSquadPayload(
          squadRootKey: invite.squad.rootKey, payload: p.payload, aad: p.aeadAad());
      expect(toHex(plain!), s['plaintext'], reason: name);
    }

    // Anyone verifies the SOS with the key it carries.
    final sos = WireMeshPacket.decode(
        unhex((v['sos'] as Map<String, dynamic>)['packet'] as String));
    final pub = WireCodec.sosSenderPublicKey(sos.payload)!;
    expect(await MeshCrypto().verifyPacketSignature(sos, pub), isTrue);
    expect(toHex(pub), (ids['alice'] as Map<String, dynamic>)['ed25519PublicKey']);
  });
}
