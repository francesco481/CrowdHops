import 'dart:convert';
import 'dart:typed_data';
import 'package:sqflite/sqflite.dart';
import '../../domain/models.dart';
import '../protocol/wire_codec.dart';

class StoredIdentity {
  final String userId;
  final Uint8List identitySeed; // 32 bytes
  final Uint8List signingPubKey; // 32 bytes
  final Uint8List squadRootKey; // 32 bytes
  final String squadId;
  final String firstName;
  final String lastName;
  final AppLanguage language;
  final bool ghostMode;
  final bool autoBatterySaver;
  final bool notificationsEnabled;
  final MedicalCard medicalCard;

  const StoredIdentity({
    required this.userId,
    required this.identitySeed,
    required this.signingPubKey,
    required this.squadRootKey,
    required this.squadId,
    required this.firstName,
    required this.lastName,
    required this.language,
    required this.ghostMode,
    required this.autoBatterySaver,
    required this.notificationsEnabled,
    required this.medicalCard,
  });

  StoredIdentity copyWith({
    String? firstName,
    String? lastName,
    AppLanguage? language,
    bool? ghostMode,
    bool? autoBatterySaver,
    bool? notificationsEnabled,
    MedicalCard? medicalCard,
    Uint8List? squadRootKey,
    String? squadId,
  }) {
    return StoredIdentity(
      userId: userId,
      identitySeed: identitySeed,
      signingPubKey: signingPubKey,
      squadRootKey: squadRootKey ?? this.squadRootKey,
      squadId: squadId ?? this.squadId,
      firstName: firstName ?? this.firstName,
      lastName: lastName ?? this.lastName,
      language: language ?? this.language,
      ghostMode: ghostMode ?? this.ghostMode,
      autoBatterySaver: autoBatterySaver ?? this.autoBatterySaver,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      medicalCard: medicalCard ?? this.medicalCard,
    );
  }
}

class StoredOutboundPacket {
  final String msgIdHex;
  final QoSPriority priority;
  final Uint8List rawBytes;
  final int createdAtMs;

  const StoredOutboundPacket({
    required this.msgIdHex,
    required this.priority,
    required this.rawBytes,
    required this.createdAtMs,
  });
}

/// Abstract persistence boundary for the offline mini-backend.
abstract class LocalMeshStore {
  Future<void> init();
  Future<void> close();

  Future<StoredIdentity?> loadIdentity();
  Future<void> saveIdentity(StoredIdentity identity);

  Future<List<FriendNode>> loadFriends();
  Future<void> upsertFriend(FriendNode friend);
  Future<void> deleteFriend(String friendId);

  Future<List<Conversation>> loadConversations();
  Future<void> upsertConversation(Conversation conv);
  Future<void> deleteConversation(String conversationId);

  Future<List<MeshMessage>> loadMessages({int limit = 300});
  Future<void> saveMessage(MeshMessage msg);

  Future<List<AppNotification>> loadNotifications({int limit = 100});
  Future<void> saveNotification(AppNotification notif);
  Future<void> markAllNotificationsRead();
  Future<void> markConversationNotificationsRead(String conversationId);

  Future<List<String>> loadSeenMsgIds();
  Future<void> recordSeenMsgId(String msgIdHex, int seenAtMs);

  Future<List<StoredOutboundPacket>> loadOutboundQueue();
  Future<void> enqueueOutboundPacket(StoredOutboundPacket packet);
  Future<void> deleteOutboundPacket(String msgIdHex);

  Future<void> saveFriendPubKey(String keyIdHex, Uint8List pubKey);
  Future<Map<String, Uint8List>> loadFriendPubKeys();

  /// Burns all local chat history, friends, keys, notifications, and queues.
  Future<void> wipeAllHistoryAndKeys();
}

/// Pure in-memory store fallback (used on Flutter Web / ephemeral tests).
class InMemoryMeshStore implements LocalMeshStore {
  StoredIdentity? _identity;
  final Map<String, FriendNode> _friends = {};
  final Map<String, Conversation> _conversations = {};
  final List<MeshMessage> _messages = [];
  final List<AppNotification> _notifications = [];
  final List<String> _seenIds = [];
  final Map<String, StoredOutboundPacket> _outbound = {};
  final Map<String, Uint8List> _pubKeys = {};

  @override
  Future<void> init() async {}

  @override
  Future<void> close() async {}

  @override
  Future<StoredIdentity?> loadIdentity() async => _identity;

  @override
  Future<void> saveIdentity(StoredIdentity identity) async {
    _identity = identity;
  }

  @override
  Future<List<FriendNode>> loadFriends() async => _friends.values.toList();

  @override
  Future<void> upsertFriend(FriendNode friend) async {
    _friends[friend.id] = friend;
  }

  @override
  Future<void> deleteFriend(String friendId) async {
    _friends.remove(friendId);
  }

  @override
  Future<List<Conversation>> loadConversations() async =>
      _conversations.values.toList();

  @override
  Future<void> upsertConversation(Conversation conv) async {
    _conversations[conv.id] = conv;
  }

  @override
  Future<void> deleteConversation(String conversationId) async {
    _conversations.remove(conversationId);
    _messages.removeWhere((m) => m.conversationId == conversationId);
  }

  @override
  Future<List<MeshMessage>> loadMessages({int limit = 300}) async {
    if (_messages.length <= limit) return List.of(_messages);
    return _messages.sublist(_messages.length - limit);
  }

  @override
  Future<void> saveMessage(MeshMessage msg) async {
    if (_messages.any((m) => m.msgId == msg.msgId)) return;
    _messages.add(msg);
  }

  @override
  Future<List<AppNotification>> loadNotifications({int limit = 100}) async {
    if (_notifications.length <= limit) return List.of(_notifications);
    return _notifications.sublist(0, limit);
  }

  @override
  Future<void> saveNotification(AppNotification notif) async {
    _notifications.insert(0, notif);
  }

  @override
  Future<void> markAllNotificationsRead() async {
    for (var i = 0; i < _notifications.length; i++) {
      _notifications[i] = _notifications[i].copyWith(read: true);
    }
  }

  @override
  Future<void> markConversationNotificationsRead(String conversationId) async {
    for (var i = 0; i < _notifications.length; i++) {
      if (_notifications[i].conversationId == conversationId) {
        _notifications[i] = _notifications[i].copyWith(read: true);
      }
    }
  }

  @override
  Future<List<String>> loadSeenMsgIds() async => List.of(_seenIds);

  @override
  Future<void> recordSeenMsgId(String msgIdHex, int seenAtMs) async {
    if (!_seenIds.contains(msgIdHex)) {
      _seenIds.add(msgIdHex);
    }
  }

  @override
  Future<List<StoredOutboundPacket>> loadOutboundQueue() async {
    final list = _outbound.values.toList()
      ..sort((a, b) => a.priority.index.compareTo(b.priority.index));
    return list;
  }

  @override
  Future<void> enqueueOutboundPacket(StoredOutboundPacket packet) async {
    _outbound[packet.msgIdHex] = packet;
  }

  @override
  Future<void> deleteOutboundPacket(String msgIdHex) async {
    _outbound.remove(msgIdHex);
  }

  @override
  Future<void> saveFriendPubKey(String keyIdHex, Uint8List pubKey) async {
    _pubKeys[keyIdHex] = Uint8List.fromList(pubKey);
  }

  @override
  Future<Map<String, Uint8List>> loadFriendPubKeys() async =>
      Map.of(_pubKeys);

  @override
  Future<void> wipeAllHistoryAndKeys() async {
    _friends.clear();
    _conversations.clear();
    _messages.clear();
    _notifications.clear();
    _seenIds.clear();
    _outbound.clear();
    _pubKeys.clear();
  }
}

/// Real SQLite Store-and-Forward local database for Android / iOS / desktop tests.
class SqliteMeshStore implements LocalMeshStore {
  final DatabaseFactory _factory;
  final String _dbPath;
  Database? _db;

  SqliteMeshStore({
    required DatabaseFactory factory,
    required String dbPath,
  })  : _factory = factory,
        _dbPath = dbPath;

  Database get _database {
    final db = _db;
    if (db == null) {
      throw StateError('SqliteMeshStore not initialized');
    }
    return db;
  }

  @override
  Future<void> init() async {
    if (_db != null) return;
    _db = await _factory.openDatabase(
      _dbPath,
      options: OpenDatabaseOptions(
        version: 3,
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await db.execute(
              'ALTER TABLE conversations ADD COLUMN admin_key_id_hex TEXT',
            );
            await db.execute(
              'ALTER TABLE conversations ADD COLUMN member_ids_json TEXT',
            );
          }
          if (oldVersion < 3) {
            await db.execute(
              'ALTER TABLE friends ADD COLUMN is_ghost INTEGER NOT NULL DEFAULT 0',
            );
            await db.execute(
              'ALTER TABLE friends ADD COLUMN position_updated_ms INTEGER',
            );
          }
        },
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE identity (
              id INTEGER PRIMARY KEY CHECK (id = 1),
              user_id TEXT NOT NULL,
              seed_hex TEXT NOT NULL,
              pub_hex TEXT NOT NULL,
              squad_key_hex TEXT NOT NULL,
              squad_id TEXT NOT NULL,
              first_name TEXT NOT NULL,
              last_name TEXT NOT NULL,
              lang TEXT NOT NULL,
              ghost_mode INTEGER NOT NULL,
              auto_battery_saver INTEGER NOT NULL,
              notifications_enabled INTEGER NOT NULL,
              blood_type TEXT NOT NULL,
              allergies TEXT NOT NULL,
              emergency_contact TEXT NOT NULL,
              medical_note TEXT NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE friends (
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              ephemeral_hex TEXT NOT NULL,
              dx INTEGER NOT NULL,
              dy INTEGER NOT NULL,
              battery_pct INTEGER NOT NULL,
              last_seen_ms INTEGER NOT NULL,
              position_updated_ms INTEGER,
              is_ghost INTEGER NOT NULL DEFAULT 0,
              hops INTEGER NOT NULL,
              rssi INTEGER NOT NULL,
              is_lost_phone INTEGER NOT NULL,
              flash_sync_active INTEGER NOT NULL,
              flash_hue INTEGER NOT NULL,
              quick_status TEXT NOT NULL,
              last_breath_note TEXT
            )
          ''');
          await db.execute('''
            CREATE TABLE conversations (
              id TEXT PRIMARY KEY,
              kind INTEGER NOT NULL,
              title TEXT NOT NULL,
              subtitle TEXT NOT NULL,
              avatar_text TEXT NOT NULL,
              verified INTEGER NOT NULL,
              read_only INTEGER NOT NULL,
              unread_count INTEGER NOT NULL,
              friend_id TEXT,
              admin_key_id_hex TEXT,
              member_ids_json TEXT
            )
          ''');
          await db.execute('''
            CREATE TABLE messages (
              msg_id TEXT PRIMARY KEY,
              conversation_id TEXT NOT NULL,
              type INTEGER NOT NULL,
              priority INTEGER NOT NULL,
              ttl INTEGER NOT NULL,
              hop_count INTEGER NOT NULL,
              sender_id TEXT NOT NULL,
              sender_name TEXT NOT NULL,
              text TEXT NOT NULL,
              timestamp_ms INTEGER NOT NULL,
              verified_ed25519 INTEGER NOT NULL,
              encrypted_e2ee INTEGER NOT NULL,
              hop_trace_json TEXT NOT NULL,
              is_meeting INTEGER NOT NULL
            )
          ''');
          await db.execute(
            'CREATE INDEX idx_messages_ts ON messages (timestamp_ms ASC)',
          );
          await db.execute('''
            CREATE TABLE notifications (
              id TEXT PRIMARY KEY,
              title TEXT NOT NULL,
              body TEXT NOT NULL,
              conversation_id TEXT NOT NULL,
              is_official INTEGER NOT NULL,
              is_sos INTEGER NOT NULL,
              created_at_ms INTEGER NOT NULL,
              is_read INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE seen_ids (
              msg_id_hex TEXT PRIMARY KEY,
              seen_at_ms INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE outbound_queue (
              msg_id_hex TEXT PRIMARY KEY,
              priority INTEGER NOT NULL,
              raw_bytes BLOB NOT NULL,
              created_at_ms INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE friend_keys (
              key_id_hex TEXT PRIMARY KEY,
              pub_hex TEXT NOT NULL
            )
          ''');
        },
      ),
    );
  }

  @override
  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  @override
  Future<StoredIdentity?> loadIdentity() async {
    final rows = await _database.query('identity', where: 'id = 1');
    if (rows.isEmpty) return null;
    final r = rows.first;
    return StoredIdentity(
      userId: r['user_id'] as String,
      identitySeed: WireCodec.hexToBytes(r['seed_hex'] as String),
      signingPubKey: WireCodec.hexToBytes(r['pub_hex'] as String),
      squadRootKey: WireCodec.hexToBytes(r['squad_key_hex'] as String),
      squadId: r['squad_id'] as String,
      firstName: r['first_name'] as String,
      lastName: r['last_name'] as String,
      language: (r['lang'] as String) == 'en' ? AppLanguage.en : AppLanguage.ro,
      ghostMode: (r['ghost_mode'] as int) == 1,
      autoBatterySaver: (r['auto_battery_saver'] as int) == 1,
      notificationsEnabled: (r['notifications_enabled'] as int) == 1,
      medicalCard: MedicalCard(
        bloodType: r['blood_type'] as String,
        allergies: r['allergies'] as String,
        conditions: r['medical_note'] as String,
        emergencyContact: r['emergency_contact'] as String,
      ),
    );
  }

  @override
  Future<void> saveIdentity(StoredIdentity identity) async {
    await _database.insert(
      'identity',
      {
        'id': 1,
        'user_id': identity.userId,
        'seed_hex': WireCodec.bytesToHex(identity.identitySeed),
        'pub_hex': WireCodec.bytesToHex(identity.signingPubKey),
        'squad_key_hex': WireCodec.bytesToHex(identity.squadRootKey),
        'squad_id': identity.squadId,
        'first_name': identity.firstName,
        'last_name': identity.lastName,
        'lang': identity.language == AppLanguage.en ? 'en' : 'ro',
        'ghost_mode': identity.ghostMode ? 1 : 0,
        'auto_battery_saver': identity.autoBatterySaver ? 1 : 0,
        'notifications_enabled': identity.notificationsEnabled ? 1 : 0,
        'blood_type': identity.medicalCard.bloodType,
        'allergies': identity.medicalCard.allergies,
        'emergency_contact': identity.medicalCard.emergencyContact,
        'medical_note': identity.medicalCard.conditions,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<List<FriendNode>> loadFriends() async {
    final rows = await _database.query('friends');
    return rows
        .map(
          (r) {
            final isGhost = ((r['is_ghost'] as int?) ?? 0) == 1;
            final posMs = r['position_updated_ms'] as int?;
            return FriendNode(
              id: r['id'] as String,
              name: r['name'] as String,
              ephemeralIdHex: r['ephemeral_hex'] as String,
              delta: isGhost
                  ? const GeoDelta4(dx: 0, dy: 0)
                  : GeoDelta4(dx: r['dx'] as int, dy: r['dy'] as int),
              batteryPct: r['battery_pct'] as int,
              lastSeenAt:
                  DateTime.fromMillisecondsSinceEpoch(r['last_seen_ms'] as int),
              positionUpdatedAt: isGhost || posMs == null
                  ? null
                  : DateTime.fromMillisecondsSinceEpoch(posMs),
              isGhost: isGhost,
              hops: r['hops'] as int,
              rssi: r['rssi'] as int,
              isLostPhone: (r['is_lost_phone'] as int) == 1,
              flashSyncActive: (r['flash_sync_active'] as int) == 1,
              flashHue: r['flash_hue'] as int,
              quickStatus: r['quick_status'] as String,
              lastBreathNote: isGhost ? null : r['last_breath_note'] as String?,
            );
          },
        )
        .toList();
  }

  @override
  Future<void> upsertFriend(FriendNode friend) async {
    await _database.insert(
      'friends',
      {
        'id': friend.id,
        'name': friend.name,
        'ephemeral_hex': friend.ephemeralIdHex,
        'dx': friend.isGhost ? 0 : friend.delta.dx,
        'dy': friend.isGhost ? 0 : friend.delta.dy,
        'battery_pct': friend.batteryPct,
        'last_seen_ms': friend.lastSeenAt.millisecondsSinceEpoch,
        'position_updated_ms':
            friend.isGhost ? null : friend.positionUpdatedAt?.millisecondsSinceEpoch,
        'is_ghost': friend.isGhost ? 1 : 0,
        'hops': friend.hops,
        'rssi': friend.rssi,
        'is_lost_phone': friend.isLostPhone ? 1 : 0,
        'flash_sync_active': friend.flashSyncActive ? 1 : 0,
        'flash_hue': friend.flashHue,
        'quick_status': friend.quickStatus,
        'last_breath_note': friend.isGhost ? null : friend.lastBreathNote,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> deleteFriend(String friendId) async {
    await _database.delete('friends', where: 'id = ?', whereArgs: [friendId]);
  }

  @override
  Future<List<Conversation>> loadConversations() async {
    final rows = await _database.query('conversations');
    return rows
        .map(
          (r) {
            final membersRaw = r['member_ids_json'] as String?;
            var members = const <String>[];
            if (membersRaw != null && membersRaw.isNotEmpty) {
              try {
                final decoded = jsonDecode(membersRaw) as List<dynamic>;
                members = decoded.map((e) => '$e').toList();
              } catch (_) {}
            }
            return Conversation(
              id: r['id'] as String,
              kind: ConversationKind.values[r['kind'] as int],
              title: r['title'] as String,
              subtitle: r['subtitle'] as String,
              avatarText: r['avatar_text'] as String,
              verified: (r['verified'] as int) == 1,
              readOnly: (r['read_only'] as int) == 1,
              unreadCount: r['unread_count'] as int,
              friendId: r['friend_id'] as String?,
              memberIds: members,
              adminKeyIdHex: r['admin_key_id_hex'] as String?,
            );
          },
        )
        .toList();
  }

  @override
  Future<void> upsertConversation(Conversation conv) async {
    await _database.insert(
      'conversations',
      {
        'id': conv.id,
        'kind': conv.kind.index,
        'title': conv.title,
        'subtitle': conv.subtitle,
        'avatar_text': conv.avatarText,
        'verified': conv.verified ? 1 : 0,
        'read_only': conv.readOnly ? 1 : 0,
        'unread_count': conv.unreadCount,
        'friend_id': conv.friendId,
        'admin_key_id_hex': conv.adminKeyIdHex,
        'member_ids_json': jsonEncode(conv.memberIds),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> deleteConversation(String conversationId) async {
    await _database.delete('conversations', where: 'id = ?', whereArgs: [conversationId]);
    await _database.delete('messages', where: 'conversation_id = ?', whereArgs: [conversationId]);
  }

  @override
  Future<List<MeshMessage>> loadMessages({int limit = 300}) async {
    final rows = await _database.query(
      'messages',
      orderBy: 'timestamp_ms ASC',
      limit: limit,
    );
    return rows
        .map(
          (r) => MeshMessage(
            msgId: r['msg_id'] as String,
            conversationId: r['conversation_id'] as String,
            type: PacketType.values[r['type'] as int],
            priority: QoSPriority.values[r['priority'] as int],
            ttl: r['ttl'] as int,
            hopCount: r['hop_count'] as int,
            senderId: r['sender_id'] as String,
            senderName: r['sender_name'] as String,
            text: r['text'] as String,
            timestamp:
                DateTime.fromMillisecondsSinceEpoch(r['timestamp_ms'] as int),
            verifiedEd25519: (r['verified_ed25519'] as int) == 1,
            encryptedE2EE: (r['encrypted_e2ee'] as int) == 1,
            hopTrace: (jsonDecode(r['hop_trace_json'] as String) as List)
                .cast<String>(),
          ),
        )
        .toList();
  }

  @override
  Future<void> saveMessage(MeshMessage msg) async {
    await _database.insert(
      'messages',
      {
        'msg_id': msg.msgId,
        'conversation_id': msg.conversationId,
        'type': msg.type.index,
        'priority': msg.priority.index,
        'ttl': msg.ttl,
        'hop_count': msg.hopCount,
        'sender_id': msg.senderId,
        'sender_name': msg.senderName,
        'text': msg.text,
        'timestamp_ms': msg.timestamp.millisecondsSinceEpoch,
        'verified_ed25519': msg.verifiedEd25519 ? 1 : 0,
        'encrypted_e2ee': msg.encryptedE2EE ? 1 : 0,
        'hop_trace_json': jsonEncode(msg.hopTrace),
        'is_meeting': msg.type == PacketType.squadLocation ? 1 : 0,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  @override
  Future<List<AppNotification>> loadNotifications({int limit = 100}) async {
    final rows = await _database.query(
      'notifications',
      orderBy: 'created_at_ms DESC',
      limit: limit,
    );
    return rows
        .map(
          (r) => AppNotification(
            id: r['id'] as String,
            title: r['title'] as String,
            body: r['body'] as String,
            conversationId: r['conversation_id'] as String,
            isOfficial: (r['is_official'] as int) == 1,
            isSos: (r['is_sos'] as int) == 1,
            createdAt:
                DateTime.fromMillisecondsSinceEpoch(r['created_at_ms'] as int),
            read: (r['is_read'] as int) == 1,
          ),
        )
        .toList();
  }

  @override
  Future<void> saveNotification(AppNotification notif) async {
    await _database.insert(
      'notifications',
      {
        'id': notif.id,
        'title': notif.title,
        'body': notif.body,
        'conversation_id': notif.conversationId,
        'is_official': notif.isOfficial ? 1 : 0,
        'is_sos': notif.isSos ? 1 : 0,
        'created_at_ms': notif.createdAt.millisecondsSinceEpoch,
        'is_read': notif.read ? 1 : 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> markAllNotificationsRead() async {
    await _database.update('notifications', {'is_read': 1});
  }

  @override
  Future<void> markConversationNotificationsRead(String conversationId) async {
    await _database.update(
      'notifications',
      {'is_read': 1},
      where: 'conversation_id = ?',
      whereArgs: [conversationId],
    );
  }

  @override
  Future<List<String>> loadSeenMsgIds() async {
    final rows = await _database.query(
      'seen_ids',
      // The newest ids: those are the ones that can still arrive again.
      orderBy: 'seen_at_ms DESC',
      limit: 4096,
    );
    return rows.map((r) => r['msg_id_hex'] as String).toList();
  }

  @override
  Future<void> recordSeenMsgId(String msgIdHex, int seenAtMs) async {
    await _database.insert(
      'seen_ids',
      {'msg_id_hex': msgIdHex, 'seen_at_ms': seenAtMs},
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    // Live positions add several ids a second. Keep the last half hour, or
    // the table grows by a million rows a day.
    if (++_seenInserts % 500 == 0) {
      await _database.delete(
        'seen_ids',
        where: 'seen_at_ms < ?',
        whereArgs: [seenAtMs - _seenKeepMs],
      );
    }
  }

  int _seenInserts = 0;
  static const int _seenKeepMs = 30 * 60 * 1000;

  @override
  Future<List<StoredOutboundPacket>> loadOutboundQueue() async {
    final rows = await _database.query(
      'outbound_queue',
      orderBy: 'priority ASC, created_at_ms ASC',
    );
    return rows
        .map(
          (r) => StoredOutboundPacket(
            msgIdHex: r['msg_id_hex'] as String,
            priority: QoSPriority.values[r['priority'] as int],
            rawBytes: Uint8List.fromList(r['raw_bytes'] as List<int>),
            createdAtMs: r['created_at_ms'] as int,
          ),
        )
        .toList();
  }

  @override
  Future<void> enqueueOutboundPacket(StoredOutboundPacket packet) async {
    await _database.insert(
      'outbound_queue',
      {
        'msg_id_hex': packet.msgIdHex,
        'priority': packet.priority.index,
        'raw_bytes': packet.rawBytes,
        'created_at_ms': packet.createdAtMs,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> deleteOutboundPacket(String msgIdHex) async {
    await _database.delete(
      'outbound_queue',
      where: 'msg_id_hex = ?',
      whereArgs: [msgIdHex],
    );
  }

  @override
  Future<void> saveFriendPubKey(String keyIdHex, Uint8List pubKey) async {
    await _database.insert(
      'friend_keys',
      {'key_id_hex': keyIdHex, 'pub_hex': WireCodec.bytesToHex(pubKey)},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<Map<String, Uint8List>> loadFriendPubKeys() async {
    final rows = await _database.query('friend_keys');
    return {
      for (final r in rows)
        r['key_id_hex'] as String: WireCodec.hexToBytes(r['pub_hex'] as String),
    };
  }

  @override
  Future<void> wipeAllHistoryAndKeys() async {
    await _database.transaction((txn) async {
      await txn.delete('friends');
      await txn.delete('conversations');
      await txn.delete('messages');
      await txn.delete('notifications');
      await txn.delete('seen_ids');
      await txn.delete('outbound_queue');
      await txn.delete('friend_keys');
    });
  }
}
