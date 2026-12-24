// Signs in to GitHub, on one or more accounts, and reads what a link's preview shows. Private links need a sign-in.
// The card is lib/ui/inbox/github_card.dart and the accounts page is lib/ui/inbox/github_settings.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../sms.dart';
import 'link.dart';

typedef GitHubResponse = ({int status, Map data});
typedef GitHubSend = Future<GitHubResponse> Function(Uri uri, String? token, Map<String, String>? form);
typedef _Account = ({int id, String login, String token, String? refreshToken});

/// A link's card, from when it is asked for until it is asked for again.
class _Card {
  _Card(this.until, this.shown);

  /// Three minutes after it was asked for, or after its repository was where that came first.
  DateTime until;

  /// What it came to; until it has, what the one it takes the place of came to. Null where nothing is known, or it
  /// could not be read.
  GitHubPreview? shown;
  late final Future<GitHubPreview> result;
}

enum GitHubProblem {
  refused('GitHub couldn’t verify this account. Try signing in again.'),
  missing('Repository or item unavailable. Check your GitHub accounts and access.'),
  limited('GitHub request limit reached. Try again later.'),
  offline('Couldn’t load GitHub. Try again.'),
  storage('Couldn’t access the device vault. Try again.'),
  expired('The sign-in code expired. Start again.'),
  denied('GitHub sign-in was declined.'),
  cancelled('Sign-in cancelled.');

  const GitHubProblem(this.message);
  final String message;
}

/// One set of credentials per Uplink account on this device. Only the vault
/// sees the serialized list. Neither plugin preferences nor messages hold it.
class GitHub extends ChangeNotifier {
  // Public identifier of github.com/apps/uplink-link-previews. Device
  // authorization and renewal never require a client secret in the app.
  static const _uplinkClient = 'Iv23liB8tBnY1fzFQMh7';

  GitHub({
    required Future<String?> Function() read,
    required Future<void> Function(String) write,
    GitHubSend? send,
    this.clientId = const String.fromEnvironment('UPLINK_GITHUB_CLIENT_ID', defaultValue: _uplinkClient),
  }) : _read = read,
       _write = write,
       _send = send ?? _http;

  final Future<String?> Function() _read;
  final Future<void> Function(String) _write;
  final String clientId;
  String? get installationUrl {
    final slug = clientId == _uplinkClient ? 'uplink-link-previews' : const String.fromEnvironment('UPLINK_GITHUB_APP_SLUG');
    return slug.isEmpty ? null : 'https://github.com/apps/$slug/installations/new';
  }

  final GitHubSend _send;
  static String _scope = '';
  static GitHub? _current;

  static String vaultKey(String address) => 'github_accounts_${address.isEmpty ? 'local' : address.toLowerCase()}';

  static GitHub forUser(String address) {
    final name = vaultKey(address);
    if (_scope != name) {
      _current?._reset();
      _scope = name;
      _current = GitHub(read: () => Sms.instance.secretRead(name), write: (value) => Sms.instance.secretKeep(name, value));
    }
    return _current!;
  }

  static Future<void> leave(String address) async {
    if (_scope != vaultKey(address)) return;
    final old = _current!;
    _scope = '';
    _current = null;
    old._reset();
    try {
      await old._saving;
    } catch (_) {
      // The caller still needs to delete any previously saved credentials.
    }
  }

  final _accounts = <_Account>[];
  final _renewals = <_Account, Future<_Account?>>{};
  final _invalid = <int>{};
  final _cards = <String, _Card>{};

  /// The repositories links go into, as each account sees them (null: with none), so that ten links into one ask for it
  /// once: shared while it is asked for, and kept like the cards where it could be read. Never where it could not:
  /// access given or a limit lifted since is to show at once.
  final _repos = <(String, int?), ({DateTime until, Future<GitHubResponse> answer})>{};
  static const _keep = Duration(minutes: 3);

  /// What time it is, moved on by a test (test/ui/chat/perf_audit6_cards_test.dart).
  @visibleForTesting
  DateTime Function() now = DateTime.now;

  int _version = 0;
  int get version => _version;
  bool _closed = false;
  bool get active => !_closed;
  Future<void>? _loading, _saving;
  List<({int id, String login, bool expired})> get accounts => [
    for (final a in _accounts) (id: a.id, login: a.login, expired: _invalid.contains(a.id)),
  ];

  void _reset() {
    _closed = true;
    _accounts.clear();
    _cards.clear();
    _repos.clear();
    _version++;
    // A different Uplink account can first be observed during a widget build.
    scheduleMicrotask(notifyListeners);
  }

  void _invalidate() {
    _version++;
    _cards.clear();
    _repos.clear();
    notifyListeners();
  }

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final data = await _read();
      if (data == null || data.isEmpty || _closed) return;
      final saved = jsonDecode(data) as List;
      _accounts.addAll([
        for (final a in saved)
          (id: a['id'] as int, login: a['login'] as String, token: a['token'] as String, refreshToken: a['refreshToken'] as String?),
      ]);
    } catch (_) {
      _loading = null;
      throw GitHubProblem.storage;
    }
  }

  // Serialize account changes so two open settings pages can't overwrite
  // one another or restore a removed token with a late vault write.
  Future<void> _save(int id, _Account? account, bool Function() current, {bool rotating = false}) async {
    await load();
    while (_saving != null) {
      await _saving;
    }
    if (_closed || !current()) throw GitHubProblem.cancelled;
    final next = rotating ? [for (final a in _accounts) a.id == id ? account! : a] : [?account, ..._accounts.where((a) => a.id != id)];
    final data = next.isEmpty
        ? ''
        : jsonEncode([
            for (final a in next) {'id': a.id, 'login': a.login, 'token': a.token, 'refreshToken': ?a.refreshToken},
          ]);
    try {
      await (_saving = _write(data));
    } catch (_) {
      throw GitHubProblem.storage;
    } finally {
      _saving = null;
    }
    if (_closed) throw GitHubProblem.cancelled;
    _accounts
      ..clear()
      ..addAll(next);
    _invalid.remove(id);
    if (!rotating) _invalidate();
  }

  Future<void> disconnect(int id) => _save(id, null, () => true);

  /// The authenticated user's stable id handles renames and reauthorization.
  Future<String> connect(String token, {required bool Function() current, String? refreshToken}) async {
    if (!current() || _closed) throw GitHubProblem.cancelled;
    final value = token.trim();
    if (!RegExp(r'^[A-Za-z0-9_]{10,512}$').hasMatch(value)) throw GitHubProblem.refused;
    final res = await _request('/user', value);
    if (res.status == 429) throw GitHubProblem.limited;
    if (res.status != 200) throw GitHubProblem.refused;
    final id = res.data['id'], login = res.data['login'];
    if (id is! int || login is! String || login.isEmpty) throw GitHubProblem.refused;
    await _save(id, (id: id, login: login, token: value, refreshToken: refreshToken), current);
    return login;
  }

  /// GitHub App device authorization uses a public client ID only. Permissions
  /// come from the app installation. Never request the broad OAuth repo scope.
  Future<String> signIn({required FutureOr<void> Function(String) showCode, required bool Function() current}) async {
    void check() {
      if (_closed || !current()) throw GitHubProblem.cancelled;
    }

    check();
    if (clientId.isEmpty) throw GitHubProblem.refused;
    final start = await _post('/login/device/code', {'client_id': clientId});
    final code = start['device_code'], user = start['user_code'];
    if (code is! String || user is! String) throw GitHubProblem.offline;
    final expires = DateTime.now().add(Duration(seconds: start['expires_in'] as int? ?? 900));
    int interval = start['interval'] as int? ?? 5;
    check();
    await showCode(user);
    check();
    while (true) {
      await Future<void>.delayed(Duration(seconds: interval < 1 ? 5 : interval));
      check();
      if (!DateTime.now().isBefore(expires)) throw GitHubProblem.expired;
      final result = await _post('/login/oauth/access_token', {
        'client_id': clientId,
        'device_code': code,
        'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
      });
      check();
      if (result['access_token'] case String token) {
        return connect(token, current: current, refreshToken: result['refresh_token'] as String?);
      }
      switch (result['error']) {
        case 'authorization_pending':
          continue;
        case 'slow_down':
          interval += 5;
        case 'expired_token':
          throw GitHubProblem.expired;
        case 'access_denied':
          throw GitHubProblem.denied;
        default:
          throw GitHubProblem.offline;
      }
    }
  }

  Future<Map> _post(String path, Map<String, String> form) async {
    final response = await _send(Uri.https('github.com', path), null, form);
    if (response.status != 200) throw GitHubProblem.offline;
    return response.data;
  }

  Future<GitHubResponse> _request(String path, String? token, [GitHubSend? send]) =>
      (send ?? _send)(Uri.https('api.github.com', path), token, null);

  Future<_Account?> _renew(_Account account) async {
    final result = await _post('/login/oauth/access_token', {
      'client_id': clientId,
      'grant_type': 'refresh_token',
      'refresh_token': account.refreshToken!,
    });
    if (result['error'] == 'bad_refresh_token' || result['error'] == 'invalid_grant') return null;
    final token = result['access_token'], refresh = result['refresh_token'];
    if (token is! String || refresh is! String || token.isEmpty || refresh.isEmpty) throw GitHubProblem.offline;
    final next = (id: account.id, login: account.login, token: token, refreshToken: refresh);
    // A late renewal must never restore a signed-out or reconnected account.
    await _save(account.id, next, () => _accounts.contains(account), rotating: true);
    return next;
  }

  Future<GitHubResponse> _readAs(String path, _Account? account, GitHubSend send) async {
    if (account == null) return _request(path, null, send);
    _Account current() => _accounts.firstWhere((a) => a.id == account.id, orElse: () => throw GitHubProblem.cancelled);
    final used = current();
    final response = await _request(path, used.token, send);
    if (response.status != 401 || used.refreshToken == null || clientId.isEmpty) return response;
    // Several visible cards can encounter the same expired credential. A
    // refresh token is single-use, so share the exchange and retry only once.
    final latest = current();
    final renewed = latest != used
        ? latest
        : await _renewals.putIfAbsent(
            used,
            () => _renew(used).whenComplete(() {
              _renewals.remove(used);
            }),
          );
    if (renewed == null) return response;
    return _request(path, renewed.token, send);
  }

  /// [link]'s repository as [account] sees it, for [card].
  Future<GitHubResponse> _repository(GitHubLink link, _Account? account, _Card card, GitHubSend send) async {
    final key = (link.repoPath.toLowerCase(), account?.id), time = now();
    var repo = _repos[key];
    if (repo == null || !time.isBefore(repo.until)) {
      _repos.removeWhere((_, repo) => !time.isBefore(repo.until));
      if (_repos.length >= 32) _repos.remove(_repos.keys.first);
      repo = _repos[key] = (until: time.add(_keep), answer: _readAs(link.repoPath, account, send));
    }
    if (repo.until.isBefore(card.until)) card.until = repo.until;
    var read = false;
    try {
      final answer = await repo.answer;
      read = answer.status == 200;
      return answer;
    } finally {
      if (!read && identical(_repos[key]?.answer, repo.answer)) _repos.remove(key);
    }
  }

  void forget(GitHubLink link) {
    _cards.remove(link.path.toLowerCase());
    final path = link.repoPath.toLowerCase();
    _repos.removeWhere((key, _) => key.$1 == path);
  }

  /// What [link]'s card last came to, for its first frame, once [preview] has been asked for it.
  GitHubPreview? shown(GitHubLink link) => _cards[link.path.toLowerCase()]?.shown;

  Future<GitHubPreview> preview(GitHubLink link) {
    final key = link.path.toLowerCase();
    final cached = _cards[key];
    if (cached != null && now().isBefore(cached.until)) return cached.result;
    final card = _Card(now().add(_keep), cached?.shown);
    // One client for the card's requests, which go one after the other, so the second goes on the first one's
    // connection. For this card alone: which way out a connection takes (a VPN, Tor) is settled as it is made.
    HttpClient? client;
    // Whether it has one to go on: the request before was answered.
    var kept = false;
    Future<GitHubResponse> once(Uri uri, String? token, Map<String, String>? form) async {
      final was = kept;
      kept = false;
      final answer = await _http(uri, token, form, client ??= HttpClient(), was);
      kept = true;
      return answer;
    }

    card.result = _fetch(link, _version, card, identical(_send, _http) ? once : _send).whenComplete(() => client?.close(force: true));
    card.result.then((preview) {
      card.shown = preview;
    }, onError: (_) {
      card.shown = null;
    });
    _cards.remove(key);
    if (_cards.length >= 96) _cards.remove(_cards.keys.first);
    _cards[key] = card;
    return card.result;
  }

  Future<GitHubPreview> _fetch(GitHubLink link, int version, _Card card, GitHubSend send) async {
    void check() {
      if (version != _version || _closed) throw GitHubProblem.cancelled;
    }

    var problem = GitHubProblem.missing;
    try {
      await load();
    } on GitHubProblem catch (e) {
      // A locked vault must not prevent anonymous public previews.
      problem = e;
    }
    check();
    // A private repo can return 404 for the wrong account. Even an account
    // that reads its metadata might lack access to the linked issue or PR.
    for (final account in <_Account?>[..._accounts, null]) {
      if (account != null && _invalid.contains(account.id)) continue;
      final GitHubResponse repo, item;
      try {
        repo = await _repository(link, account, card, send);
        check();
        item = repo.status == 200 && link.kind != GitHubKind.repository ? await _readAs(link.path, account, send) : repo;
      } on GitHubProblem catch (error) {
        check();
        problem = error;
        continue;
      }
      check();
      switch (item.status) {
        case 200:
          if (repo.data['private'] is! bool || (account == null && repo.data['private'] == true)) {
            throw GitHubProblem.missing;
          }
          return GitHubPreview.read(link, repo.data, item.data);
        case 401:
          if (account != null && _invalid.add(account.id)) {
            // Previously visible private snapshots must disappear, too.
            _invalidate();
            return preview(link);
          }
        case 429:
          problem = GitHubProblem.limited;
        case 403:
        case 404:
        case 410:
        case 422:
          continue;
        default:
          throw GitHubProblem.offline;
      }
    }
    throw problem;
  }

  static Future<GitHubResponse> _http(Uri uri, String? token, Map<String, String>? form, [HttpClient? shared, bool kept = false]) async {
    const timeout = Duration(seconds: 15);
    final client = (shared ?? HttpClient())..connectionTimeout = timeout;
    try {
      final req = await client.openUrl(form == null ? 'GET' : 'POST', uri).timeout(timeout);
      req.followRedirects = false;
      req.headers.set('User-Agent', 'Uplink-GitHub');
      req.headers.set('Accept', form == null ? 'application/vnd.github+json' : 'application/json');
      if (token != null) req.headers.set('Authorization', 'Bearer $token');
      if (form != null) {
        req.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
        req.write(Uri(queryParameters: form).query);
      }
      final response = await req.close().timeout(timeout);
      final limited =
          response.statusCode == 403 &&
          (response.headers.value('x-ratelimit-remaining') == '0' || response.headers.value('retry-after') != null);
      if (response.statusCode != 200) {
        // Read to its end where another request may follow: only then does that one go on this connection.
        if (shared != null) await response.drain<void>().timeout(timeout).catchError((_) {});
        return (status: limited ? 429 : response.statusCode, data: const {});
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        if (bytes.length + chunk.length > 2 << 20) throw GitHubProblem.offline;
        bytes.add(chunk);
      }
      return (status: 200, data: jsonDecode(utf8.decode(bytes.takeBytes())) as Map);
    } on IOException {
      // The connection [kept] from the request before may be closed at the other end just as this one goes out on it.
      // That says nothing of what is asked, so it is asked once more, on a new connection.
      if (kept) return _http(uri, token, form, shared);
      throw GitHubProblem.offline;
    } catch (_) {
      throw GitHubProblem.offline;
    } finally {
      if (shared == null) client.close(force: true);
    }
  }
}
