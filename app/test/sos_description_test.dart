import 'dart:convert';
import 'dart:typed_data';

import 'package:crowdhops/backend/protocol/wire_codec.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:crowdhops/services/mock_mesh_service.dart';
import 'package:crowdhops/ui/screens/sos_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final key = Uint8List.fromList(List<int>.generate(32, (i) => i));

  test('an SOS without a description is the payload it always was', () {
    final payload = WireCodec.encodeSosPayload(
      senderPublicKey: key,
      senderName: 'Ana Pop',
      bloodType: 'A+',
      allergies: 'penicilină',
      emergencyNote: 'astm',
    );
    expect(utf8.decode(payload.sublist(32)), 'Ana Pop|A+|penicilină|astm');
    expect(payload.length, lessThanOrEqualTo(91));
    final back = WireCodec.decodeSosPayload(payload);
    expect(back.emergencyNote, 'astm');
    expect(back.description, '');
  });

  test('the description survives even when every other field is long', () {
    final description = 'ă' * WireCodec.kSosDescriptionChars; // 2 bytes each
    final payload = WireCodec.encodeSosPayload(
      senderPublicKey: key,
      senderName: 'Maria-Alexandra Constantinescu-Popovici',
      bloodType: 'AB+ Rh',
      allergies: 'penicilină, arahide, polen, latex, lactoză',
      emergencyNote: 'astm, diabet de tip 1, hipertensiune arterială',
      description: 'am căzut lângă intrare, nu pot merge | sunt singură',
    );
    expect(payload.length, lessThanOrEqualTo(kMaxSignedPayloadBytes));
    final back = WireCodec.decodeSosPayload(payload);
    expect(back.description, 'am căzut lângă intrare, nu pot merge / sunt singură');
    expect(back.senderName, startsWith('Maria-Alexandra'));
    expect(back.bloodType, 'AB+');

    // The longest description the screen accepts, in two-byte letters, is
    // cut at a character boundary and still fits a signed packet.
    final longest = WireCodec.encodeSosPayload(
      senderPublicKey: key,
      senderName: 'Ana Pop',
      bloodType: 'A+',
      allergies: '',
      emergencyNote: '',
      description: description,
    );
    expect(longest.length, lessThanOrEqualTo(kMaxSignedPayloadBytes));
    expect(WireCodec.decodeSosPayload(longest).description, startsWith('ăăăăăăăăăă'));
    final signed = WireMeshPacket(
      type: PacketType.sos,
      priority: QoSPriority.criticalP0,
      ttl: 12,
      hopCount: 0,
      msgIdBytes: Uint8List(8),
      senderKeyId: Uint8List(4),
      timestampSec: 1000,
      geoHint: const GeoDelta4(dx: 10, dy: 20),
      payload: longest,
      signature: Uint8List(kEd25519SignatureBytes),
    ).encode();
    expect(signed.length, lessThanOrEqualTo(kMaxMeshPacketBytes));
    expect(WireMeshPacket.decode(signed).payload, longest);
  });

  testWidgets('the SOS screen has a description field of limited length', (tester) async {
    final service = MockMeshService(autoTick: false);
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SosScreen(snapshot: service.snapshot, service: service),
      ),
    ));

    final field = find.widgetWithText(TextField, 'Ce s-a întâmplat? (opțional)');
    expect(field, findsOneWidget);
    expect(tester.widget<TextField>(field).maxLength, WireCodec.kSosDescriptionChars);
    await tester.enterText(field, 'am căzut, nu pot merge');
    expect(find.text('am căzut, nu pot merge'), findsOneWidget);
  });
}
