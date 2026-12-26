// A file's sealed chunks, laid out here again from their description (packages/crypto/lib/file_seal.dart), so that what
// the core seals and opens is held to a second reading of it.
import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/file_seal.dart';

Uint8List _four(int n) => Uint8List(4)..buffer.asByteData().setUint32(0, n);
Uint8List _nonce(List<int> prefix, int index) => Uint8List.fromList([...prefix, ..._four(index)]);
Uint8List _bound(String id, int index, bool last) => Uint8List.fromList([...utf8.encode('ghost-file v1'), ...NetCrypto.unhex(id), ..._four(index), last ? 1 : 0]);

/// Chunk [index] of a file, sealed: its bytes then the tag.
Uint8List sealChunk(Uint8List key, List<int> prefix, String id, int index, bool last, List<int> plain) =>
    core.sealAt(key: key, nonce: _nonce(prefix, index), bound: _bound(id, index, last), clear: Uint8List.fromList(plain));

/// Chunk [index] opened; null where it was changed, moved, cut short or sealed under another key.
Uint8List? openChunk(Uint8List key, List<int> prefix, String id, int index, bool last, List<int> sealed) =>
    core.unsealAt(key: key, nonce: _nonce(prefix, index), bound: _bound(id, index, last), sealed: Uint8List.fromList(sealed));

/// Chunks [first] onward of a file of [size] bytes, whose plain bytes are [plain].
Uint8List sealRun({required Uint8List key, required List<int> prefix, required String fileId, required int size, required int first, required Uint8List plain, int chunkSize = FileSeal.chunk}) {
  final out = BytesBuilder(), chunks = FileSeal.chunks(size, chunkSize: chunkSize);
  for (var at = 0, i = first; i == first || at < plain.length; i++) {
    final end = at + FileSeal.plainLength(i, size, chunkSize: chunkSize);
    out.add(sealChunk(key, prefix, fileId, i, i == chunks - 1, Uint8List.sublistView(plain, at, end)));
    at = end;
  }
  return out.takeBytes();
}

/// What [sealRun] sealed; null where any chunk of it doesn't open.
Uint8List? openRun({required Uint8List key, required List<int> prefix, required String fileId, required int size, required int first, required Uint8List sealed, int chunkSize = FileSeal.chunk}) {
  final out = BytesBuilder(), chunks = FileSeal.chunks(size, chunkSize: chunkSize);
  for (var at = 0, i = first; at < sealed.length; i++) {
    final end = at + FileSeal.plainLength(i, size, chunkSize: chunkSize) + FileSeal.tag;
    if (end > sealed.length) return null;
    final plain = openChunk(key, prefix, fileId, i, i == chunks - 1, Uint8List.sublistView(sealed, at, end));
    if (plain == null) return null;
    out.add(plain);
    at = end;
  }
  return out.takeBytes();
}
