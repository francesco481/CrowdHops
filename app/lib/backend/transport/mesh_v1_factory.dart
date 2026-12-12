// The mesh v1 transport, or null where it cannot run (the web: its protocol
// core needs dart:io).
export 'mesh_v1_factory_stub.dart'
    if (dart.library.io) 'mesh_v1_factory_io.dart';
