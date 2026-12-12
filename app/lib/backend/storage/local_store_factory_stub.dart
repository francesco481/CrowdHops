import 'local_store.dart';

Future<LocalMeshStore> createStoreImpl({String dbName = 'crowdhops_mesh.db'}) async {
  return InMemoryMeshStore();
}
