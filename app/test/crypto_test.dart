import 'dart:convert';
import 'dart:typed_data';

import 'package:crowdhops/crypto/bytes.dart';
import 'package:crowdhops/crypto/dm_cipher.dart';
import 'package:crowdhops/crypto/identity.dart';
import 'package:crowdhops/crypto/mesh_packet.dart';
import 'package:crowdhops/crypto/squad_cipher.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// One hop over the air: the relay re-encodes the bytes with ttl-1, hop+1.
MeshPacket relayHop(MeshPacket p) => MeshPacket.decode(p.forwarded().encode());

/// Flips one bit of the encoded packet at [offset] and decodes it again.
MeshPacket flipBit(MeshPacket p, int offset) {
  final bytes = p.encode();
  bytes[offset] ^= 0x01;
  return MeshPacket.decode(bytes);
}

bool containsSubsequence(List<int> haystack, List<int> needle) {
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    var match = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        match = false;
        break;
      }
    }
    if (match) return true;
  }
  return false;
}

void main() {
  late Identity alice, bob, carol, mallory;

  setUpAll(() async {
    alice = await Identity.generate();
    bob = await Identity.generate();
    carol = await Identity.generate();
    mallory = await Identity.generate();
  });

  group('MeshPacket', () {
    MeshPacket sample({Uint8List? signature, int payloadLen = 10}) =>
        MeshPacket(
          type: PacketType.squadChat,
          priority: QoSPriority.normalP2,
          ttl: 7,
          hopCount: 2,
          msgId: Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
          senderKeyId: Uint8List.fromList([9, 10, 11, 12]),
          timestampSec: 1797066000,
          geoHint: const GeoDelta4(dx: -120, dy: 3400),
          payload: Uint8List.fromList(List.generate(payloadLen, (i) => i)),
          signature: signature,
        );

    test('round-trips every field', () {
      final p = sample();
      final bytes = p.encode();
      expect(bytes.length, MeshPacket.headerLength + 10);
      expect(bytes[1], (2 << 4) | 2);
      final d = MeshPacket.decode(bytes);
      expect(d.type, PacketType.squadChat);
      expect(d.priority, QoSPriority.normalP2);
      expect(d.ttl, 7);
      expect(d.hopCount, 2);
      expect(d.msgId, p.msgId);
      expect(d.senderKeyId, p.senderKeyId);
      expect(d.timestampSec, 1797066000);
      expect(d.geoHint.dx, -120);
      expect(d.geoHint.dy, 3400);
      expect(d.payload, p.payload);
      expect(d.signature, isNull);
    });

    test('round-trips a signature', () {
      final sig = Uint8List.fromList(List.filled(64, 0xAB));
      final d = MeshPacket.decode(sample(signature: sig).encode());
      expect(d.signature, sig);
    });

    test('enforces the 155 / 91 byte payload limits', () {
      expect(sample(payloadLen: 155).encode().length, MeshPacket.maxLength);
      expect(() => sample(payloadLen: 156), throwsArgumentError);
      expect(() => sample(payloadLen: 92, signature: Uint8List(64)),
          throwsArgumentError);
    });

    test('rejects malformed bytes', () {
      final bytes = sample().encode();
      expect(() => MeshPacket.decode(bytes.sublist(0, 20)),
          throwsFormatException);
      expect(() => MeshPacket.decode(Uint8List.fromList([...bytes, 0])),
          throwsFormatException);
      final badType = Uint8List.fromList(bytes)..[1] = 0xF2;
      expect(() => MeshPacket.decode(badType), throwsFormatException);
    });

    test('forwarded() changes only ttl and hopCount', () {
      final p = sample();
      final f = p.forwarded();
      expect(f.ttl, 6);
      expect(f.hopCount, 3);
      expect(f.immutableHeader(), p.immutableHeader());
      expect(f.signingPreimage(), p.signingPreimage());
      expect(() => sample().copyWith(ttl: 0).forwarded(), throwsStateError);
    });
  });

  group('Identity', () {
    test('seeds restore the same keys', () async {
      final restored = await Identity.importSeeds(alice.exportSeeds());
      expect(restored.publicIdentity.dhPublicKey,
          alice.publicIdentity.dhPublicKey);
      expect(restored.publicIdentity.signPublicKey,
          alice.publicIdentity.signPublicKey);
      expect(restored.publicIdentity.keyId, alice.publicIdentity.keyId);
    });

    test('different users get different keys', () {
      expect(alice.publicIdentity.dhPublicKey,
          isNot(bob.publicIdentity.dhPublicKey));
    });
  });

  group('DmCipher', () {
    final text = 'Ne vedem la Main Stage, stanga';

    Future<MeshPacket> aliceToBob([String msg = '']) =>
        DmCipher(alice).seal(
          recipient: bob.publicIdentity,
          plaintext: utf8.encode(msg.isEmpty ? text : msg),
        );

    test('only the recipient decrypts after 3 relay hops', () async {
      var p = await aliceToBob();
      for (var i = 0; i < 3; i++) {
        // Carol relays. She knows both Alice and Bob, and still can't read it.
        expect(
          await DmCipher(carol)
              .open(p, [alice.publicIdentity, bob.publicIdentity]),
          isNull,
        );
        p = relayHop(p);
      }
      expect(p.hopCount, 3);
      expect(p.ttl, 5);

      final opened = await DmCipher(bob)
          .open(p, [carol.publicIdentity, alice.publicIdentity]);
      expect(opened, isNotNull);
      expect(opened!.text, text);
      expect(opened.sender.keyId, alice.publicIdentity.keyId);
    });

    test('bytes on air contain no plaintext and no sender id', () async {
      final p = await aliceToBob();
      final onAir = p.encode();
      expect(containsSubsequence(onAir, utf8.encode('Main Stage')), isFalse);
      expect(containsSubsequence(onAir, alice.publicIdentity.keyId), isFalse);
      expect(
          containsSubsequence(onAir, alice.publicIdentity.dhPublicKey), isFalse);
      expect(containsSubsequence(onAir, bob.publicIdentity.dhPublicKey), isFalse);
    });

    test('the sender cannot read its own packet back', () async {
      final p = await aliceToBob();
      expect(await DmCipher(alice).open(p, [bob.publicIdentity]), isNull);
    });

    test('recipient needs the sender in contacts', () async {
      final p = await aliceToBob();
      expect(await DmCipher(bob).open(p, [carol.publicIdentity]), isNull);
    });

    test('a stranger cannot pose as a friend', () async {
      final forged = await DmCipher(mallory).seal(
        recipient: bob.publicIdentity,
        plaintext: utf8.encode('Sunt Alice, vino la iesirea 3'),
      );
      expect(await DmCipher(bob).open(forged, [alice.publicIdentity]), isNull);
    });

    test('changing any ciphertext, tag or header byte breaks it', () async {
      final p = await aliceToBob();
      final last = p.encode().length - 1;
      final offsets = <int>[
        1, // type/priority
        5, // msgId
        13, // senderKeyId
        17, // timestamp
        21, // geoHint
        MeshPacket.headerLength, // recipient tag
        MeshPacket.headerLength + 10, // ephemeral key
        MeshPacket.headerLength + DmCipher.overhead, // ciphertext
        last, // GCM tag
      ];
      for (final offset in offsets) {
        final MeshPacket tampered;
        try {
          tampered = flipBit(p, offset);
        } on FormatException {
          continue; // the codec already refused it
        }
        expect(await DmCipher(bob).open(tampered, [alice.publicIdentity]),
            isNull,
            reason: 'flip at byte $offset');
      }
    });

    test('same text twice gives different bytes', () async {
      final a = await aliceToBob();
      final b = await aliceToBob();
      expect(a.payload, isNot(b.payload));
      expect(a.senderKeyId, isNot(b.senderKeyId));
    });

    test('103-byte maximum fills exactly one 180-byte packet', () async {
      final max = await DmCipher(alice).seal(
        recipient: bob.publicIdentity,
        plaintext: Uint8List(DmCipher.maxPlaintext),
      );
      expect(max.encode().length, MeshPacket.maxLength);
      await expectLater(
        DmCipher(alice).seal(
          recipient: bob.publicIdentity,
          plaintext: Uint8List(DmCipher.maxPlaintext + 1),
        ),
        throwsArgumentError,
      );
    });

    test('ignores packets that are not direct messages', () async {
      final squad = await SquadKey.generate();
      final p = await SquadCipher.seal(
          squad: squad, sender: alice, plaintext: utf8.encode('hi'));
      expect(await DmCipher(bob).open(p, [alice.publicIdentity]), isNull);
    });
  });

  group('SquadCipher', () {
    test('members decrypt after relaying; outsiders cannot', () async {
      final squad = await SquadKey.generate();
      final other = await SquadKey.generate();
      var p = await SquadCipher.seal(
        squad: squad,
        sender: alice,
        plaintext: utf8.encode('A inceput setul'),
      );
      p = relayHop(relayHop(p));

      final opened = await SquadCipher.open(p, [other, squad]);
      expect(opened, isNotNull);
      expect(opened!.text, 'A inceput setul');
      expect(opened.squad.groupTag, squad.groupTag);
      expect(opened.senderKeyId, alice.publicIdentity.keyId);

      expect(await SquadCipher.open(p, [other]), isNull);
    });

    test('same root key gives the same squad key', () async {
      final root = randomBytes(32);
      final a = await SquadKey.fromRootKey(root);
      final b = await SquadKey.fromRootKey(root);
      expect(a.groupTag, b.groupTag);
      expect(await a.encKey.extractBytes(), await b.encKey.extractBytes());
    });

    test('header tampering is detected', () async {
      final squad = await SquadKey.generate();
      final p = await SquadCipher.seal(
          squad: squad, sender: alice, plaintext: utf8.encode('x'));
      expect(await SquadCipher.open(flipBit(p, 17), [squad]), isNull);
      expect(await SquadCipher.open(flipBit(p, p.encode().length - 1), [squad]),
          isNull);
    });
  });
}
