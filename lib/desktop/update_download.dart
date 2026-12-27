import 'dart:async';
import 'dart:io';

import 'package:uplink_core/uplink_core.dart' as core;

/// Why an update did not come, in words for the person.
class UpdateProblem implements Exception {
  const UpdateProblem(this.words);
  final String words;

  @override
  String toString() => words;
}

final _timeouts = core.deskHttp();
final _requestTimeout = Duration(seconds: _timeouts.request);
final _readTimeout = Duration(seconds: _timeouts.read);

/// All desktop platforms use ranges for large updates. The caller owns the
/// client and removes incomplete files. Each host verifies the assembled file.
Future<void> downloadUpdate({
  required HttpClient client,
  required Uri url,
  required int bytes,
  required File file,
  required void Function(int) onProgress,
  bool allowRanges = true,
  core.UpdatePlan? partial,
}) async {
  Future<HttpClientResponse> get({int? start, int? end, String? validator}) async {
    final request = await client.getUrl(url).timeout(_requestTimeout);
    if (start != null) {
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
      if (validator != null) request.headers.set(HttpHeaders.ifRangeHeader, validator);
    }
    return request.close().timeout(_requestTimeout);
  }

  final plan = partial ?? core.updateDownload(bytes, allowRanges);
  if (plan == null) throw const UpdateProblem('The download size is out of bounds');
  var got = plan.reused;
  if (plan.incremental) onProgress(got);
  Future<void> writeWhole(HttpClientResponse response) async {
    if (response.statusCode != HttpStatus.ok) {
      await response.listen(null).cancel();
      throw UpdateProblem('${url.host} answered ${response.statusCode} for the download');
    }
    var received = 0;
    final out = await file.open(mode: FileMode.writeOnly);
    try {
      await for (final chunk in response.timeout(_readTimeout)) {
        final step = core.deskBlock(offset: received, length: chunk.length, limit: bytes, previous: got);
        received += chunk.length;
        if (step == core.DeskBlock.over) throw const UpdateProblem('The download is larger than the release says');
        await out.writeFrom(chunk);
        if (step == core.DeskBlock.report) onProgress(received);
      }
    } finally {
      await out.close();
    }
    if (core.deskBlock(offset: received, length: null, limit: bytes, previous: got) != core.DeskBlock.done) {
      throw const UpdateProblem('The download stopped before it was whole');
    }
  }

  core.UpdateResponse responseTo(HttpClientResponse response, core.UpdateRange interval, {bool first = false}) {
    final headers = response.headers[HttpHeaders.contentRangeHeader];
    return core.updateResponse(
      status: response.statusCode,
      content: headers != null && headers.length == 1 ? headers.single : null,
      interval: interval,
      bytes: bytes,
      first: first,
      incremental: plan.incremental,
    );
  }

  Future<void> startOver() async {
    if (plan.incremental) throw const UpdateProblem('The server returned the wrong part of the update');
    await writeWhole(await get());
  }

  final ranges = plan.ranges;
  if (ranges.isEmpty) {
    if (!plan.incremental) await writeWhole(await get());
    return;
  }

  // Reuse a probe that returned the entire file only for a full download.
  final first = await get(start: ranges.first.start, end: ranges.first.end);
  final answer = responseTo(first, ranges.first, first: true);
  if (answer == core.UpdateResponse.useResponse) return writeWhole(first);
  if (answer != core.UpdateResponse.accept) {
    await first.listen(null).cancel();
    return startOver();
  }

  final validator = core.deskValidator(first.headers.value(HttpHeaders.etagHeader));

  // Keep one file handle across platforms. Serialize each seek with its write
  // while all four HTTP streams can keep receiving data independently.
  final out = await file.open(mode: plan.incremental ? FileMode.writeOnlyAppend : FileMode.writeOnly);
  var pending = Future<void>.value();
  Future<void> writeAt(int offset, List<int> chunk) {
    pending = pending.then((_) async {
      await out.setPosition(offset);
      await out.writeFrom(chunk);
    });
    return pending;
  }

  var rejected = false;
  Future<void> fetchBlock(int index) async {
    final end = ranges[index].end;
    var offset = ranges[index].start;
    for (var attempt = 0; offset <= end; attempt++) {
      try {
        final response = index == 0 && attempt == 0 ? first : await get(start: offset, end: end, validator: validator);
        if (rejected || responseTo(response, (start: offset, end: end)) != core.UpdateResponse.accept) {
          rejected = true;
          await response.listen(null).cancel();
          return;
        }
        await for (final chunk in response.timeout(_readTimeout)) {
          if (rejected) return;
          if (core.deskBlock(offset: offset, length: chunk.length, limit: end + 1, previous: got) == core.DeskBlock.over) {
            rejected = true;
            return;
          }
          await writeAt(offset, chunk);
          offset += chunk.length;
          got += chunk.length;
          onProgress(got);
        }
        if (core.deskBlock(offset: offset, length: null, limit: end + 1, previous: got) != core.DeskBlock.done) {
          throw const HttpException('The download block stopped short');
        }
      } catch (e) {
        // Retry an interrupted block once, requesting only its missing tail.
        final interrupted = e is HttpException || e is SocketException || e is TimeoutException;
        final action = core.updateInterrupted(offset: offset, end: end, attempt: attempt, interrupted: interrupted, rejected: rejected);
        if (action == core.UpdateResponse.fail) rethrow;
        if (action != core.UpdateResponse.retryTail) {
          rejected = true;
          return;
        }
      }
    }
  }

  // Faster connections pick up more of the remaining blocks.
  var next = 0;
  Future<void> worker() async {
    try {
      while (!rejected && next < ranges.length) {
        await fetchBlock(next++);
      }
    } catch (_) {
      // Cancel other requests. Future.wait lets pending writes finish.
      client.close(force: true);
      rethrow;
    }
  }

  try {
    await Future.wait(List.generate(plan.workers, (_) => worker()));
    if (plan.incremental) await out.flush();
  } finally {
    await out.close();
  }
  // All writes have settled. Truncate the partial before writing the one
  // plain response, even when the bad range came after a successful probe.
  if (rejected) await startOver();
}
