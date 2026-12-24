import 'dart:typed_data';

import '../compute/native_compute.dart' show NativeMissing, nativeFileChunk, useNativeCompute;
import 'package:uplink_crypto/file_seal.dart';

/// FileSeal remains the sole definition of chunk boundaries, nonces and
/// associated data for both the worker and the web app.
Uint8List? _chunks(
  Uint8List key,
  Uint8List prefix,
  String fileId,
  int size,
  int first,
  int chunkSize,
  Uint8List bytes, {
  required bool seal,
}) {
  if (key.length != 32 || prefix.length != 8 || first < 0 || size < 0 || chunkSize <= 0) return null;
  final count = FileSeal.chunks(size, chunkSize: chunkSize);
  if (first >= count) return null;
  final out = BytesBuilder(copy: false);
  for (final c in FileSeal.runChunks(size: size, first: first, length: bytes.length, chunkSize: chunkSize, sealed: !seal)) {
    if (c.end < 0 || c.index >= count || c.index > 0xffffffff) return null;
    final nonce = FileSeal.nonceOf(prefix, c.index);
    final aad = FileSeal.aadOf(fileId, c.index, c.last);
    final result = nativeFileChunk(key, nonce, aad, Uint8List.sublistView(bytes, c.start, c.end), seal: seal);
    if (result == null) return null;
    out.add(result);
  }
  return out.takeBytes();
}

Uint8List sealFileRun(SealRun run) {
  if (!useNativeCompute || run.chunkSize > (4 << 20)) return FileSeal.sealRun(run);
  try {
    return _chunks(run.key, run.prefix, run.fileId, run.size, run.first, run.chunkSize, run.plain, seal: true) ??
        (throw ArgumentError('Invalid upload chunk'));
  } on NativeMissing {
    // The same bytes, more slowly: an app without its library still sends.
    return FileSeal.sealRun(run);
  }
}

Uint8List? openFileRun(OpenRun run) {
  if (!useNativeCompute || run.chunkSize > (4 << 20)) return FileSeal.openRun(run);
  if (run.sealed.isEmpty) return Uint8List(0);
  try {
    return _chunks(run.key, run.prefix, run.fileId, run.size, run.first, run.chunkSize, run.sealed, seal: false);
  } on FormatException {
    return null;
  } on NativeMissing {
    return FileSeal.openRun(run);
  }
}
