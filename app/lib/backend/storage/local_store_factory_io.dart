import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as sqf;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'local_store.dart';

Future<LocalMeshStore> createStoreImpl({String dbName = 'crowdhops_mesh.db'}) async {
  if (Platform.isAndroid || Platform.isIOS) {
    final base = await sqf.getDatabasesPath();
    return SqliteMeshStore(
      factory: sqf.databaseFactory,
      dbPath: p.join(base, dbName),
    );
  }
  sqfliteFfiInit();
  return SqliteMeshStore(
    factory: databaseFactoryFfi,
    dbPath: inMemoryDatabasePath,
  );
}
