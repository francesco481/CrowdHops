import 'package:crowdhops/backend/crypto/mesh_crypto.dart';
import 'package:crowdhops/backend/local_mesh_service.dart';
import 'package:crowdhops/backend/storage/local_store.dart';
import 'package:crowdhops/backend/transport/loopback_sim_transport.dart';
import 'package:crowdhops/crypto/key_vault.dart';

/// The real service on the built-in simulation, with the demo friends and
/// conversations, an in-memory store and no timers: what widget tests show.
LocalMeshService demoService({
  KeyVault? keyVault,
  bool requireOnboarding = false,
}) {
  final crypto = MeshCrypto();
  return LocalMeshService(
    crypto: crypto,
    // Named explicitly: under `flutter test` the platform reads as Android,
    // where the service would otherwise look for the phone's radios.
    transport: LoopbackSimTransport(
      crypto: crypto,
      squadRootKey: kDefaultSquadRootKey,
      autoTick: false,
      emitVirtualCrowd: !requireOnboarding,
    ),
    storeFactory: () async => InMemoryMeshStore(),
    autoTick: false,
    keyVault: keyVault,
    requireOnboarding: requireOnboarding,
    initialSquadKey: kDefaultSquadRootKey,
  );
}
