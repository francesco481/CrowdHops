import 'position_share.dart';
import 'routing/mesh_router.dart';

/// Which transport carries the app's packets on a phone. Set at build time
/// with `--dart-define=MESH_TRANSPORT=...`; every phone in a mesh must use the
/// same one.
/// - `meshv1` (default on this branch): the team's own protocol over native
///   BLE (mock-protocol/PROTOCOL-V1.md).
/// - `ditto`: the Ditto SDK; needs the Ditto settings in the build.
/// - `native`: the app's first radio transport (BLE GATT + Multipeer/Nearby).
const String meshTransportMode =
    String.fromEnvironment('MESH_TRANSPORT', defaultValue: 'meshv1');
const bool useDittoTransport = meshTransportMode == 'ditto';
const bool useNativeTransport = meshTransportMode == 'native';
const bool useMeshV1Transport = !useDittoTransport && !useNativeTransport;

/// Settings for live positions on the map, used where the app is put
/// together (`main.dart`). They belong together: a phone that sends its
/// position every second sends `1 + friends` packets a second, and every
/// receiver counts all of a sender's packets against one budget. With the
/// router's default budget (10 packets, then one every 4 s) the positions
/// use it up and the same phone's messages and friend requests are dropped.

/// On every move of 2 m or more, at most once a second; every 9 s when still.
PositionShareThrottle livePositionThrottle() => PositionShareThrottle(
      minInterval: const Duration(seconds: 1),
      heartbeat: const Duration(seconds: 9),
      minMoveMeters: 2,
    );

/// Room for one position a second to 15 friends, plus messages. A sender is
/// still cut off above 20 packets a second.
MeshRouter liveRouter() => MeshRouter(bucketCapacity: 120, refillTokensPerSec: 20);
