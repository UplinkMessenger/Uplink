import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:pointycastle/digests/sha256.dart';

import 'update_download.dart';
import 'update_native.dart';

/// Reference to a release artifact's optional content-defined chunk map (`UCMAP01`).
class ChunkMapRef {
  const ChunkMapRef({required this.url, required this.bytes, required this.sha256});

  final Uri url;
  final int bytes;
  final String sha256;

  static const int minBytes = UpdateChunkMap.headerBytes;
  static const int maxBytes = UpdateChunkMap.maxMapBytes;

  /// Parses an optional `chunks` object from a feed entry, resolved relative to [feed]
  /// and restricted to the same origin. Returns null when absent or invalid so malformed
  /// optional metadata never breaks full-package updates.
  static ChunkMapRef? tryParse(Object? raw, Uri feed) {
    if (raw is! Map) return null;
    final url = raw['url'], bytes = raw['bytes'], sha = raw['sha256'];
    if (url is! String || url.isEmpty) return null;
    if (bytes is! int || bytes < minBytes || bytes > maxBytes) return null;
    if (sha is! String || !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sha)) return null;
    final Uri resolved;
    try {
      resolved = feed.resolve(url);
    } catch (_) {
      return null;
    }
    if (resolved.scheme != feed.scheme || resolved.host != feed.host || resolved.port != feed.port) {
      return null;
    }
    return ChunkMapRef(url: resolved, bytes: bytes, sha256: sha.toLowerCase());
  }
}

/// One chunk entry in a target artifact.
class ChunkEntry {
  const ChunkEntry({required this.offset, required this.length, required this.sha256Hex});

  final int offset;
  final int length;
  final String sha256Hex;
}

/// Inclusive byte range `[start, end]` to download from the target artifact.
class ByteRange {
  const ByteRange(this.start, this.end);

  final int start;
  final int end;

  int get length => end - start + 1;
}

/// Parsed and validated `UCMAP01` binary chunk map.
class UpdateChunkMap {
  const UpdateChunkMap({
    required this.avgBits,
    required this.minChunk,
    required this.maxChunk,
    required this.fileSize,
    required this.fileSha256,
    required this.chunks,
  });

  static const List<int> magic = <int>[0x55, 0x43, 0x4D, 0x41, 0x50, 0x30, 0x31, 0x0A]; // "UCMAP01\n"
  static const int version = 1;
  static const int algoFastCdc32Sha256 = 1;
  static const int headerBytes = 64;
  static const int entryBytes = 36;
  static const int maxMapBytes = 4 << 20;
  static const int defaultMinChunk = 16384;
  static const int defaultAvgBits = 16;
  static const int defaultMaxChunk = 262144;
  static const int _two32 = 4294967296;

  final int avgBits;
  final int minChunk;
  final int maxChunk;
  final int fileSize;
  final String fileSha256;
  final List<ChunkEntry> chunks;

  /// Parses and validates a binary `UCMAP01` map. Throws [FormatException] on any malformed
  /// header, size mismatch, or target digest mismatch.
  static UpdateChunkMap parse(Uint8List raw, {int? expectedSize, String? expectedSha256}) {
    if (raw.length < headerBytes || raw.length > maxMapBytes) {
      throw FormatException('Chunk map size out of bounds: ${raw.length}');
    }
    for (var i = 0; i < magic.length; i++) {
      if (raw[i] != magic[i]) throw const FormatException('Invalid chunk map magic');
    }
    final ver = raw[8], algo = raw[9], avgBits = raw[10], flags = raw[11];
    if (ver != version || algo != algoFastCdc32Sha256 || flags != 0) {
      throw FormatException('Unsupported chunk map header: v=$ver algo=$algo flags=$flags');
    }
    final data = ByteData.sublistView(raw);
    final minChunk = data.getUint32(12, Endian.big);
    final maxChunk = data.getUint32(16, Endian.big);
    validateParams(minChunk: minChunk, avgBits: avgBits, maxChunk: maxChunk);

    // Avoid shifts >= 32 so source guards stay happy across native and web.
    final sizeHi = data.getUint32(20, Endian.big);
    final sizeLo = data.getUint32(24, Endian.big);
    if (sizeHi > 0x1fffff) throw const FormatException('Chunk map fileSize overflow');
    final fileSize = sizeHi * _two32 + sizeLo;

    final chunkCount = data.getUint32(28, Endian.big);
    final expectedLen = headerBytes + chunkCount * entryBytes;
    if (raw.length != expectedLen) {
      throw FormatException('Chunk map length ${raw.length} != expected $expectedLen');
    }

    final fileSha256 = _hexOf(raw, 32, 32);
    if (expectedSize != null && fileSize != expectedSize) {
      throw FormatException('Chunk map fileSize $fileSize != expected $expectedSize');
    }
    if (expectedSha256 != null && fileSha256 != expectedSha256.toLowerCase()) {
      throw FormatException('Chunk map fileSha256 mismatch');
    }

    final chunks = <ChunkEntry>[];
    var at = headerBytes;
    var offset = 0;
    for (var i = 0; i < chunkCount; i++) {
      final length = data.getUint32(at, Endian.big);
      if (length <= 0 || length > maxChunk) {
        throw FormatException('Invalid chunk $i length: $length');
      }
      final sha = _hexOf(raw, at + 4, 32);
      chunks.add(ChunkEntry(offset: offset, length: length, sha256Hex: sha));
      offset += length;
      at += entryBytes;
    }
    if (offset != fileSize) {
      throw FormatException('Chunk sum $offset != fileSize $fileSize');
    }
    return UpdateChunkMap(
      avgBits: avgBits,
      minChunk: minChunk,
      maxChunk: maxChunk,
      fileSize: fileSize,
      fileSha256: fileSha256,
      chunks: chunks,
    );
  }

  /// Encodes this map to binary `UCMAP01` bytes (used by tests and vector checks).
  Uint8List encode() {
    validateParams(minChunk: minChunk, avgBits: avgBits, maxChunk: maxChunk);
    final out = Uint8List(headerBytes + chunks.length * entryBytes);
    final data = ByteData.sublistView(out);
    out.setRange(0, 8, magic);
    out[8] = version;
    out[9] = algoFastCdc32Sha256;
    out[10] = avgBits;
    out[11] = 0;
    data.setUint32(12, minChunk, Endian.big);
    data.setUint32(16, maxChunk, Endian.big);
    data.setUint32(20, fileSize ~/ _two32, Endian.big);
    data.setUint32(24, fileSize % _two32, Endian.big);
    data.setUint32(28, chunks.length, Endian.big);
    _writeHex(out, 32, fileSha256);

    var at = headerBytes;
    var total = 0;
    for (final chunk in chunks) {
      if (chunk.length <= 0 || chunk.length > maxChunk) {
        throw FormatException('Invalid chunk length: ${chunk.length}');
      }
      data.setUint32(at, chunk.length, Endian.big);
      _writeHex(out, at + 4, chunk.sha256Hex);
      at += entryBytes;
      total += chunk.length;
    }
    if (total != fileSize) {
      throw FormatException('Chunk sum $total != fileSize $fileSize');
    }
    return out;
  }

  /// Chunks [bytes] in memory and produces a validated [UpdateChunkMap].
  static UpdateChunkMap fromBytes(
    Uint8List bytes, {
    int minChunk = defaultMinChunk,
    int avgBits = defaultAvgBits,
    int maxChunk = defaultMaxChunk,
  }) {
    validateParams(minChunk: minChunk, avgBits: avgBits, maxChunk: maxChunk);
    final cdc = FastCdc32(minChunk: minChunk, avgBits: avgBits, maxChunk: maxChunk);
    final chunks = <ChunkEntry>[];
    var pos = 0;
    while (pos < bytes.length) {
      final len = cdc.nextLength(bytes, pos, bytes.length - pos);
      final slice = Uint8List.sublistView(bytes, pos, pos + len);
      chunks.add(ChunkEntry(offset: pos, length: len, sha256Hex: _sha256Bytes(slice)));
      pos += len;
    }
    return UpdateChunkMap(
      avgBits: avgBits,
      minChunk: minChunk,
      maxChunk: maxChunk,
      fileSize: bytes.length,
      fileSha256: _sha256Bytes(bytes),
      chunks: chunks,
    );
  }

  static void validateParams({required int minChunk, required int avgBits, required int maxChunk}) {
    if (avgBits < 12 || avgBits > 20) {
      throw FormatException('Invalid avgBits: $avgBits');
    }
    final avgChunk = 1 << avgBits;
    if (minChunk < 4096 || minChunk > avgChunk) {
      throw FormatException('Invalid minChunk: $minChunk');
    }
    if (maxChunk < avgChunk || maxChunk > maxMapBytes) {
      throw FormatException('Invalid maxChunk: $maxChunk');
    }
  }
}

/// Deterministic FastCDC-32 normalized Gear rolling hash chunker (matches `tool/lib/update_chunks.mjs`).
class FastCdc32 {
  FastCdc32({required this.minChunk, required this.avgBits, required this.maxChunk})
      : _avgChunk = 1 << avgBits,
        _maskS = _topMask(avgBits + 1),
        _maskL = _topMask(avgBits - 1),
        _gear = gearTable;

  static int _topMask(int bits) {
    final shift = 32 - bits;
    return (((1 << bits) - 1) << shift) & 0xffffffff;
  }

  final int minChunk;
  final int avgBits;
  final int maxChunk;
  final int _avgChunk;
  final int _maskS;
  final int _maskL;
  final Uint32List _gear;

  static Uint32List? _cachedGear;

  static Uint32List get gearTable {
    final existing = _cachedGear;
    if (existing != null) return existing;
    final table = Uint32List(256);
    final digest = SHA256Digest();
    final out = Uint8List(digest.digestSize);
    for (var block = 0; block < 32; block++) {
      final seed = Uint8List.fromList(utf8.encode('uplink-cdc-gear-v1:$block'));
      digest.reset();
      digest.update(seed, 0, seed.length);
      digest.doFinal(out, 0);
      final view = ByteData.sublistView(out);
      for (var i = 0; i < 8; i++) {
        table[block * 8 + i] = view.getUint32(i * 4, Endian.little);
      }
    }
    _cachedGear = table;
    return table;
  }

  /// Returns the next chunk length in `buf[pos .. pos + avail)`.
  int nextLength(Uint8List buf, int pos, int avail) {
    if (avail <= minChunk) return avail;
    final lim = min(avail, maxChunk);
    final normal = min(lim, _avgChunk);
    var h = 0;
    var i = minChunk - 32;
    for (; i < minChunk - 1; i++) {
      h = (((h << 1) & 0xffffffff) + _gear[buf[pos + i]]) & 0xffffffff;
    }
    for (; i < normal; i++) {
      h = (((h << 1) & 0xffffffff) + _gear[buf[pos + i]]) & 0xffffffff;
      if ((h & _maskS) == 0) return i + 1;
    }
    for (; i < lim; i++) {
      h = (((h << 1) & 0xffffffff) + _gear[buf[pos + i]]) & 0xffffffff;
      if ((h & _maskL) == 0) return i + 1;
    }
    return lim;
  }
}

/// Outcome of attempting an incremental update download.
class IncrementalOutcome {
  const IncrementalOutcome._({
    required this.usedIncremental,
    this.reusedBytes = 0,
    this.downloadedBytes = 0,
    this.rangesFetched = 0,
    this.fallbackReason,
    this.retryWithoutRanges = false,
  });

  const IncrementalOutcome.completed({
    required int reusedBytes,
    required int downloadedBytes,
    required int rangesFetched,
  }) : this._(
          usedIncremental: true,
          reusedBytes: reusedBytes,
          downloadedBytes: downloadedBytes,
          rangesFetched: rangesFetched,
        );

  const IncrementalOutcome.fallback(String reason, {bool retryWithoutRanges = false})
      : this._(usedIncremental: false, fallbackReason: reason, retryWithoutRanges: retryWithoutRanges);

  final bool usedIncremental;
  final int reusedBytes;
  final int downloadedBytes;
  final int rangesFetched;
  final String? fallbackReason;
  final bool retryWithoutRanges;
}

/// Merges unfilled chunks into contiguous HTTP byte ranges, coalescing small matched gaps
/// up to [gapMergeBytes] and splitting long spans into at most [maxRangeBytes] blocks.
List<ByteRange> planMissingRanges(
  List<ChunkEntry> chunks,
  List<bool> filled, {
  int gapMergeBytes = 32768,
  int maxRangeBytes = 4 << 20,
}) {
  final merged = <ByteRange>[];
  for (var i = 0; i < chunks.length; i++) {
    if (filled[i]) continue;
    final start = chunks[i].offset;
    final end = start + chunks[i].length - 1;
    if (merged.isNotEmpty && start - (merged.last.end + 1) <= gapMergeBytes) {
      merged[merged.length - 1] = ByteRange(merged.last.start, end);
    } else {
      merged.add(ByteRange(start, end));
    }
  }
  final split = <ByteRange>[];
  for (final r in merged) {
    var cursor = r.start;
    while (cursor <= r.end) {
      final blockEnd = min(cursor + maxRangeBytes - 1, r.end);
      split.add(ByteRange(cursor, blockEnd));
      cursor = blockEnd + 1;
    }
  }
  return split;
}

const _requestTimeout = Duration(seconds: 20);
const _readTimeout = Duration(seconds: 60);
const _maxBaseSize = 500 << 20;

/// Attempts to assemble the target artifact at [outFile] by reusing matching chunks from
/// [baseFiles] and fetching only missing byte ranges from [artifactUrl].
///
/// Returns [IncrementalOutcome.fallback] on any recoverable issue (missing/corrupt chunk map,
/// no reusable base bytes, server rejecting Range requests, or final SHA-256 mismatch) so the
/// caller can fall back seamlessly to a full download.
Future<IncrementalOutcome> downloadIncrementalUpdate({
  required HttpClient client,
  required Uri artifactUrl,
  required int bytes,
  required String sha256,
  required ChunkMapRef chunks,
  required List<File> baseFiles,
  required File outFile,
  required void Function(int) onProgress,
  int gapMergeBytes = 32768,
  double minReuseRatio = 0.05,
}) async {
  final targetSha = sha256.toLowerCase();
  if (baseFiles.isEmpty) {
    return const IncrementalOutcome.fallback('no local base package');
  }

  final UpdateChunkMap map;
  final Uint8List mapBytes;
  try {
    mapBytes = await _fetchChunkMap(client, chunks);
    map = UpdateChunkMap.parse(mapBytes, expectedSize: bytes, expectedSha256: targetSha);
  } catch (e) {
    return IncrementalOutcome.fallback('chunk map unavailable: $e');
  }

  final flags = await stageUpdate([outFile.path, for (final base in baseFiles) base.path], mapBytes, map.chunks.length);
  final out = await outFile.open(mode: flags == null ? FileMode.writeOnly : FileMode.writeOnlyAppend);
  var outClosed = false;
  var attemptedRanges = false;
  IncrementalOutcome fallback(String reason) => IncrementalOutcome.fallback(reason, retryWithoutRanges: attemptedRanges);
  try {
    final filled = flags == null
        ? await _stagePortable(map, baseFiles, out)
        : [for (final flag in flags) flag == 1];
    final ranges = planMissingRanges(map.chunks, filled, gapMergeBytes: gapMergeBytes);
    final plannedDownload = ranges.fold<int>(0, (sum, r) => sum + r.length);
    final netReused = bytes - plannedDownload;
    if (netReused <= 0 || (bytes >= 256 * 1024 && netReused < (bytes * minReuseRatio).floor())) {
      return IncrementalOutcome.fallback('insufficient net reuse after range coalescing ($netReused/$bytes bytes)');
    }

    var got = netReused;
    onProgress(got);

    // Pass 2: fetch only missing byte ranges with strict 206 Partial Content verification.
    if (ranges.isNotEmpty) {
      Future<HttpClientResponse> getRange(int start, int end, String? validator) async {
        final request = await client.getUrl(artifactUrl).timeout(_requestTimeout);
        request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
        if (validator != null) request.headers.set(HttpHeaders.ifRangeHeader, validator);
        return request.close().timeout(_requestTimeout);
      }

      attemptedRanges = true;
      final firstRange = ranges.first;
      final firstResp = await getRange(firstRange.start, firstRange.end, null);
      if (firstResp.statusCode != HttpStatus.partialContent ||
          firstResp.headers.value(HttpHeaders.contentRangeHeader) != 'bytes ${firstRange.start}-${firstRange.end}/$bytes') {
        await firstResp.listen(null).cancel();
        return fallback('server refused byte range (${firstResp.statusCode})');
      }
      final etag = firstResp.headers.value(HttpHeaders.etagHeader);
      final validator = etag != null && etag.startsWith('"') ? etag : null;

      var pending = Future<void>.value();
      Future<void> writeAt(int offset, List<int> chunk) {
        pending = pending.then((_) async {
          await out.setPosition(offset);
          await out.writeFrom(chunk);
        });
        return pending;
      }

      Future<void> fetchOne(int index) async {
        final range = ranges[index];
        var offset = range.start;
        for (var attempt = 0; offset <= range.end; attempt++) {
          try {
            final response = index == 0 && attempt == 0
                ? firstResp
                : await getRange(offset, range.end, validator);
            if (response.statusCode != HttpStatus.partialContent ||
                response.headers.value(HttpHeaders.contentRangeHeader) != 'bytes $offset-${range.end}/$bytes') {
              await response.listen(null).cancel();
              throw const UpdateProblem('The server returned the wrong part of the update');
            }
            await for (final chunk in response.timeout(_readTimeout)) {
              if (offset + chunk.length > range.end + 1) {
                throw const UpdateProblem('The download range is too large');
              }
              await writeAt(offset, chunk);
              offset += chunk.length;
              got += chunk.length;
              onProgress(got);
            }
            if (offset <= range.end) {
              throw const HttpException('The download range stopped short');
            }
          } catch (e) {
            final interrupted = e is HttpException || e is SocketException || e is TimeoutException;
            if (!interrupted || attempt != 0 || offset > range.end) rethrow;
          }
        }
      }

      var next = 0;
      Future<void> worker() async {
        try {
          while (next < ranges.length) {
            final index = next++;
            await fetchOne(index);
          }
        } catch (_) {
          client.close(force: true);
          rethrow;
        }
      }

      final workerCount = min(4, ranges.length);
      await Future.wait(List.generate(workerCount, (_) => worker()));
      await pending;
    }

    // Ensure final file length and verify full cryptographic digest before returning success.
    await out.flush();
    await out.close();
    outClosed = true;

    if (!outFile.existsSync() || outFile.lengthSync() != bytes) {
      return fallback('assembled file size mismatch');
    }
    final actualSha = await updateFileSha256(outFile);
    if (actualSha != targetSha) {
      return fallback('assembled file SHA-256 mismatch');
    }

    return IncrementalOutcome.completed(
      reusedBytes: netReused,
      downloadedBytes: plannedDownload,
      rangesFetched: ranges.length,
    );
  } catch (e) {
    return fallback('incremental transfer failed: $e');
  } finally {
    if (!outClosed) {
      try {
        await out.close();
      } catch (_) {}
    }
  }
}

Future<List<bool>> _stagePortable(UpdateChunkMap map, List<File> baseFiles, RandomAccessFile out) async {
  // Build reverse lookup: chunk sha256 -> target chunk indices.
  final wanted = <String, List<int>>{};
  final wantedLengths = <int>{};
  for (var i = 0; i < map.chunks.length; i++) {
    final c = map.chunks[i];
    (wanted[c.sha256Hex] ??= <int>[]).add(i);
    wantedLengths.add(c.length);
  }
  final filled = List<bool>.filled(map.chunks.length, false);
  final cdc = FastCdc32(minChunk: map.minChunk, avgBits: map.avgBits, maxChunk: map.maxChunk);

  // Pass 1: stream each local base file once in bounded memory and copy matched chunks.
  final scanBuf = Uint8List(map.maxChunk * 2);
  for (final base in baseFiles) {
    if (wanted.isEmpty) break;
    if (!base.existsSync()) continue;
    final baseSize = base.lengthSync();
    if (baseSize <= 0 || baseSize > _maxBaseSize) continue;
    RandomAccessFile? raf;
    try {
      raf = await base.open(mode: FileMode.read);
      var bufLen = 0;
      var pos = 0;
      var fileOff = 0;
      while (wanted.isNotEmpty) {
        if (bufLen - pos < map.maxChunk && fileOff < baseSize) {
          if (pos > 0) {
            scanBuf.setRange(0, bufLen - pos, scanBuf, pos);
            bufLen -= pos;
            pos = 0;
          }
          while (bufLen < map.maxChunk && fileOff < baseSize) {
            final n = await raf.readInto(scanBuf, bufLen, scanBuf.length);
            if (n <= 0) break;
            bufLen += n;
            fileOff += n;
          }
        }
        final avail = bufLen - pos;
        if (avail == 0) break;
        final len = cdc.nextLength(scanBuf, pos, avail);
        if (wantedLengths.contains(len)) {
          final slice = Uint8List.sublistView(scanBuf, pos, pos + len);
          final key = _sha256Bytes(slice);
          final indices = wanted.remove(key);
          if (indices != null) {
            for (final idx in indices) {
              final entry = map.chunks[idx];
              if (entry.length != len || filled[idx]) continue;
              await out.setPosition(entry.offset);
              await out.writeFrom(slice);
              filled[idx] = true;
            }
          }
        }
        pos += len;
      }
    } catch (_) {
      // Ignore an unreadable/corrupt local candidate and continue with any remaining bases.
    } finally {
      await raf?.close();
    }
  }
  return filled;
}

Future<Uint8List> _fetchChunkMap(HttpClient client, ChunkMapRef ref) async {
  final request = await client.getUrl(ref.url).timeout(_requestTimeout);
  request.followRedirects = false;
  final response = await request.close().timeout(_requestTimeout);
  if (response.statusCode != HttpStatus.ok) {
    await response.listen(null).cancel();
    throw UpdateProblem('Chunk map answered ${response.statusCode}');
  }
  final out = BytesBuilder(copy: false);
  await for (final chunk in response.timeout(_readTimeout)) {
    out.add(chunk);
    if (out.length > ref.bytes || out.length > UpdateChunkMap.maxMapBytes) {
      throw const UpdateProblem('Chunk map larger than declared');
    }
  }
  final bytes = out.takeBytes();
  if (bytes.length != ref.bytes) {
    throw const UpdateProblem('Chunk map stopped short');
  }
  if (_sha256Bytes(bytes) != ref.sha256) {
    throw const UpdateProblem('Chunk map SHA-256 mismatch');
  }
  return bytes;
}

String _sha256Bytes(Uint8List bytes) {
  final digest = SHA256Digest();
  final out = Uint8List(digest.digestSize);
  digest.update(bytes, 0, bytes.length);
  digest.doFinal(out, 0);
  return _hexOf(out, 0, out.length);
}

Future<String> updateFileSha256(File file) async {
  final native = await nativeUpdateDigest(file.path);
  if (native != null) return native;
  final digest = SHA256Digest();
  final out = Uint8List(digest.digestSize);
  await for (final chunk in file.openRead()) {
    final b = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
    digest.update(b, 0, b.length);
  }
  digest.doFinal(out, 0);
  return _hexOf(out, 0, out.length);
}

const _hexChars = '0123456789abcdef';

String _hexOf(Uint8List bytes, int offset, int length) {
  final chars = List<int>.filled(length * 2, 0);
  for (var i = 0; i < length; i++) {
    final b = bytes[offset + i];
    chars[i * 2] = _hexChars.codeUnitAt(b >> 4);
    chars[i * 2 + 1] = _hexChars.codeUnitAt(b & 0x0f);
  }
  return String.fromCharCodes(chars);
}

void _writeHex(Uint8List target, int offset, String hex) {
  if (hex.length != 64) throw FormatException('Expected 64 hex chars, got ${hex.length}');
  for (var i = 0; i < 32; i++) {
    target[offset + i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
}
