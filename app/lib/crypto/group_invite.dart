import 'contact_code.dart';
import 'squad_cipher.dart';

class GroupInvite {
  final String name;
  final SquadKey squad;

  /// The inviter's conversation id (`group:...`), so both phones file the
  /// group's messages under the same conversation. Null in codes without it.
  final String? conversationId;

  const GroupInvite({
    required this.name,
    required this.squad,
    this.conversationId,
  });
}

/// The group join QR code from docs/CONTRACT.md:
/// `crowdhops://join?v=1&name=<group>&k=<root key, base64url, no padding>`,
/// plus an optional `&id=<conversation id>` (codes without it still parse).
///
/// Unlike the friend code, this one CONTAINS THE GROUP SECRET: whoever scans
/// or photographs it can read every message of the group. Show it only to
/// the people joining, face to face.
class GroupInviteCode {
  static const int version = 1;

  static String encode({
    required String name,
    required SquadKey squad,
    String? conversationId,
  }) {
    final id = conversationId != null && isValidConversationId(conversationId)
        ? conversationId
        : null;
    return Uri(
      scheme: 'crowdhops',
      host: 'join',
      queryParameters: {
        'v': '$version',
        'name': cleanDisplayName(name, fallback: 'Grup'),
        'k': encodeKey32(squad.rootKey),
        if (id != null) 'id': id,
      },
    ).toString();
  }

  /// `group:` followed by 1..26 characters of `[A-Za-z0-9_-]` (fits the
  /// 32-byte conversation id field of the squad plaintext).
  static bool isValidConversationId(String id) =>
      RegExp(r'^group:[A-Za-z0-9_-]{1,26}$').hasMatch(id);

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
    final id = q['id'];
    return GroupInvite(
      name: cleanDisplayName(q['name'] ?? '', fallback: 'Grup'),
      squad: squad,
      // An unusable id is ignored rather than rejecting the whole invite.
      conversationId: id != null && isValidConversationId(id) ? id : null,
    );
  }
}
