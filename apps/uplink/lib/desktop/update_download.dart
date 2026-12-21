import 'dart:async';
import 'dart:io';
import 'dart:math' show min;

/// Why an update did not come, in words for the person.
class UpdateProblem implements Exception {
  const UpdateProblem(this.words);
  final String words;

  @override
  String toString() => words;
}

const _blockSize = 4 << 20;
const _requestTimeout = Duration(seconds: 20);
const _readTimeout = Duration(seconds: 60);

/// All desktop platforms use ranges for large updates. The caller owns the
/// client and removes incomplete files. Each host verifies the assembled file.
Future<void> downloadUpdate({
  required HttpClient client,
  required Uri url,
  required int bytes,
  required File file,
  required void Function(int) onProgress,
  bool allowRanges = true,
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

  var got = 0;
  Future<void> writeWhole(HttpClientResponse response) async {
    if (response.statusCode != HttpStatus.ok) {
      await response.listen(null).cancel();
      throw UpdateProblem('${url.host} answered ${response.statusCode} for the download');
    }
    var received = 0;
    final out = await file.open(mode: FileMode.writeOnly);
    try {
      await for (final chunk in response.timeout(_readTimeout)) {
        received += chunk.length;
        if (received > bytes) throw const UpdateProblem('The download is larger than the release says');
        await out.writeFrom(chunk);
        if (received > got) onProgress(received);
      }
    } finally {
      await out.close();
    }
    if (received != bytes) throw const UpdateProblem('The download stopped before it was whole');
  }

  bool matchesRange(HttpClientResponse response, int start, int end) {
    final ranges = response.headers[HttpHeaders.contentRangeHeader];
    return response.statusCode == HttpStatus.partialContent && ranges != null && ranges.length == 1 && ranges.single == 'bytes $start-$end/$bytes';
  }

  if (!allowRanges || bytes < 2 * _blockSize) return writeWhole(await get());
  // Probe before starting parallel workers. A server ignoring Range sends
  // the whole file in this very response, so reuse it.
  final first = await get(start: 0, end: _blockSize - 1);
  if (first.statusCode == HttpStatus.requestedRangeNotSatisfiable ||
      (first.statusCode == HttpStatus.partialContent && !matchesRange(first, 0, _blockSize - 1))) {
    await first.listen(null).cancel();
    return writeWhole(await get());
  }
  if (first.statusCode != HttpStatus.partialContent) return writeWhole(first);

  final etag = first.headers.value(HttpHeaders.etagHeader);
  final validator = etag != null && etag.startsWith('"') ? etag : null;

  // Keep one file handle across platforms. Serialize each seek with its write
  // while all four HTTP streams can keep receiving data independently.
  final out = await file.open(mode: FileMode.writeOnly);
  var pending = Future<void>.value();
  Future<void> writeAt(int offset, List<int> chunk) {
    pending = pending.then((_) async {
      await out.setPosition(offset);
      await out.writeFrom(chunk);
    });
    return pending;
  }

  var rejected = false;
  Future<void> fetchBlock(int start) async {
    final end = min(start + _blockSize, bytes) - 1;
    var offset = start;
    for (var attempt = 0; offset <= end; attempt++) {
      try {
        final response = start == 0 && attempt == 0 ? first : await get(start: offset, end: end, validator: validator);
        if (rejected || !matchesRange(response, offset, end)) {
          rejected = true;
          await response.listen(null).cancel();
          return;
        }
        await for (final chunk in response.timeout(_readTimeout)) {
          if (rejected) return;
          if (offset + chunk.length > end + 1) {
            rejected = true;
            return;
          }
          await writeAt(offset, chunk);
          offset += chunk.length;
          got += chunk.length;
          onProgress(got);
        }
        if (offset <= end) throw const HttpException('The download block stopped short');
      } catch (e) {
        // Retry an interrupted block once, requesting only its missing tail.
        final interrupted = e is HttpException || e is SocketException || e is TimeoutException;
        if (!interrupted) rethrow;
        if (rejected || attempt != 0 || offset > end) {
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
      while (!rejected && next < bytes) {
        final start = next;
        next += _blockSize;
        await fetchBlock(start);
      }
    } catch (_) {
      // Cancel other requests. Future.wait lets pending writes finish.
      client.close(force: true);
      rethrow;
    }
  }

  final count = min(4, (bytes + _blockSize - 1) ~/ _blockSize);
  try {
    await Future.wait(List.generate(count, (_) => worker()));
  } finally {
    await out.close();
  }
  // All writes have settled. Truncate the partial before writing the one
  // plain response, even when the bad range came after a successful probe.
  if (rejected) await writeWhole(await get());
}
