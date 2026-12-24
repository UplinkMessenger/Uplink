// The computer's half of lib/desktop/update_native.dart, which calls the library in native/uplink-update.
// Null where the library is missing: the callers, such as lib/desktop/update_chunks.dart, then do it in Dart.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'package:uplink_crypto/aside.dart';
import '../platform_info.dart';

typedef _Update = Int32 Function(Pointer<Uint8>, Size, Pointer<Uint8>, Size, Pointer<Uint8>, Size);
typedef _Call = int Function(Pointer<Uint8>, int, Pointer<Uint8>, int, Pointer<Uint8>, int);

// Resolve only beside the installed executable. Never search the working
// directory or the system loader path for a library used to verify updates.
String? _library() {
  const testLibrary = String.fromEnvironment('UPLINK_UPDATE_TEST_LIBRARY');
  if (testLibrary.isNotEmpty && !const bool.fromEnvironment('dart.vm.product')) return testLibrary;
  final dir = File(PlatformInfo.resolvedExecutable).parent.path;
  if (PlatformInfo.isLinux) return '$dir/lib/libuplink_update.so';
  if (PlatformInfo.isWindows) return '$dir/uplink_update.dll';
  if (PlatformInfo.isMacOS) return '$dir/../Frameworks/libuplink_update.dylib';
  return null;
}

Uint8List? _invoke(List<String> paths, Uint8List? map, int count) {
  final library = _library();
  if (library == null || paths.any((p) => p.contains('\x00'))) return null;
  final _Call call;
  try {
    call = DynamicLibrary.open(library).lookupFunction<_Update, _Call>('uplink_update_v1');
  } on ArgumentError {
    return null; // Development builds can omit the native library.
  }
  final names = utf8.encode(paths.join('\x00'));
  return using((arena) {
    final pathBytes = arena<Uint8>(names.length);
    pathBytes.asTypedList(names.length).setAll(0, names);
    final raw = map == null ? nullptr.cast<Uint8>() : arena<Uint8>(map.length);
    if (map != null) raw.asTypedList(map.length).setAll(0, map);
    final result = arena<Uint8>(count);
    if (call(pathBytes, names.length, raw, map?.length ?? 0, result, count) != count) return null;
    return Uint8List.fromList(result.asTypedList(count));
  });
}

/// Run synchronous native disk I/O off the UI isolate. The first path is
/// the fresh partial file, followed by cached packages.
Future<Uint8List?> stageUpdate(List<String> paths, Uint8List map, int count) =>
    runAside(() => _invoke(paths, map, count));

Future<String?> nativeUpdateDigest(String path) => runAside(() {
  final digest = _invoke([path], null, 32);
  return digest?.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
});
