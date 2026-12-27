import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';
import '../files/file_digest.dart';
import 'update_download.dart';

/// Resolve references with the platform URI parser before asking the core about the origin.
Uri? updateUrl(Uri feed, String reference) {
  core.UpdateOrigin origin(Uri uri) => (scheme: uri.scheme, host: uri.host, port: uri.port);
  try {
    final url = feed.resolve(reference);
    return core.updateSameOrigin(origin(feed), origin(url)) ? url : null;
  } catch (_) {
    return null;
  }
}

/// Reference to a release artifact's optional content-defined chunk map (`UCMAP01`).
class ChunkMapRef {
  const ChunkMapRef({required this.url, required this.bytes, required this.sha256});

  final Uri url;
  final int bytes;
  final String sha256;

  core.UpdateFile get item => (url: url.toString(), bytes: bytes, sha256: sha256);

  static ChunkMapRef? fromCore(core.UpdateFile? file, Uri feed) {
    if (file == null) return null;
    final resolved = updateUrl(feed, file.url);
    return resolved == null ? null : ChunkMapRef(url: resolved, bytes: file.bytes, sha256: file.sha256);
  }

  /// Invalid optional metadata never prevents a full download.
  static ChunkMapRef? tryParse(Object? raw, Uri feed) {
    try {
      return fromCore(core.updateChunkRef(jsonEncode(raw), false), feed);
    } catch (_) {
      return null;
    }
  }
}

abstract final class UpdateChunkMap {
  static const maxMapBytes = 4 << 20;

  static core.UpdateMapInfo parse(Uint8List raw, {int? expectedSize, String? expectedSha256}) =>
      core.updateMapInfo(raw: raw, expectedSize: expectedSize, expectedSha256: expectedSha256) ??
      (throw const FormatException('Invalid update chunk map'));
}

/// Outcome of attempting an incremental update download.
class IncrementalOutcome {
  const IncrementalOutcome._({
    required this.usedIncremental,
    this.reusedBytes = 0,
    this.downloadedBytes = 0,
    this.fallbackReason,
    this.retryWithoutRanges = false,
  });

  const IncrementalOutcome.completed({
    required int reusedBytes,
    required int downloadedBytes,
  }) : this._(
          usedIncremental: true,
          reusedBytes: reusedBytes,
          downloadedBytes: downloadedBytes,
        );

  const IncrementalOutcome.fallback(String reason, {bool retryWithoutRanges = false})
      : this._(usedIncremental: false, fallbackReason: reason, retryWithoutRanges: retryWithoutRanges);

  final bool usedIncremental;
  final int reusedBytes;
  final int downloadedBytes;
  final String? fallbackReason;
  final bool retryWithoutRanges;
}

const _requestTimeout = Duration(seconds: 20);
const _readTimeout = Duration(seconds: 60);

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

  final Uint8List map;
  try {
    map = await _fetchChunkMap(client, chunks);
  } catch (e) {
    return IncrementalOutcome.fallback('chunk map unavailable: $e');
  }

  final core.UpdatePlan plan;
  try {
    if (outFile.existsSync()) outFile.deleteSync();
    plan = await core.prepareUpdate(
      map: map,
      out: outFile.path,
      bases: [for (final base in baseFiles) base.path],
      bytes: bytes,
      sha256: targetSha,
      gap: gapMergeBytes,
      least: minReuseRatio,
    );
  } catch (e) {
    return IncrementalOutcome.fallback('no pieces reused: $e');
  }
  if (!plan.incremental) {
    return IncrementalOutcome.fallback('insufficient net reuse after range coalescing (${plan.reused}/$bytes bytes)');
  }

  IncrementalOutcome fallback(String reason) => IncrementalOutcome.fallback(reason, retryWithoutRanges: plan.ranges.isNotEmpty);
  try {
    await downloadUpdate(client: client, url: artifactUrl, bytes: bytes, file: outFile, onProgress: onProgress, partial: plan);
    if (!outFile.existsSync() || outFile.lengthSync() != bytes) return fallback('assembled file size mismatch');
    if (await shaOfFile(outFile.path) != targetSha) return fallback('assembled file SHA-256 mismatch');
    return IncrementalOutcome.completed(reusedBytes: plan.reused, downloadedBytes: bytes - plan.reused);
  } catch (e) {
    return fallback('incremental transfer failed: $e');
  }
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
  if (NetCrypto.hex(core.sha256(bytes)) != ref.sha256) {
    throw const UpdateProblem('Chunk map SHA-256 mismatch');
  }
  return bytes;
}
