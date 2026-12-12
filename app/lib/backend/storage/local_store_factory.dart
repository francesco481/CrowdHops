import 'local_store.dart';
import 'local_store_factory_stub.dart'
    if (dart.library.io) 'local_store_factory_io.dart'
    if (dart.library.html) 'local_store_factory_web.dart';

Future<LocalMeshStore> createPlatformLocalStore({String dbName = 'crowdhops_mesh.db'}) =>
    createStoreImpl(dbName: dbName);
