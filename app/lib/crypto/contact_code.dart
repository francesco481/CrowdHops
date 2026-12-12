import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'bytes.dart';
import 'identity.dart';

/// A friend's public keys, learned by scanning their QR code face to face.
class Contact {
  final String name;
  final PublicIdentity identity;

  const Contact({required this.name, required this.identity});

  /// Stable local id derived from the signing key.
  String get id => 'c-${identity.keyIdHex}';
}

/// The friend QR code:
/// `crowdhops://friend?v=1&n=<name>&x=<X25519 pub>&s=<Ed25519 pub>`
/// with keys in base64url without padding. Contains no secret: anyone may
/// see it, but only scanning it in person proves whose keys they are.
class ContactCode {
  static const int version = 1;
  static const int maxNameLength = 40;

  static String encode({
    required String name,
    required PublicIdentity identity,
  }) {
    return Uri(
      scheme: 'crowdhops',
      host: 'friend',
      queryParameters: {
        'v': '$version',
        'n': _cleanName(name),
        'x': _b64(identity.dhPublicKey),
        's': _b64(identity.signPublicKey),
      },
    ).toString();
  }

  /// Throws [FormatException] for anything that is not a valid v1 code.
  static Future<Contact> parse(String raw) async {
    final Uri uri;
    try {
      uri = Uri.parse(raw.trim());
    } on FormatException {
      throw const FormatException('Not a CrowdHops friend code');
    }
    if (uri.scheme != 'crowdhops' || uri.host != 'friend') {
      throw const FormatException('Not a CrowdHops friend code');
    }
    final q = uri.queryParameters;
    if (q['v'] != '$version') {
      throw FormatException('Unsupported code version ${q['v']}');
    }
    final dh = _unb64(q['x'], 'x');
    final sign = _unb64(q['s'], 's');
    final identity = await PublicIdentity.fromKeys(
      dhPublicKey: dh,
      signPublicKey: sign,
    );
    return Contact(name: _cleanName(q['n'] ?? ''), identity: identity);
  }

  static String _cleanName(String name) =>
      cleanDisplayName(name, fallback: 'Prieten');

  static String _b64(List<int> bytes) => encodeKey32(bytes);

  static Uint8List _unb64(String? value, String field) =>
      decodeKey32(value, field);
}

/// Collapses whitespace, trims and caps at [maxLength] characters.
String cleanDisplayName(String name,
    {required String fallback, int maxLength = 40}) {
  final trimmed = name.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (trimmed.isEmpty) return fallback;
  final runes = trimmed.runes.toList();
  return runes.length <= maxLength
      ? trimmed
      : String.fromCharCodes(runes.take(maxLength));
}

/// base64url without padding, as used in CrowdHops QR codes.
String encodeKey32(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

/// Decodes a 32-byte base64url key; throws [FormatException] otherwise.
Uint8List decodeKey32(String? value, String field) {
  if (value == null || value.isEmpty) {
    throw FormatException('Missing key "$field"');
  }
  try {
    final bytes = base64Url.decode(base64Url.normalize(value));
    if (bytes.length != 32) throw const FormatException('length');
    return bytes;
  } on FormatException {
    throw FormatException('Invalid key "$field"');
  }
}

/// An 8-digit code both phones show after scanning each other. If the two
/// codes match, nobody swapped a key in between. Symmetric: A+B == B+A.
Future<String> safetyCode(PublicIdentity a, PublicIdentity b) async {
  final aKey = concatBytes([a.dhPublicKey, a.signPublicKey]);
  final bKey = concatBytes([b.dhPublicKey, b.signPublicKey]);
  final ordered = _compare(aKey, bKey) <= 0 ? [aKey, bKey] : [bKey, aKey];
  final hash = await Sha256().hash(concatBytes([
    utf8.encode('crowdhops-safety-v1'),
    ...ordered,
  ]));
  final n = ByteData.sublistView(Uint8List.fromList(hash.bytes))
          .getUint32(0, Endian.big) %
      100000000;
  final digits = n.toString().padLeft(8, '0');
  return '${digits.substring(0, 4)} ${digits.substring(4)}';
}

int _compare(List<int> a, List<int> b) {
  for (var i = 0; i < a.length && i < b.length; i++) {
    if (a[i] != b[i]) return a[i] - b[i];
  }
  return a.length - b.length;
}
