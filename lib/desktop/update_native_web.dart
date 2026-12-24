// The browser's half of lib/desktop/update_native.dart: a page never installs an update, so both are null.
import 'dart:typed_data';

Future<Uint8List?> stageUpdate(List<String> paths, Uint8List map, int count) async => null;
Future<String?> nativeUpdateDigest(String path) async => null;
