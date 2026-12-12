import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../crypto/bytes.dart';
import '../crypto/dm_cipher.dart';
import '../crypto/identity.dart';
import '../crypto/mesh_packet.dart';
import '../crypto/squad_cipher.dart';
import '../domain/models.dart';

/// One logical message after it crossed the simulated mesh.
class SimDelivery {
  /// What the reader decrypted (all chunks joined).
  final String text;

  /// User id the reader resolved from the cryptography, not from metadata.
  final String senderId;

  /// Sender, each relay, reader. Taken from the first packet.
  final List<HopObservation> trace;

  final int packets;
  final int ttl;
  final int hopCount;

  const SimDelivery({
    required this.text,
    required this.senderId,
    required this.trace,
    required this.packets,
    required this.ttl,
    required this.hopCount,
  });
}

/// Runs real encryption over a simulated path of phones.
///
/// Users (you and your friends) have real identities and know each other's
/// public keys, as if they had scanned each other's QR codes. Relays are
/// strangers that know every public key too (the worst case) but hold no
/// private key and no squad key. Every packet is encoded to bytes and decoded
/// again at each hop, exactly as it would travel over BLE.
class CryptoMeshSim {
  CryptoMeshSim._(
    this._names,
    this._users,
    this._relays,
    this._strangerSquad,
    this._onSquadCreated,
  );

  static const int defaultTtl = 8;

  final Map<String, String> _names;
  final Map<String, Identity> _users;
  final Map<String, Identity> _relays;
  final SquadKey _strangerSquad;
  final Map<String, SquadKey> _squads = {};
  final Map<String, DmCipher> _dmCiphers = {};
  final _rng = math.Random();
  final Future<void> Function(String conversationId, SquadKey key)?
      _onSquadCreated;

  /// [users] maps user id to display name; the first entry is the local user.
  /// [localIdentity] is the device's saved identity (used for the first
  /// user); the simulated friends and relays get fresh keys each run.
  /// [squads] are saved squad keys; [onSquadCreated] persists new ones.
  static Future<CryptoMeshSim> create({
    required Map<String, String> users,
    required List<String> relayNames,
    Identity? localIdentity,
    Map<String, SquadKey> squads = const {},
    Future<void> Function(String conversationId, SquadKey key)? onSquadCreated,
  }) async {
    final identities = <String, Identity>{};
    for (final id in users.keys) {
      identities[id] = identities.isEmpty && localIdentity != null
          ? localIdentity
          : await Identity.generate();
    }
    final relays = <String, Identity>{};
    for (final name in relayNames) {
      relays[name] = await Identity.generate();
    }
    return CryptoMeshSim._(
      Map.of(users),
      identities,
      relays,
      await SquadKey.generate(),
      onSquadCreated,
    ).._squads.addAll(squads);
  }

  /// Real people added by QR scan: only their public keys are known, so the
  /// simulation can encrypt to them but cannot play their phone.
  final Map<String, PublicIdentity> _external = {};

  PublicIdentity publicIdentityOf(String userId) =>
      _users[userId]?.publicIdentity ?? _external[userId]!;

  void addExternalContact(String id, String name, PublicIdentity identity) {
    _external[id] = identity;
    _names[id] = name;
  }

  List<PublicIdentity> get _everyonePublic => [
        for (final u in _users.values) u.publicIdentity,
        ..._external.values,
      ];

  /// Sends a direct message that only [toId] can decrypt.
  ///
  /// For a contact added by QR scan (no private key here) the trace stops at
  /// the last relay: the packet is sealed to their real key and only their
  /// phone could open it.
  Future<SimDelivery> sendDm({
    required String fromId,
    required String toId,
    required String text,
    int relayCount = 2,
  }) async {
    final sender = _user(fromId);
    final simulatedRecipient = _users[toId];
    final recipientPub = simulatedRecipient?.publicIdentity ?? _external[toId];
    if (recipientPub == null) {
      throw ArgumentError.value(toId, 'toId', 'unknown user');
    }
    final everyone = _everyonePublic;

    return _deliver(
      fromId: fromId,
      readerId: toId,
      text: text,
      maxChunk: DmCipher.maxPlaintext,
      relayCount: relayCount,
      seal: (chunk) => _dm(fromId).seal(
        recipient: recipientPub,
        plaintext: chunk,
        ttl: defaultTtl,
      ),
      relayCanRead: (relay, p) async =>
          await _dmFor(relay).open(p, everyone) != null,
      open: simulatedRecipient == null
          ? null
          : (p) async {
              final opened = await _dm(toId).open(p, _contactsOf(toId));
              if (opened == null) return null;
              return (opened.plaintext, _userIdByKeyId(opened.sender.keyId));
            },
      sender: sender,
    );
  }

  /// Registers a group joined by QR under [conversationId].
  void joinSquad(String conversationId, SquadKey squad) {
    _squads[conversationId] = squad;
  }

  /// The local conversation that already holds the key with [groupTag].
  String? conversationForGroupTag(String groupTag) {
    for (final e in _squads.entries) {
      if (e.value.groupTag == groupTag) return e.key;
    }
    return null;
  }

  /// Sends a squad message; [readerId] is the simulated member whose
  /// decryption the trace shows. Pass null when the members are real phones
  /// (a group shared by QR): the trace then stops at the last relay.
  Future<SimDelivery> sendSquad({
    required String conversationId,
    required String fromId,
    required String? readerId,
    required String text,
    PacketType type = PacketType.squadChat,
    int relayCount = 2,
  }) async {
    final sender = _user(fromId);
    if (readerId != null) _user(readerId);
    final squad = await _squadFor(conversationId);

    return _deliver(
      fromId: fromId,
      readerId: readerId ?? fromId,
      text: text,
      maxChunk: SquadCipher.maxPlaintext,
      relayCount: relayCount,
      seal: (chunk) => SquadCipher.seal(
        squad: squad,
        sender: sender,
        plaintext: chunk,
        type: type,
        ttl: defaultTtl,
      ),
      relayCanRead: (relay, p) async =>
          await SquadCipher.open(p, [_strangerSquad]) != null,
      open: readerId == null
          ? null
          : (p) async {
              final opened = await SquadCipher.open(p, [squad]);
              if (opened == null) return null;
              return (opened.plaintext, _userIdByKeyId(opened.senderKeyId));
            },
      sender: sender,
    );
  }

  Future<SimDelivery> _deliver({
    required String fromId,
    required String readerId,
    required String text,
    required int maxChunk,
    required int relayCount,
    required Future<MeshPacket> Function(Uint8List chunk) seal,
    required Future<bool> Function(String relay, MeshPacket p) relayCanRead,
    required Future<(Uint8List, String?)?> Function(MeshPacket p)? open,
    required Identity sender,
  }) async {
    // open == null: the reader's phone is real, not simulated. The packet is
    // still sealed to their key and relayed; nobody here can open it.
    final relays = _pickRelays(relayCount);
    final received = BytesBuilder();
    List<HopObservation>? trace;
    String? resolvedSender;
    late MeshPacket last;
    final chunks = chunkUtf8(text, maxChunk);

    for (final chunk in chunks) {
      var p = await seal(chunk);
      final hops = <HopObservation>[
        _observe(_names[fromId]!, HopRole.sender, p, canRead: true),
      ];
      for (final relay in relays) {
        final canRead = await relayCanRead(relay, p);
        hops.add(_observe(relay, HopRole.relay, p, canRead: canRead));
        p = MeshPacket.decode(p.forwarded().encode());
      }
      if (open == null) {
        received.add(chunk);
        resolvedSender ??= fromId;
      } else {
        final opened = await open(p);
        if (opened == null) {
          throw StateError('${_names[readerId]} could not decrypt the packet');
        }
        hops.add(
            _observe(_names[readerId]!, HopRole.recipient, p, canRead: true));
        received.add(opened.$1);
        resolvedSender ??= opened.$2;
      }
      trace ??= hops;
      last = p;
    }

    if (resolvedSender == null) {
      throw StateError('Sender key does not match any known user');
    }
    return SimDelivery(
      text: utf8.decode(received.takeBytes()),
      senderId: resolvedSender,
      trace: trace!,
      packets: chunks.length,
      ttl: last.ttl,
      hopCount: last.hopCount,
    );
  }

  HopObservation _observe(
    String node,
    HopRole role,
    MeshPacket p, {
    required bool canRead,
  }) {
    final payload = p.payload;
    final preview = payload.length <= 10
        ? toHex(payload)
        : '${toHex(payload.sublist(0, 6))}…${toHex(payload.sublist(payload.length - 4))}';
    return HopObservation(
      node: node,
      role: role,
      canRead: canRead,
      ttl: p.ttl,
      hopCount: p.hopCount,
      wirePreview: preview,
      bytesOnAir: p.encode().length,
    );
  }

  List<String> _pickRelays(int count) {
    final pool = _relays.keys.toList()..shuffle(_rng);
    return pool.take(count.clamp(0, pool.length)).toList();
  }

  Identity _user(String id) {
    final user = _users[id];
    if (user == null) throw ArgumentError.value(id, 'userId', 'unknown user');
    return user;
  }

  DmCipher _dm(String userId) =>
      _dmCiphers.putIfAbsent(userId, () => DmCipher(_user(userId)));

  DmCipher _dmFor(String relay) =>
      _dmCiphers.putIfAbsent('relay:$relay', () => DmCipher(_relays[relay]!));

  List<PublicIdentity> _contactsOf(String userId) => [
        for (final e in _users.entries)
          if (e.key != userId) e.value.publicIdentity,
        ..._external.values,
      ];

  String? _userIdByKeyId(List<int> keyId) {
    for (final e in _external.entries) {
      if (constantTimeEquals(e.value.keyId, keyId)) return e.key;
    }
    for (final e in _users.entries) {
      if (constantTimeEquals(e.value.publicIdentity.keyId, keyId)) {
        return e.key;
      }
    }
    return null;
  }

  /// Every user holds every squad key here, as if all scanned the group QR.
  Future<SquadKey> _squadFor(String conversationId) async {
    final existing = _squads[conversationId];
    if (existing != null) return existing;
    final key = await SquadKey.generate();
    // Another call may have created it while we awaited.
    final raced = _squads[conversationId];
    if (raced != null) return raced;
    _squads[conversationId] = key;
    await _onSquadCreated?.call(conversationId, key);
    return key;
  }

  /// The squad key for [conversationId], creating (and saving) it if needed.
  Future<SquadKey> squadKeyFor(String conversationId) =>
      _squadFor(conversationId);
}

/// Splits [text] into UTF-8 chunks of at most [maxBytes], never inside a
/// character. Over BLE each chunk travels as its own packet.
List<Uint8List> chunkUtf8(String text, int maxBytes) {
  final chunks = <Uint8List>[];
  final current = BytesBuilder();
  for (final rune in text.runes) {
    final encoded = utf8.encode(String.fromCharCode(rune));
    if (current.length + encoded.length > maxBytes) {
      chunks.add(current.takeBytes());
    }
    current.add(encoded);
  }
  if (current.isNotEmpty || chunks.isEmpty) chunks.add(current.takeBytes());
  return chunks;
}
