import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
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

final _timeouts = core.deskHttp();
final _requestTimeout = Duration(seconds: _timeouts.request);
final _readTimeout = Duration(seconds: _timeouts.read);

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
  int? gapMergeBytes,
  double? minReuseRatio,
}) async {
  final settings = core.deskChunkSettings(bases: baseFiles.length, expected: sha256, gap: gapMergeBytes, least: minReuseRatio);
  if (settings == null) {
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
      sha256: settings.expected,
      gap: settings.gap,
      least: settings.least,
    );
  } catch (e) {
    return IncrementalOutcome.fallback('no pieces reused: $e');
  }
  if (!plan.incremental) {
    return IncrementalOutcome.fallback('insufficient net reuse after range coalescing (${plan.reused}/$bytes bytes)');
  }

  core.DeskAssembled result({int? size, String? digest, String? failure}) => core.deskAssembled((
    expected: settings.expected, bytes: bytes, reused: plan.reused, ranges: plan.ranges.length,
    size: size, digest: digest, failure: failure,
  ));

  core.DeskAssembled outcome;
  try {
    await downloadUpdate(client: client, url: artifactUrl, bytes: bytes, file: outFile, onProgress: onProgress, partial: plan);
    final size = outFile.existsSync() ? outFile.lengthSync() : null;
    outcome = result(size: size);
    if (outcome.hash) outcome = result(size: size, digest: await shaOfFile(outFile.path));
  } catch (e) {
    outcome = result(failure: '$e');
  }
  if (outcome.reason case final reason?) {
    return IncrementalOutcome.fallback(reason, retryWithoutRanges: outcome.retryWithoutRanges);
  }
  return IncrementalOutcome.completed(reusedBytes: plan.reused, downloadedBytes: outcome.downloaded);
}

Future<Uint8List> _fetchChunkMap(HttpClient client, ChunkMapRef ref) async {
  final request = await client.getUrl(ref.url).timeout(_requestTimeout);
  request.followRedirects = false;
  final response = await request.close().timeout(_requestTimeout);
  core.DeskMapRead check(int received, {bool finished = false}) => core.deskMapRead(
    status: response.statusCode, declared: ref.bytes, received: received, finished: finished,
  );
  if (check(0) == core.DeskMapRead.rejected) {
    await response.listen(null).cancel();
    throw UpdateProblem('Chunk map answered ${response.statusCode}');
  }
  final out = BytesBuilder(copy: false);
  await for (final chunk in response.timeout(_readTimeout)) {
    out.add(chunk);
    if (check(out.length) == core.DeskMapRead.tooLong) {
      throw const UpdateProblem('Chunk map larger than declared');
    }
  }
  final bytes = out.takeBytes();
  if (check(bytes.length, finished: true) != core.DeskMapRead.verify) {
    throw const UpdateProblem('Chunk map stopped short');
  }
  if (!core.deskMapDigest(bytes, ref.sha256)) {
    throw const UpdateProblem('Chunk map SHA-256 mismatch');
  }
  return bytes;
}
