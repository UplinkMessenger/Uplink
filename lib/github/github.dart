// Signs in to GitHub, on one or more accounts, and reads what a link's preview shows. Private links need a sign-in.
// The card is lib/ui/work's and the accounts page is lib/ui/inbox/github_settings.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'package:uplink_core/uplink_core.dart' as core;

import '../sms.dart';
import 'link.dart';

typedef GitHubResponse = ({int status, Map data});
typedef GitHubSend = Future<GitHubResponse> Function(Uri uri, String? token, Map<String, String>? form);
typedef _Account = core.WorkGitAccount;

/// A link's card, from when it is asked for until it is asked for again.
class _Card {
  _Card(this.until, this.shown);

  /// Three minutes after it was asked for, or after its repository was where that came first.
  int until;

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
  String? get installationUrl => core.workGitInstall(clientId, const String.fromEnvironment('UPLINK_GITHUB_APP_SLUG'));

  final GitHubSend _send;
  static String _scope = '';
  static GitHub? _current;

  static String vaultKey(String address) => core.workGitKey(address);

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
  final _repos = <(String, int?), ({int until, Future<GitHubResponse> answer})>{};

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
      if (_closed) return;
      final saved = core.workGitLoad(data ?? '');
      if (saved == null) throw GitHubProblem.storage;
      _accounts.addAll(saved);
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
    final next = core.workGitChange(previous: _accounts, id: id, account: account, rotating: rotating);
    try {
      await (_saving = _write(next.data));
    } catch (_) {
      throw GitHubProblem.storage;
    } finally {
      _saving = null;
    }
    if (_closed) throw GitHubProblem.cancelled;
    _accounts
      ..clear()
      ..addAll(next.accounts);
    _invalid.remove(id);
    if (next.invalidate) _invalidate();
  }

  Future<void> disconnect(int id) => _save(id, null, () => true);

  /// The authenticated user's stable id handles renames and reauthorization.
  Future<String> connect(String token, {required bool Function() current, String? refreshToken}) async {
    if (!current() || _closed) throw GitHubProblem.cancelled;
    final value = token.trim();
    if (!core.workToken('github', value)) throw GitHubProblem.refused;
    final res = await _request('/user', value);
    final signIn = core.workGitUser(status: res.status, data: jsonEncode(res.data), token: value, refresh: refreshToken);
    final account = signIn.account ?? (throw GitHubProblem.values.byName(signIn.problem!));
    await _save(account.id, account, current);
    return account.login;
  }

  /// GitHub App device authorization uses a public client ID only. Permissions
  /// come from the app installation. Never request the broad OAuth repo scope.
  Future<String> signIn({required FutureOr<void> Function(String) showCode, required bool Function() current}) async {
    void check() {
      if (_closed || !current()) throw GitHubProblem.cancelled;
    }

    check();
    final start = await _post();
    final login = core.workGitStart(jsonEncode(start), DateTime.now().millisecondsSinceEpoch);
    if (login == null) throw GitHubProblem.offline;
    var interval = login.interval;
    check();
    await showCode(login.user);
    check();
    while (true) {
      await Future<void>.delayed(Duration(seconds: core.workGitWait(interval)));
      check();
      if (core.workGitExpired(DateTime.now().millisecondsSinceEpoch, login.expires)) throw GitHubProblem.expired;
      final result = await _post(code: login.code);
      check();
      final next = core.workGitNext(jsonEncode(result), interval);
      if (next.token case final token?) return connect(token, current: current, refreshToken: next.refreshToken);
      if (next.problem case final problem?) throw GitHubProblem.values.byName(problem);
      interval = next.interval;
    }
  }

  Future<Map> _post({String? code, String? refresh}) async {
    final grant = core.workGitGrant(client: clientId, code: code, refresh: refresh) ?? (throw GitHubProblem.refused);
    final response = await _send(Uri.https('github.com', grant.path), null, (jsonDecode(grant.form) as Map).cast<String, String>());
    if (!_reading(response).keep) throw GitHubProblem.offline;
    return response.data;
  }

  Future<GitHubResponse> _request(String path, String? token, [GitHubSend? send]) =>
      (send ?? _send)(Uri.https('api.github.com', path), token, null);

  core.WorkGitRead _reading(GitHubResponse response, {bool refresh = false, bool repository = false}) =>
      core.workGitRead(status: response.status, retry: false, refresh: refresh, client: clientId, repository: repository);

  Future<_Account?> _renew(_Account account) async {
    final result = await _post(refresh: account.refreshToken!);
    final rotation = core.workGitRenew(account, jsonEncode(result));
    if (rotation.problem case final why?) throw GitHubProblem.values.byName(why);
    final next = rotation.account;
    if (next == null) return null;
    // A late renewal must never restore a signed-out or reconnected account.
    await _save(account.id, next, () => _accounts.contains(account), rotating: true);
    return next;
  }

  Future<GitHubResponse> _readAs(String path, _Account? account, GitHubSend send) async {
    if (account == null) return _request(path, null, send);
    _Account current() => _accounts.firstWhere((a) => a.id == account.id, orElse: () => throw GitHubProblem.cancelled);
    final used = current();
    final response = await _request(path, used.token, send);
    if (!_reading(response, refresh: used.refreshToken != null).renew) return response;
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
    final cached = _repos[key];
    final plan = core.workGitCache(
      repo: true, now: time.microsecondsSinceEpoch, cached: cached?.until,
      times: [for (final r in _repos.values) r.until], parent: card.until,
    );
    final keys = _repos.keys.toList(growable: false);
    for (final i in plan.remove) {
      _repos.remove(keys[i]);
    }
    final repo = plan.reuse ? cached! : (_repos[key] = (until: plan.repoUntil, answer: _readAs(link.repoPath, account, send)));
    card.until = plan.until;
    var read = false;
    try {
      final answer = await repo.answer;
      read = _reading(answer).keep;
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
    if (cached != null && !core.workGitExpired(now().microsecondsSinceEpoch, cached.until)) return cached.result;
    final others = _cards.keys.where((k) => k != key).toList(growable: false);
    final plan = core.workGitCache(
      repo: false, now: now().microsecondsSinceEpoch,
      times: [for (final k in others) _cards[k]!.until],
    );
    for (final i in plan.remove) {
      _cards.remove(others[i]);
    }
    final card = _Card(plan.until, cached?.shown);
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
    final accounts = _accounts.toList(growable: false);
    for (final index in core.workGitAccounts([for (final a in accounts) a.id], _invalid.toList())) {
      final account = index == null ? null : accounts[index];
      final GitHubResponse repo, item;
      try {
        repo = await _repository(link, account, card, send);
        check();
        item = _reading(repo, repository: link.kind == GitHubKind.repository).item ? await _readAs(link.path, account, send) : repo;
      } on GitHubProblem catch (error) {
        check();
        problem = error;
        continue;
      }
      check();
      final visibility = repo.data['private'];
      switch (core.workGitStep(status: item.status, account: account != null, private: visibility is bool ? visibility : null)) {
        case 'show':
          return GitHubPreview.read(link, repo.data, item.data);
        case 'expire':
          if (_invalid.add(account!.id)) {
            _invalidate();
            return preview(link);
          }
        case 'limited':
          problem = GitHubProblem.limited;
        case 'next':
          continue;
        case 'missing':
          throw GitHubProblem.missing;
        default:
          throw GitHubProblem.offline;
      }
    }
    throw problem;
  }

  static Future<GitHubResponse> _http(Uri uri, String? token, Map<String, String>? form, [HttpClient? shared, bool kept = false]) async {
    final plan = core.workGitHttp(form != null, kept);
    final timeout = Duration(milliseconds: plan.timeoutMs);
    final client = (shared ?? HttpClient())..connectionTimeout = timeout;
    try {
      final req = await client.openUrl(plan.method, uri).timeout(timeout);
      req.followRedirects = false;
      req.headers.set('User-Agent', 'Uplink-GitHub');
      req.headers.set('Accept', plan.accept);
      if (token != null) req.headers.set('Authorization', 'Bearer $token');
      if (form != null) {
        req.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
        req.write(Uri(queryParameters: form).query);
      }
      final response = await req.close().timeout(timeout);
      final read = core.workGitRead(status: response.statusCode, left: response.headers['x-ratelimit-remaining']?.firstOrNull,
          retry: response.headers['retry-after'] != null, refresh: false, client: '', repository: false);
      if (!read.keep) {
        // Read to its end where another request may follow: only then does that one go on this connection.
        if (shared != null) await response.drain<void>().timeout(timeout).catchError((_) {});
        return (status: read.status, data: const {});
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        if (bytes.length + chunk.length > plan.most) throw GitHubProblem.offline;
        bytes.add(chunk);
      }
      return (status: 200, data: jsonDecode(utf8.decode(bytes.takeBytes())) as Map);
    } on IOException {
      // The connection [kept] from the request before may be closed at the other end just as this one goes out on it.
      // That says nothing of what is asked, so it is asked once more, on a new connection.
      if (plan.retry) return _http(uri, token, form, shared);
      throw GitHubProblem.offline;
    } catch (_) {
      throw GitHubProblem.offline;
    } finally {
      if (shared == null) client.close(force: true);
    }
  }
}
