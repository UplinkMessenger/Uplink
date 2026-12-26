import 'dart:io';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

/// The SHA-256 of the file at [path], in hex, read off the screen's thread. A large one takes a while, and says how far
/// it has read as it goes ([told]).
Future<String> shaOfFile(String path, {void Function(int read)? told}) async {
  core.Checksum? sum;
  try {
    do {
      sum = await core.checksum(path: path, after: sum, most: 256 << 20);
      told?.call(sum.read);
    } while (sum.sha == null);
  } on core.CoreRefusal catch (refusal) {
    throw FileSystemException(refusal.why, path);
  }
  return sum.sha!;
}

/// A browser download's SHA-256, taken as its chunks come.
class FileDigestSink {
  core.Checksum? _sum;

  void add(Uint8List bytes) => _sum = core.checksumOf(after: _sum, bytes: bytes, last: false);
  String hex() => core.checksumOf(after: _sum, bytes: Uint8List(0), last: true).sha!;
}
