import 'dart:async';
import 'dart:io';

import 'package:uplink_core/uplink_core.dart' as core;

import 'files_api.dart' show FilesError;
import 'files_http.dart';

/// The app's way to the relay's files routes: dart:io's HttpClient (lib/files/files_http.dart). What it always was,
/// moved out of FilesApi so a browser can put its own `fetch` in its place.
class IoFilesHttp implements FilesHttp {
  IoFilesHttp([HttpClient? client, Duration? idle])
      : idle = idle ?? filesIdle,
        _http = client ?? (HttpClient()..connectionTimeout = Duration(milliseconds: filesPace.connect));
  final HttpClient _http;
  final Duration idle;

  @override
  Future<FilesAnswer> send(String method, Uri url, Map<String, String> headers, List<int>? body) async {
    try {
      final req = await _http.openUrl(method, url);
      req.followRedirects = false;
      headers.forEach(req.headers.set);
      if (body != null) {
        req.contentLength = body.length;
        req.add(body);
      } else if (method != 'GET') {
        req.contentLength = 0;
      }
      final res = await req.close().timeout(filesHeaderWait(body?.length ?? 0, idle), onTimeout: () {
        req.abort();
        throw TimeoutException('Waiting for files response');
      });
      // A connection cut while the answer is read is the relay out of reach too, as it was before the split (the review
      // of web-files, F1): an upload then waits and tries again rather than standing still.
      final timed = res.timeout(idle, onTimeout: (sink) {
        sink.addError(TimeoutException('Waiting for files data'));
        sink.close();
      });
      final incoming = timed.transform<List<int>>(StreamTransformer.fromHandlers(handleError: (e, st, sink) => sink.addError(_offline(e) ?? e, st)));
      return (status: res.statusCode, body: FilesWait.withHeader(incoming, res.headers['retry-after']?.firstOrNull));
    } catch (e) {
      final failure = _offline(e);
      if (failure == null) rethrow;
      throw failure;
    }
  }

  /// A socket failure means the same before headers and in the middle of the body.
  static FilesError? _offline(Object e) => switch (e) {
        SocketException() => FilesError.issue(core.FileIssue.connection, e.osError?.message ?? e.message),
        HttpException() => FilesError.issue(core.FileIssue.connection, e.message),
        TimeoutException() => FilesError.issue(core.FileIssue.timeout),
        HandshakeException() => FilesError.issue(core.FileIssue.secure),
        _ => null,
      };

  @override
  void close({bool force = false}) => _http.close(force: force);
}

/// The way to the relay here: dart:io's.
FilesHttp defaultFilesHttp() => IoFilesHttp();
