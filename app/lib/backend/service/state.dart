part of '../local_mesh_service.dart';

/// Location privacy: positions travel only inside squad-encrypted
/// `squadLocation` packets; beacons and packet headers never carry them.
const GeoDelta4 _hiddenGeo =
    GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel);

/// The first letters of the first two words, for an avatar.
String _initials(String name) => name
    .split(' ')
    .where((w) => w.isNotEmpty)
    .take(2)
    .map((w) => w[0])
    .join()
    .toUpperCase();

/// Everything the service remembers while it runs, shared by its parts: the
/// collaborators it was built with, this phone's keys, the keys of friends
/// and groups, timers, and the snapshot the interface draws.
abstract class _ServiceState extends MeshService {
  final MeshCrypto _crypto;
  final MeshRouter _router;
  final KeyVault _keyVault;
  final Future<LocalMeshStore> Function()? _storeFactory;
  final MeshTransport? _injectedTransport;
  final bool _autoTick;
  final bool _requireOnboarding;

  late LocalMeshStore _store;
  late MeshTransport _transport;
  SimpleKeyPair? _myKeyPair;
  Uint8List _myIdentitySeed = Uint8List(32);
  Uint8List _myPubKey = Uint8List(32);
  Uint8List _mySenderKeyId = Uint8List(4);
  Uint8List _squadRootKey = Uint8List(32); // set from the identity at init
  final Uint8List? _initialSquadKey;
  Uint8List _organizerPubKey = WireCodec.hexToBytes(kOrganizerPublicKeyHex);
  final Map<String, Uint8List> _friendPubKeys = {};

  Identity? _e2eeIdentity;
  DmCipher? _dmCipher;

  /// QR contacts with both public keys (X25519 for DMs, Ed25519 for
  /// signatures), kept in [_keyVault]. Keyed by sender key id hex / contact id.
  final Map<String, Contact> _qrContacts = {};
  final Map<String, SquadKey> _groupSquadKeys = {};
  final Map<String, String> _knownPeerNames = {};
  Future<Identity>? _e2eeInitFuture;
  int _rekeyEpoch = 0;

  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _flushTimer;
  final Duration _positionInterval;
  final PositionShareThrottle _positionThrottle;
  final DateTime Function() _clock;
  Timer? _positionTimer;

  Timer? _positionSoonTimer;

  /// Position packets waiting in the queue, by message id, and the slot each
  /// one replaces on the transport. Without it every move would add an
  /// event on every phone that carries it.
  final Map<String, String> _positionSlots = {};

  /// Active transport slot names from the most recent live position send, so
  /// entering Ghost Mode can immediately overwrite them with zeroed wipes.
  final Set<String> _activePositionSlotNames = {};

  /// Newest position timestamp applied per sender key id (drops replays).
  final Map<String, int> _lastPositionSec = {};

  /// Newest Ghost Mode wipe timestamp applied per sender key id.
  final Map<String, int> _lastGhostSec = {};

  int _lastSentPositionSec = 0;
  bool _hasPublishedPosition = false;

  int _nextPositionTimestampSec({bool mustAdvance = false}) {
    final now = _unixSec;
    if (mustAdvance && now <= _lastSentPositionSec) {
      _lastSentPositionSec = _lastSentPositionSec + 1;
    } else if (now > _lastSentPositionSec) {
      _lastSentPositionSec = now;
    }
    return _lastSentPositionSec;
  }

  /// What nearby phones report about each zone: `zoneId -> peerId -> (count, at)`.
  /// From every beacon and zone pulse heard, friends or not.
  final Map<int, Map<String, ({int count, DateTime at})>> _zonePeerCounts = {};
  Timer? _bannerTimer;
  Future<void>? _initFuture;
  bool _initialized = false;
  bool _disposed = false;
  bool _hasLocationFix = false;

  late MeshSnapshot _snapshot;

  _ServiceState({
    MeshCrypto? crypto,
    MeshRouter? router,
    KeyVault? keyVault,
    Future<LocalMeshStore> Function()? storeFactory,
    MeshTransport? transport,
    bool autoTick = true,
    bool requireOnboarding = false,
    Duration positionInterval = const Duration(seconds: 10),
    PositionShareThrottle? positionThrottle,
    DateTime Function()? clock,
    Uint8List? initialSquadKey,
  })  : _initialSquadKey = initialSquadKey,
        _positionInterval = positionInterval,
        _positionThrottle = positionThrottle ?? PositionShareThrottle(),
        _clock = clock ?? DateTime.now,
        _crypto = crypto ?? MeshCrypto(),
        _router = router ?? MeshRouter(),
        _keyVault = keyVault ?? KeyVault(MemorySecretStore()),
        _storeFactory = storeFactory,
        _injectedTransport = transport,
        _autoTick = autoTick,
        _requireOnboarding = requireOnboarding {
    _snapshot = buildSeedSnapshot(demoData: !_requireOnboarding);
  }

  /// Loads the stored identity and data and starts the transport, once.
  Future<void> initialize();

  @override
  MeshSnapshot get snapshot => _snapshot;

  @override
  bool get usesSimulatedLocations =>
      _injectedTransport == null || _injectedTransport is LoopbackSimTransport;

  @override
  bool get hasLocationFix => _hasLocationFix || usesSimulatedLocations;

  bool get isInitialized => _initialized;

  int get _unixSec => DateTime.now().millisecondsSinceEpoch ~/ 1000;
  MeshRouter get router => _router;
  MeshCrypto get crypto => _crypto;

  Future<void> _persistIdentity() async {
    if (!_initialized) return;
    await _store.saveIdentity(
      StoredIdentity(
        userId: _snapshot.me.id,
        identitySeed: _myIdentitySeed,
        signingPubKey: _myPubKey,
        squadRootKey: _squadRootKey,
        squadId: _snapshot.me.squadCode,
        firstName: _snapshot.me.firstName,
        lastName: _snapshot.me.lastName,
        language: _snapshot.me.language,
        ghostMode: _snapshot.me.ghostMode,
        autoBatterySaver: _snapshot.me.autoBatterySaver,
        notificationsEnabled: _snapshot.me.notificationsEnabled,
        medicalCard: _snapshot.me.medicalCard,
      ),
    );
  }

  MeshSnapshot _copySnapshot({
    LocalUserState? me,
    List<FriendNode>? friends,
    List<FestivalZone>? zones,
    List<Conversation>? conversations,
    List<MeshMessage>? messages,
    AppNotification? activeBanner,
    bool clearBanner = false,
    List<AppNotification>? notifications,
    ActiveMeeting? activeMeeting,
    bool clearMeeting = false,
    SosState? sos,
    MeshTelemetry? telemetry,
    List<PendingFriendRequest>? pendingFriendRequests,
  }) {
    return MeshSnapshot(
      me: me ?? _snapshot.me,
      friends: friends ?? _snapshot.friends,
      zones: zones ?? _snapshot.zones,
      conversations: conversations ?? _snapshot.conversations,
      messages: messages ?? _snapshot.messages,
      activeBanner:
          clearBanner ? null : (activeBanner ?? _snapshot.activeBanner),
      notifications: notifications ?? _snapshot.notifications,
      activeMeeting:
          clearMeeting ? null : (activeMeeting ?? _snapshot.activeMeeting),
      sos: sos ?? _snapshot.sos,
      telemetry: telemetry ?? _snapshot.telemetry,
      pendingFriendRequests:
          pendingFriendRequests ?? _snapshot.pendingFriendRequests,
    );
  }
}
