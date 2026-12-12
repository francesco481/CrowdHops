import 'contact_code.dart';
import 'squad_cipher.dart';

class GroupInvite {
  final String name;
  final SquadKey squad;

  const GroupInvite({required this.name, required this.squad});
}

/// The group join QR code from docs/CONTRACT.md:
/// `crowdhops://join?v=1&name=<group>&k=<root key, base64url, no padding>`.
///
/// Unlike the friend code, this one CONTAINS THE GROUP SECRET: whoever scans
/// or photographs it can read every message of the group. Show it only to
/// the people joining, face to face.
class GroupInviteCode {
  static const int version = 1;

  static String encode({required String name, required SquadKey squad}) {
    return Uri(
      scheme: 'crowdhops',
      host: 'join',
      queryParameters: {
        'v': '$version',
        'name': cleanDisplayName(name, fallback: 'Grup'),
        'k': encodeKey32(squad.rootKey),
      },
    ).toString();
  }

  /// Throws [FormatException] for anything that is not a valid v1 invite.
  static Future<GroupInvite> parse(String raw) async {
    final Uri uri;
    try {
      uri = Uri.parse(raw.trim());
    } on FormatException {
      throw const FormatException('Not a CrowdHops group code');
    }
    if (uri.scheme != 'crowdhops' || uri.host != 'join') {
      throw const FormatException('Not a CrowdHops group code');
    }
    final q = uri.queryParameters;
    if (q['v'] != '$version') {
      throw FormatException('Unsupported code version ${q['v']}');
    }
    final squad = await SquadKey.fromRootKey(decodeKey32(q['k'], 'k'));
    return GroupInvite(
      name: cleanDisplayName(q['name'] ?? '', fallback: 'Grup'),
      squad: squad,
    );
  }
}
