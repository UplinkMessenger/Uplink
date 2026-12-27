/// How the apps a team works in are asked (lib/work/readers): one request at a time to a host that is fixed here or
/// held to the app's own name, and every way it can go wrong as a [WorkTrouble].
///
/// What sends a request is given ([WorkSend]), so a reader is tried without a network.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

import '../l10n/words.dart';

/// What came back. [wait] is how long the app asked to be left alone, where it said.
typedef WorkAnswer = ({int status, String body, Duration? wait});
typedef WorkSend = Future<WorkAnswer> Function(String method, Uri url, Map<String, String> headers, String? body);

enum WorkTrouble {
  /// The token was refused: wrong, run out, or taken away.
  signedOut,

  /// This account sees no such thing.
  hidden,

  /// It can be read and not changed with this account.
  readOnly,

  /// Too many asked at once.
  busy,

  /// The app could not be reached.
  offline,

  /// It answered with something else than it says it does.
  odd,

  /// The device's vault could not be read or written.
  storage,

  /// Whoever asked has gone.
  cancelled,
}

class WorkError implements Exception {
  const WorkError(this.trouble, [this.words = '']);
  final WorkTrouble trouble;

  /// What is said of it, where whoever read it says it better than the trouble alone does (a circle's Notion).
  final String words;

  @override
  String toString() => 'WorkError(${trouble.name})';
}

/// One account's way of asking one app. [host] is where it asks, always over https.
class WorkAsk {
  WorkAsk(this._send, this.host, this.headers);
  final WorkSend _send;
  final String host;
  final Map<String, String> headers;

  /// What an account was told that seldom changes (a database's columns), kept a while so ten rows of one database ask
  /// for them once. One account's own; [Work] gives it and lets it go.
  Map<String, ({DateTime until, Future<Map<String, Object?>> answer})> memo = {};

  Future<Map<String, Object?>> once(String what, Future<Map<String, Object?>> Function() read) {
    final had = memo[what];
    final step = core.workMemo(
      at: DateTime.now().microsecondsSinceEpoch, until: had?.until.microsecondsSinceEpoch,
      size: memo.length, first: memo.keys.firstOrNull,
    );
    if (step.reuse) return had!.answer;
    if (step.discard case final key?) memo.remove(key);
    final answer = read();
    memo[what] = (until: DateTime.fromMicrosecondsSinceEpoch(step.until), answer: answer);
    answer.then((_) {}, onError: (_) {
      if (identical(memo[what]?.answer, answer)) memo.remove(what);
    });
    return answer;
  }

  WorkAsk at(String host) => WorkAsk(_send, host, headers)..memo = memo;

  /// The answer to one request, read. [path] is under [host], its parts already held to the letters an app uses.
  Future<Object?> ask(String method, String path, {Map<String, String>? query, Object? body}) async =>
      jsonDecode(await _request(method, path, query, body == null ? null : jsonEncode(body)));

  /// Only the core chooses the next batch. Futures run concurrently in the
  /// order given, including the optional requests in a page or file preview.
  Future<core.WorkPlan> run(core.WorkTarget target) async {
    core.WorkCursor? cursor;
    var received = <core.WorkReceived>[];
    while (true) {
      final step = core.workRequestPlan(target: target, cursor: cursor, received: received);
      if (step.error case final error?) throw WorkError(WorkTrouble.values.byName(error));
      cursor = step.cursor;
      if (cursor == null) return step;
      received = await Future.wait(step.requests.map(_fetch));
    }
  }

  Future<core.WorkReceived> _fetch(core.WorkFetch request) async {
    try {
      final client = request.host == null ? this : at(request.host!);
      final query = request.query == null ? null : (jsonDecode(request.query!) as Map).cast<String, String>();
      if (request.memo case final key?) {
        final answer = await once(key, () => client.map(request.method, request.path, query: query));
        return (body: jsonEncode(answer), error: null);
      }
      final answer = await client._request(request.method, request.path, query, request.body);
      return (body: answer, error: null);
    } on WorkError catch (e) {
      return (body: '', error: e.trouble.name);
    }
  }

  Future<String> _request(String method, String path, Map<String, String>? query, String? text) async {
    final url = Uri.https(host, path, query);
    final out = {...headers, for (final field in core.workHeaders(text != null)) field.name: field.value};
    for (var tried = 0;; tried++) {
      final WorkAnswer r;
      try {
        r = await _send(method, url, out, text).timeout(Duration(milliseconds: _network.timeout));
      } on WorkError {
        rethrow;
      } catch (_) {
        throw const WorkError(WorkTrouble.offline);
      }
      final result = core.workHttp(method: method, status: r.status, body: r.body, delay: r.wait?.inMilliseconds, retried: tried != 0);
      if (result.error case final failure?) throw WorkError(WorkTrouble.values.byName(failure));
      if (result.wait case final ms?) {
        await Future<void>.delayed(Duration(milliseconds: ms));
      } else {
        return result.body!;
      }
    }
  }

  Future<Map<String, Object?>> map(String method, String path, {Map<String, String>? query, Object? body}) async {
    final answer = await ask(method, path, query: query, body: body);
    if (answer is Map<String, Object?>) return answer;
    throw const WorkError(WorkTrouble.odd);
  }

  /// GraphQL's own way, as Linear and Expo have it: what went wrong is told in the answer, not by its status.
  Future<Map<String, Object?>> graph(String path, String words, [Map<String, Object?> variables = const {}]) async {
    final body = core.workGraphBody(words, jsonEncode(variables));
    final answer = await _request('POST', path, null, body);
    final result = core.workGraph(words, answer);
    if (result.error case final failure?) throw WorkError(WorkTrouble.values.byName(failure));
    return jsonDecode(result.body!) as Map<String, Object?>;
  }
}

/// Lets a few through at a time: a chat with thirty cards on the screen asks an app three things at once, not thirty.
class WorkTurns {
  WorkTurns(this.most);
  final int most;
  core.WorkGate? _gate;
  final _waiting = <int, Completer<void>>{};

  core.WorkPermit _turn(bool finished) {
    final next = core.workPermit(state: _gate, limit: most, finished: finished);
    _gate = next.gate;
    return next;
  }

  Future<T> run<T>(Future<T> Function() what) async {
    if (_turn(false).wait case final ticket?) {
      final turn = _waiting[ticket] = Completer<void>();
      await turn.future;
    }
    try {
      return await what();
    } finally {
      if (_turn(true).wake case final ticket?) _waiting.remove(ticket)!.complete();
    }
  }
}

final _network = core.workNetwork();

/// The network's own way. Nothing of the person or of this app's use is in a request but the account's token.
Future<WorkAnswer> workHttp(String method, Uri url, Map<String, String> headers, String? body) async {
  final timeout = Duration(milliseconds: _network.socket);
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final req = await client.openUrl(method, url).timeout(timeout);
    // A token goes to the host it was made for and to no other, so nothing is followed elsewhere.
    req.followRedirects = false;
    req.headers.set('User-Agent', _network.agent);
    headers.forEach(req.headers.set);
    if (body != null) {
      final bytes = utf8.encode(body);
      req.contentLength = bytes.length;
      req.add(bytes);
    }
    final res = await req.close().timeout(timeout);
    final read = BytesBuilder(copy: false);
    await for (final piece in res.timeout(timeout)) {
      if (read.length + piece.length > _network.maximum) throw const WorkError(WorkTrouble.odd);
      read.add(piece);
    }
    final after = core.workRetrySeconds(res.headers.value('retry-after') ?? '');
    return (status: res.statusCode, body: utf8.decode(read.takeBytes(), allowMalformed: true), wait: after == null ? null : Duration(seconds: after));
  } on WorkError {
    rethrow;
  } catch (_) {
    throw const WorkError(WorkTrouble.offline);
  } finally {
    client.close(force: true);
  }
}

/// The device knows the local zone, including for timestamps without one.
DateTime? workTime(core.WorkMoment? value) {
  if (value == null) return null;
  if (value.millis case final n?) return DateTime.fromMillisecondsSinceEpoch(n);
  return DateTime.tryParse(value.text)?.toLocal();
}

/// Times come from the device's local calendar. The core decides if there is an elapsed interval.
String workElapsedWords(DateTime? from, DateTime? to, {required bool finished}) => switch (core.workElapsed(
  start: from?.microsecondsSinceEpoch, end: to?.microsecondsSinceEpoch, finished: finished,
)) {
  final elapsed? => workSpan(Duration(microseconds: elapsed)),
  _ => '',
};

/// How long something took, in the two largest parts: "41 s", "6 min", "1 h 5 min".
String workSpan(Duration d) {
  final span = core.workDuration(d.inSeconds);
  return [
    if (span.hours > 0) '{n} h'.tf({'n': span.hours}),
    if (span.minutes > 0) '{n} min'.tf({'n': span.minutes}),
    if (span.seconds > 0) '{n} s'.tf({'n': span.seconds}),
  ].join(' ');
}
