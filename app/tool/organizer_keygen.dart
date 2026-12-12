// Generates the festival organizer's Ed25519 signing key pair.
//
//   dart run tool/organizer_keygen.dart
//
// Put the PUBLIC key in kOrganizerPublicKeyHex (lib/backend/crypto/mesh_crypto.dart).
// Keep the PRIVATE seed outside git (docs/CONTRACT.md: only the organizer
// holds it). Anyone with the seed can sign "verified" official alerts.
// ignore_for_file: avoid_print
import 'dart:math';

import 'package:cryptography/cryptography.dart';

String hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

Future<void> main() async {
  final rng = Random.secure();
  final seed = List<int>.generate(32, (_) => rng.nextInt(256));
  final kp = await Ed25519().newKeyPairFromSeed(seed);
  final pub = await kp.extractPublicKey();
  print('PRIVATE_SEED_HEX=${hex(seed)}');
  print('PUBLIC_KEY_HEX=${hex(pub.bytes)}');
}
