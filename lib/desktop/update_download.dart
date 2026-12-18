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

  // Probe with a useful first block. A server ignoring Range sends the whole
  // file in this very response, so don't start three more copies of it.
  final ranged = bytes >= 2 * _blockSize;
  var first = ranged ? await get(start: 0, end: _blockSize - 1) : await get();
  if (ranged && first.statusCode == HttpStatus.requestedRangeNotSatisfiable) {
    await first.listen(null).cancel();
    first = await get();
  }

  var got = 0;
  if (!ranged || first.statusCode != HttpStatus.partialContent) {
    if (first.statusCode != HttpStatus.ok) {
      throw UpdateProblem('${url.host} answered ${first.statusCode} for the download');
    }
    final out = await file.open(mode: FileMode.writeOnly);
    try {
      await for (final chunk in first.timeout(_readTimeout)) {
        got += chunk.length;
        if (got > bytes) throw const UpdateProblem('The download is larger than the release says');
        await out.writeFrom(chunk);
        onProgress(got);
      }
    } finally {
      await out.close();
    }
    if (got != bytes) throw const UpdateProblem('The download stopped before it was whole');
    return;
  }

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

  Future<void> fetchBlock(int start) async {
    final end = min(start + _blockSize, bytes) - 1;
    var offset = start;
    for (var attempt = 0; offset <= end; attempt++) {
      try {
        final response = start == 0 && attempt == 0 ? first : await get(start: offset, end: end, validator: validator);
        if (response.statusCode != HttpStatus.partialContent || response.headers.value(HttpHeaders.contentRangeHeader) != 'bytes $offset-$end/$bytes') {
          throw const UpdateProblem('The server returned the wrong part of the update');
        }
        await for (final chunk in response.timeout(_readTimeout)) {
          if (offset + chunk.length > end + 1) throw const UpdateProblem('The download block is too large');
          await writeAt(offset, chunk);
          offset += chunk.length;
          got += chunk.length;
          onProgress(got);
        }
        if (offset <= end) throw const HttpException('The download block stopped short');
      } catch (e) {
        // Retry an interrupted block once, requesting only its missing tail.
        final interrupted = e is HttpException || e is SocketException || e is TimeoutException;
        if (!interrupted || attempt != 0 || offset > end) rethrow;
      }
    }
  }

  // Faster connections pick up more of the remaining blocks.
  var next = 0;
  Future<void> worker() async {
    try {
      while (next < bytes) {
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
}
