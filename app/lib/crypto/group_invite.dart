import 'contact_code.dart';
import 'squad_cipher.dart';

class GroupInvite {
  final String name;
  final SquadKey squad;

  /// The inviter's conversation id (`group:...`), so both phones file the
  /// group's messages under the same conversation. Null in codes without it.
  final String? conversationId;

  /// Optional 8-char hex keyId of the member who generated this invite, so
  /// the joiner immediately knows the inviter is in the group before any chat
  /// message is exchanged.
  final String? inviterKeyIdHex;

  /// Optional 8-char hex keyId of the group's admin (creator). Only this key
  /// is authorized to delete the group for all members offline.
  final String? adminKeyIdHex;

  const GroupInvite({
    required this.name,
    required this.squad,
    this.conversationId,
    this.inviterKeyIdHex,
    this.adminKeyIdHex,
  });
}

/// The group join QR code (docs/protocol/app-packets.md §6.2):
/// `crowdhops://join?v=1&name=<group>&k=<root key, base64url, no padding>`,
/// plus optional `&id=<conversation id>`, `&by=<inviter 8-hex keyId>`, and
/// `&adm=<admin 8-hex keyId>` (codes without them still parse).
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
    String? inviterKeyIdHex,
    String? adminKeyIdHex,
  }) {
    final id = conversationId != null && isValidConversationId(conversationId)
        ? conversationId
        : null;
    final by = inviterKeyIdHex != null && isValidKeyIdHex(inviterKeyIdHex)
        ? inviterKeyIdHex.toLowerCase()
        : null;
    final adm = adminKeyIdHex != null && isValidKeyIdHex(adminKeyIdHex)
        ? adminKeyIdHex.toLowerCase()
        : null;
    return Uri(
      scheme: 'crowdhops',
      host: 'join',
      queryParameters: {
        'v': '$version',
        'name': cleanDisplayName(name, fallback: 'Grup'),
        'k': encodeKey32(squad.rootKey),
        if (id != null) 'id': id,
        if (by != null) 'by': by,
        if (adm != null) 'adm': adm,
      },
    ).toString();
  }

  /// `group:` followed by 1..26 characters of `[A-Za-z0-9_-]` (fits the
  /// 32-byte conversation id field of the squad plaintext).
  static bool isValidConversationId(String id) =>
      RegExp(r'^group:[A-Za-z0-9_-]{1,26}$').hasMatch(id);

  /// 8 lowercase/uppercase hex characters (4-byte senderKeyId).
  static bool isValidKeyIdHex(String hex) =>
      RegExp(r'^[0-9a-fA-F]{8}$').hasMatch(hex);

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
    final by = q['by'];
    final adm = q['adm'];
    final parsedBy = by != null && isValidKeyIdHex(by) ? by.toLowerCase() : null;
    final parsedAdm =
        adm != null && isValidKeyIdHex(adm) ? adm.toLowerCase() : parsedBy;
    return GroupInvite(
      name: cleanDisplayName(q['name'] ?? '', fallback: 'Grup'),
      squad: squad,
      // An unusable id is ignored rather than rejecting the whole invite.
      conversationId: id != null && isValidConversationId(id) ? id : null,
      inviterKeyIdHex: parsedBy,
      adminKeyIdHex: parsedAdm,
    );
  }
}
