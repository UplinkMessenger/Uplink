/// How the apps a team works in are asked (lib/work/readers): one request at a time to a host that is fixed here or
/// held to the app's own name, and every way it can go wrong as a [WorkTrouble].
///
/// What sends a request is given ([WorkSend]), so a reader is tried without a network.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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
    if (had != null && DateTime.now().isBefore(had.until)) return had.answer;
    if (memo.length >= 40) memo.remove(memo.keys.first);
    final answer = read();
    memo[what] = (until: DateTime.now().add(const Duration(minutes: 10)), answer: answer);
    answer.then((_) {}, onError: (_) {
      memo.remove(what);
    });
    return answer;
  }

  /// An app that asks to be left alone for this long or less is asked once more; for longer, the card says it is busy.
  static const patience = Duration(seconds: 4);

  WorkAsk at(String host) => WorkAsk(_send, host, headers)..memo = memo;

  /// The answer to one request, read. [path] is under [host], its parts already held to the letters an app uses.
  Future<Object?> ask(String method, String path, {Map<String, String>? query, Object? body}) async {
    final url = Uri.https(host, path, query);
    final out = {...headers, 'Accept': 'application/json', if (body != null) 'Content-Type': 'application/json'};
    final text = body == null ? null : jsonEncode(body);
    for (var tried = 0;; tried++) {
      final WorkAnswer r;
      try {
        r = await _send(method, url, out, text).timeout(const Duration(seconds: 20));
      } on WorkError {
        rethrow;
      } catch (_) {
        throw const WorkError(WorkTrouble.offline);
      }
      switch (r.status) {
        case >= 200 && < 300:
          if (r.body.trim().isEmpty) return null;
          try {
            return jsonDecode(r.body);
          } catch (_) {
            throw const WorkError(WorkTrouble.odd);
          }
        case 401:
          throw const WorkError(WorkTrouble.signedOut);
        case 403:
          throw WorkError(method == 'GET' ? WorkTrouble.hidden : WorkTrouble.readOnly);
        case 400 || 404 || 410 || 422:
          throw const WorkError(WorkTrouble.hidden);
        case 429 || 503 || 529:
          final wait = r.wait ?? const Duration(seconds: 1);
          if (tried > 0 || wait > patience) throw const WorkError(WorkTrouble.busy);
          await Future<void>.delayed(wait);
        case >= 500:
          throw const WorkError(WorkTrouble.offline);
        default:
          throw const WorkError(WorkTrouble.odd);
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
    final answer = await map('POST', path, body: {'query': words, 'variables': variables});
    if (answer['errors'] case final List errors when errors.isNotEmpty) {
      final said = [
        for (final e in errors)
          if (e is Map) '${(e['extensions'] as Map?)?['code'] ?? (e['extensions'] as Map?)?['errorCode'] ?? ''} ${(e['extensions'] as Map?)?['type'] ?? ''} ${e['message'] ?? ''}',
      ].join(' ').toLowerCase();
      if (said.contains('ratelimited') || said.contains('rate limit')) throw const WorkError(WorkTrouble.busy);
      if (said.contains('authentication') || said.contains('unauthenticated')) throw const WorkError(WorkTrouble.signedOut);
      if (said.contains('forbidden') || said.contains('unauthorized')) throw WorkError(words.trimLeft().startsWith('mutation') ? WorkTrouble.readOnly : WorkTrouble.hidden);
      throw const WorkError(WorkTrouble.hidden);
    }
    if (answer['data'] case final Map<String, Object?> data) return data;
    throw const WorkError(WorkTrouble.odd);
  }
}

/// Lets a few through at a time: a chat with thirty cards on the screen asks an app three things at once, not thirty.
class WorkTurns {
  WorkTurns(this.most);
  final int most;
  int _on = 0;
  final _waiting = <Completer<void>>[];

  Future<T> run<T>(Future<T> Function() what) async {
    if (_on >= most) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    } else {
      _on++;
    }
    try {
      return await what();
    } finally {
      // Its place goes straight to whoever waits longest.
      _waiting.isEmpty ? _on-- : _waiting.removeAt(0).complete();
    }
  }
}

/// The network's own way. Nothing of the person or of this app's use is in a request but the account's token.
Future<WorkAnswer> workHttp(String method, Uri url, Map<String, String> headers, String? body) async {
  const most = 4 << 20, timeout = Duration(seconds: 15);
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final req = await client.openUrl(method, url).timeout(timeout);
    // A token goes to the host it was made for and to no other, so nothing is followed elsewhere.
    req.followRedirects = false;
    req.headers.set('User-Agent', 'Uplink');
    headers.forEach(req.headers.set);
    if (body != null) {
      final bytes = utf8.encode(body);
      req.contentLength = bytes.length;
      req.add(bytes);
    }
    final res = await req.close().timeout(timeout);
    final read = BytesBuilder(copy: false);
    await for (final piece in res.timeout(timeout)) {
      if (read.length + piece.length > most) throw const WorkError(WorkTrouble.odd);
      read.add(piece);
    }
    final after = int.tryParse(res.headers.value('retry-after') ?? '');
    return (status: res.statusCode, body: utf8.decode(read.takeBytes(), allowMalformed: true), wait: after == null ? null : Duration(seconds: after));
  } on WorkError {
    rethrow;
  } catch (_) {
    throw const WorkError(WorkTrouble.offline);
  } finally {
    client.close(force: true);
  }
}

// --- reading an answer --------------------------------------------------------------------------------------------------

/// A few words of an answer: one line, and no longer than a card has room for.
String workWords(Object? v, {int most = 300}) {
  if (v is! String) return '';
  final s = (v.length > most * 3 ? v.substring(0, most * 3) : v).replaceAll(RegExp(r'\s+'), ' ').trim();
  return s.length > most ? '${s.substring(0, most - 1).trimRight()}…' : s;
}

Map<String, Object?> workMap(Object? v) => v is Map ? v.cast<String, Object?>() : const {};
List<Object?> workList(Object? v) => v is List ? v : const [];

/// A time as an app writes it: in words, or in milliseconds.
DateTime? workTime(Object? v) => switch (v) {
      final String s => DateTime.tryParse(s)?.toLocal(),
      final num n when n > 0 => DateTime.fromMillisecondsSinceEpoch(n.toInt()),
      _ => null,
    };

/// An address of an answer that may be opened: https, and with no name or password in it.
String workUrl(Object? v) {
  final u = v is String ? Uri.tryParse(v.trim()) : null;
  return u != null && u.scheme == 'https' && u.host.isNotEmpty && u.userInfo.isEmpty ? (v as String).trim() : '';
}

/// How long something took, in the two largest parts: "41 s", "6 min", "1 h 5 min".
String workSpan(Duration d) {
  if (d.inSeconds < 60) return '{n} s'.tf({'n': d.inSeconds < 1 ? 1 : d.inSeconds});
  if (d.inMinutes < 60) return '{n} min'.tf({'n': d.inMinutes});
  final left = d.inMinutes % 60, hours = '{n} h'.tf({'n': d.inHours});
  return left == 0 ? hours : '$hours ${'{n} min'.tf({'n': left})}';
}
