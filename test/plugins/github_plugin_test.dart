// The GitHub plugin (lib/plugins/github.dart): link previews, sign-in with several accounts, and settings. Answers are
// canned, so no network is used. docs/app/github-previews.md says how to check it live.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show FontLoader, MethodChannel, PlatformException, SystemChannels, rootBundle;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/github/github.dart';
import 'package:ghost_messaging/github/link.dart';
import 'package:ghost_messaging/kit/settings_kit.dart' show PaneSection, SettingsFinder, SettingsPaneScope;
import 'package:ghost_messaging/plugins/embeds.dart';
import 'package:ghost_messaging/plugins/github.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/chat/composer_box.dart';
import 'package:ghost_messaging/ui/work/work_card.dart';
import 'package:ghost_messaging/ui/work/work_embed.dart';
import 'package:ghost_messaging/ui/work/work_source.dart';
import 'package:ghost_messaging/ui/work/work_watch.dart';
import 'package:ghost_messaging/work/work_link.dart';
import 'package:ghost_messaging/ui/inbox/github_settings.dart';
import 'package:ghost_messaging/ui/inbox/github_suggestion.dart';
import 'package:ghost_messaging/ui/chat/link_cards.dart';
import 'package:ghost_messaging/ui/people/me.dart' show NetworkMark;
import 'package:ghost_messaging/ui/plugins_page/plugin_art.dart' show pluginSymbol;

import '../support/list_harness.dart';

const _url = 'https://github.com/octo/client';
const _work = 'github_pat_work', _home = 'github_pat_home';
const _repo = {
  'private': true,
  'description': 'Desktop client for the team',
  'language': 'Dart',
  'stargazers_count': 24,
  'forks_count': 3,
  'default_branch': 'main',
  'updated_at': '2026-10-05T03:20:00Z',
};
const _pull = {
  'title': 'Keep drafts when switching rooms',
  'body': 'Restore unsent text after navigation.',
  'state': 'closed',
  'merged': true,
  'comments': 2,
  'user': {'login': 'dev'},
  'additions': 17,
  'deletions': 5,
};
const _missing = (status: 404, data: <String, dynamic>{});

class _Fixture {
  String? saved;
  final calls = <(String, String?)>[];
  Future<GitHubResponse> Function(String, String?)? respond;

  GitHub client() => GitHub(
    read: () async => saved,
    write: (value) async => saved = value,
    send: (uri, token, form) async {
      expectSync(uri.origin, 'https://api.github.com');
      expectSync(uri.hasQuery || uri.hasFragment, isFalse);
      expectSync(form, isNull);
      calls.add((uri.path, token));
      if (uri.path == '/user') {
        if (token == _work) return (status: 200, data: {'login': 'work', 'id': 1});
        if (token == _home) return (status: 200, data: {'login': 'home', 'id': 2});
        return (status: 401, data: {});
      }
      if (respond != null) return respond!(uri.path, token);
      if (token != _work) return _missing;
      return (status: 200, data: uri.path.endsWith('/pulls/12') ? _pull : _repo);
    },
  );
}

Finder _key(String name) => find.byKey(ValueKey(name));

/// What a GitHub link is drawn as where the person chose cards (lib/ui/work/work_card.dart), read with [github].
Widget _card(GitHub github, String url) => WorkCard(entry: WorkEntry(WorkLink.parse(url)!, from: GitHubWork(github)));
bool _yes() => true;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')..addFont(rootBundle.load('assets/fonts/InterVariable-latin.ttf'));
    await loader.load();
  });
  setUp(() {
    ListPhone([]).install();
  });

  test('matches only GitHub repositories and builds API paths from validated segments', () {
    for (final url in [
      'https://github.com.evil.com/org/repo',
      'https://github.com@evil.com/org/repo',
      'https://evil.com@github.com/org/repo',
      'https://github.com:8123/org/repo',
      'https://github.com/org',
      'https://github.com/orgs/acme',
      'https://github.com/settings/profile',
      'https://github.com/a/x%2Fy',
      'https://github.com/a/%00',
      'https://github.com/a/%ff',
      'file://github.com/o/r',
    ]) {
      expect(GitHubLink.parse(url), isNull, reason: url);
    }
    expect(GitHubLink.parse('$_url.git')!.path, '/repos/octo/client');
    expect(GitHubLink.parse('$_url/issues/3?token=hidden#anchor')!.path, '/repos/octo/client/issues/3');
    expect(GitHubLink.parse('$_url/pull/12/files')!.path, '/repos/octo/client/pulls/12');
    expect(GitHubLink.parse('$_url/commit/a01b2c3')!.path, '/repos/octo/client/commits/a01b2c3');
    expect(GitHubLink.parse('$_url/blob/main/lib/app.dart#L7')!.path, '/repos/octo/client');
  });

  test('public previews need no token, coalesce lookups and strip query strings', () async {
    final f = _Fixture()..respond = (_, _) async => (status: 200, data: {..._repo, 'private': false});
    final github = f.client();
    final first = github.preview(GitHubLink.parse('$_url?ref=private#fragment')!);
    expect(identical(first, github.preview(GitHubLink.parse(_url)!)), isTrue);
    final card = await first;
    expect(card.visibility, 'Public');
    expect(card.facts, containsAll(['Dart', '24 stars', '3 forks', 'main', 'Updated 2026-10-05']));
    expect(f.calls, [('/repos/octo/client', null)]);
    expect(f.saved, isNull);
  });

  test('multiple accounts persist, reauthorization replaces and sign-out invalidates previews', () async {
    final f = _Fixture();
    final github = f.client();
    for (final token in [_work, _work, _home]) {
      await github.connect(token, current: _yes);
    }
    final restored = f.client();
    await restored.load();
    expect(restored.accounts.map((a) => a.login), ['home', 'work']);
    f.calls.clear();
    final link = GitHubLink.parse('$_url/pull/12')!;
    final card = await restored.preview(link);
    expect(card.state, 'Merged');
    expect(card.visibility, 'Private');
    expect(card.facts, containsAll(['Pull request #12', '@dev', '2 comments', '+17 −5']));
    expect(f.calls, [('/repos/octo/client', _home), ('/repos/octo/client', _work), ('/repos/octo/client/pulls/12', _work)]);
    await restored.disconnect(1);
    expect(f.saved, isNot(contains(_work)));
    await expectLater(restored.preview(link), throwsA(GitHubProblem.missing));
    await restored.disconnect(2);
    expect(f.saved, isEmpty);
  });

  test('checks another account for an issue even if the first can read repo metadata', () async {
    final f = _Fixture()
      ..respond = (path, token) async {
        if (path.endsWith('/issues/2')) {
          if (token == _home) return (status: 403, data: {});
          return (status: 200, data: {'state': 'open', 'title': 'Fix search'});
        }
        return (status: 200, data: _repo);
      };
    final github = f.client();
    await github.connect(_work, current: _yes);
    await github.connect(_home, current: _yes);
    final card = await github.preview(GitHubLink.parse('$_url/issues/2')!);
    expect(card.title, 'Fix search');
    expect(card.facts.first, 'Issue #2');
    expect(f.calls.last.$2, _work);
  });

  test('revoked credentials fall back to public lookup and are flagged for reconnection', () async {
    final f = _Fixture()
      ..respond = (_, token) async => token != null ? (status: 401, data: {}) : (status: 200, data: {..._repo, 'private': false});
    final github = f.client();
    await github.connect(_home, current: _yes);
    expect((await github.preview(GitHubLink.parse(_url)!)).visibility, 'Public');
    expect(github.accounts.single.expired, isTrue);
    await expectLater(github.connect('github_pat_bad', current: _yes), throwsA(GitHubProblem.refused));
    expect(f.saved, isNot(contains('github_pat_bad')));
  });

  test('commit previews show a short hash and never include the diff', () async {
    final f = _Fixture()
      ..respond = (path, _) async {
        if (path.contains('/commits/')) {
          return (
            status: 200,
            data: {
              'commit': {'message': 'Adjust the layout\n\nAvoid clipping when resizing.'},
              'stats': {'additions': 5, 'deletions': 1},
              'files': [
                {'patch': 'private diff'},
              ],
            },
          );
        }
        return (status: 200, data: {..._repo, 'private': false});
      };
    final card = await f.client().preview(GitHubLink.parse('$_url/commit/abc1234deadbeef')!);
    expect(card.title, 'Adjust the layout');
    expect(card.summary, 'Avoid clipping when resizing.');
    expect(card.facts, ['Commit abc1234', '+5 −1']);
  });

  test('a locked vault still allows public previews and never silently overwrites credentials', () async {
    final github = GitHub(
      read: () async => throw StateError('locked'),
      write: (v) async => fail('tried to overwrite an unreadable vault'),
      send: (uri, token, form) async =>
          (status: 200, data: uri.path == '/user' ? {'id': 1, 'login': 'work'} : {..._repo, 'private': false}),
    );
    expect((await github.preview(GitHubLink.parse(_url)!)).visibility, 'Public');
    await expectLater(github.connect(_work, current: _yes), throwsA(GitHubProblem.storage));
  });

  test('signing out while loading discards the late private response', () async {
    final pending = Completer<GitHubResponse>();
    final f = _Fixture()..respond = (_, _) => pending.future;
    final github = f.client();
    await github.connect(_work, current: _yes);
    final read = github.preview(GitHubLink.parse(_url)!);
    await pumpEventQueue();
    await github.disconnect(1);
    pending.complete((status: 200, data: _repo));
    await expectLater(read, throwsA(GitHubProblem.cancelled));
  });

  testWidgets('device flow observes polling intervals, slow_down, account validation and cancellation', (tester) async {
    var polls = 0;
    String? code, saved;
    final github = GitHub(
      read: () async => saved,
      write: (v) async => saved = v,
      clientId: 'test',
      send: (uri, token, form) async {
        if (uri.path == '/user') {
          expectSync(uri.host, 'api.github.com');
          expectSync(token, _work);
          return (status: 200, data: {'id': 23, 'login': 'octo'});
        }
        expectSync(uri.host, 'github.com');
        expectSync(token, isNull);
        expectSync(form!['client_id'], 'test');
        if (uri.path == '/login/device/code') {
          return (status: 200, data: {'user_code': 'ABCD-1234', 'device_code': 'private', 'interval': 2});
        }
        expectSync(uri.path, '/login/oauth/access_token');
        expectSync(form['device_code'], 'private');
        polls++;
        return (
          status: 200,
          data: switch (polls) {
            1 => {'error': 'authorization_pending'},
            2 => {'error': 'slow_down'},
            _ => {'access_token': _work},
          },
        );
      },
    );
    final result = github.signIn(showCode: (c) => code = c, current: _yes);
    await tester.pump();
    expect(code, 'ABCD-1234');
    for (final seconds in [2, 2, 6]) {
      await tester.pump(Duration(seconds: seconds));
    }
    expect(polls, 2);
    await tester.pump(const Duration(seconds: 1));
    expect(await result, 'octo');
    expect(saved, contains(_work));
    var live = true;
    final cancelled = expectLater(github.signIn(showCode: (_) => live = false, current: () => live), throwsA(GitHubProblem.cancelled));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await cancelled;
    expect(polls, 3);
  });

  testWidgets('browser sign-in copies only the user code, opens GitHub and connects two accounts without a PAT', (tester) async {
    final phone = ListPhone([])..install();
    final urls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method != 'openLink') return null;
      urls.add((call.arguments as Map)['url'] as String);
      return true;
    });
    var attempt = 0;
    String? saved;
    final github = GitHub(
      read: () async => saved,
      write: (v) async => saved = v,
      send: (uri, token, form) async {
        if (uri.path == '/user') {
          expectSync(token, 'ghu_access_$attempt');
          return (status: 200, data: {'id': attempt, 'login': 'user$attempt'});
        }
        expectSync(uri.origin, 'https://github.com');
        expectSync(token, isNull);
        expectSync(form!['client_id'], 'Iv23liB8tBnY1fzFQMh7');
        expectSync(form.containsKey('client_secret'), isFalse);
        if (uri.path == '/login/device/code') {
          attempt++;
          return (status: 200, data: {'user_code': 'ABCD-123$attempt', 'device_code': 'private$attempt', 'interval': 5});
        }
        expectSync(form['device_code'], 'private$attempt');
        return (status: 200, data: {'access_token': 'ghu_access_$attempt', 'refresh_token': 'ghr_refresh_$attempt'});
      },
    );
    await pumpScreen(
      tester,
      await loadSheet(tester),
      GitHubAccountsPage(github: github, active: _yes),
      AppState(),
      size: const Size(360, 760),
    );
    expect(_key('github-token'), findsNothing);
    await tester.tap(find.text('Choose private repositories'));
    await settle(tester);
    expect(urls.single, 'https://github.com/apps/uplink-link-previews/installations/new');
    for (var i = 1; i <= 2; i++) {
      await tester.tap(find.text('Sign in with GitHub'));
      await settle(tester);
      expect(find.text('ABCD-123$i'), findsOneWidget);
      expect(phone.copied.last, 'ABCD-123$i');
      expect(urls.last, 'https://github.com/login/device');
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      expect(find.text('@user$i'), findsOneWidget);
      expect(saved, contains('ghr_refresh_$i'));
      expect(saved, isNot(contains('private')));
    }
    expect(github.accounts.map((a) => a.login), ['user2', 'user1']);
  });

  for (final signOut in [false, true]) {
    test('concurrent cards share one renewal and ${signOut ? "discard results after sign-out" : "persist rotated credentials"}', () async {
      var saved = jsonEncode([
        {'id': 1, 'login': 'work', 'token': 'ghu_first', 'refreshToken': 'ghr_first'},
      ]);
      final response = Completer<GitHubResponse>();
      var renewals = 0;
      GitHub client() => GitHub(
        read: () async => saved,
        write: (v) async => saved = v,
        send: (uri, token, form) async {
          if (uri.host == 'github.com') {
            expectSync(uri.path, '/login/oauth/access_token');
            expectSync(form, {'client_id': 'test', 'grant_type': 'refresh_token', 'refresh_token': 'ghr_first'});
            expectSync(token, isNull);
            renewals++;
            return response.future;
          }
          if (token == 'ghu_first') return (status: 401, data: {});
          expectSync(token, 'ghu_second');
          return (status: 200, data: _repo);
        },
        clientId: 'test',
      );
      final github = client();
      final reads = Future.wait([
        for (final url in [_url, '${_url}2']) github.preview(GitHubLink.parse(url)!),
      ]);
      await pumpEventQueue();
      expect(renewals, 1);
      if (signOut) await github.disconnect(1);
      response.complete((status: 200, data: {'access_token': 'ghu_second', 'refresh_token': 'ghr_second'}));
      if (signOut) {
        await expectLater(reads, throwsA(GitHubProblem.cancelled));
        expect(saved, isEmpty);
      } else {
        expect((await reads).map((card) => card.visibility), ['Private', 'Private']);
        expect(saved, contains('ghr_second'));
        expect(saved, isNot(contains('first')));
        expect((await client().preview(GitHubLink.parse(_url)!)).visibility, 'Private');
        expect(renewals, 1);
      }
    });
  }

  testWidgets('private details disappear from a mounted card on disconnect', (tester) async {
    final github = _Fixture().client();
    await github.connect(_work, current: _yes);
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Center(
        child: RepaintBoundary(
          key: const ValueKey('preview-shot'),
          child: _card(github, '$_url/pull/12'),
        ),
      ),
      AppState(),
      size: const Size(300, 600),
    );
    expect(find.text('Private'), findsOneWidget);
    expect(find.text('Merged'), findsOneWidget);
    expect(find.text(_pull['title'] as String), findsOneWidget);
    if (autoUpdateGoldenFiles) await expectLater(_key('preview-shot'), matchesGoldenFile('../build/github/preview.png'));
    await github.disconnect(1);
    await settle(tester);
    expect(find.text(_pull['title'] as String), findsNothing);
    expect(find.text(GitHubProblem.missing.message), findsOneWidget);
  });

  testWidgets('settings add two masked tokens, then remove only the selected account', (tester) async {
    final f = _Fixture();
    final github = f.client();
    await pumpScreen(tester, await loadSheet(tester), GitHubAccountsPage(github: github, active: _yes), AppState());
    await tester.tap(find.text('Other sign-in options'));
    await settle(tester);
    for (final token in [_work, _home]) {
      await tester.enterText(find.byType(EditableText), token);
      await tester.pump();
      expect(tester.widget<EditableText>(find.byType(EditableText)).obscureText, isTrue);
      await tester.ensureVisible(_key('github-connect'));
      await tester.tap(_key('github-connect'));
      await settle(tester);
    }
    expect(find.text('@work'), findsOneWidget);
    expect(find.text('@home'), findsOneWidget);
    await tester.ensureVisible(_key('github-account-1'));
    await tester.tap(find.descendant(of: _key('github-account-1'), matching: find.text('Sign out')));
    await settle(tester);
    expect(find.text('@work'), findsNothing);
    expect(find.text('@home'), findsOneWidget);
    expect(f.saved, isNot(contains(_work)));
  });

  testWidgets('repository settings open in the active plugin session and stop after removal', (tester) async {
    const plugin = GitHubPlugin();
    final registry = PluginRegistry(const [plugin]);
    final app = AppState();
    final store = AppStore(app);
    registry.setOn(plugin, store, true);
    final session = registry.prefsOf(plugin, store);
    const tint = Color(0xff224466);
    final mark = pluginSymbol(plugin, 20, tint) as NetworkMark;
    expect(mark.network.id, 'github');
    expect(mark.tint, tint);
    addTearDown(() => GitHub.leave(''));
    await pumpScreen(
      tester,
      await loadSheet(tester),
      SettingsPaneScope(
        finder: SettingsFinder(),
        child: Center(
          child: PaneSection(children: [GitHubAccountsRow(session: session)]),
        ),
      ),
      app,
    );
    await tester.tap(_key('github-accounts'));
    await settle(tester);
    expect(find.text('Sign in with GitHub'), findsOneWidget);
    registry.setOn(plugin, store, false);
    await GitHub.leave('');
    await settle(tester);
    expect(find.text('GitHub previews are off.'), findsOneWidget);
    expect(find.text('Sign in with GitHub'), findsNothing);
  });

  testWidgets('a failed clipboard copy leaves the code visible and cancellation stops polling', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') throw PlatformException(code: 'unavailable');
      return null;
    });
    final urls = <String>[];
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method != 'openLink') return null;
      urls.add((call.arguments as Map)['url'] as String);
      throw PlatformException(code: 'no_browser');
    });
    final requests = <String>[];
    final github = GitHub(
      read: () async => null,
      write: (_) async => fail('A cancelled request must not save an account'),
      send: (uri, _, _) async {
        requests.add(uri.path);
        return (status: 200, data: {'user_code': 'TEST-1234', 'device_code': 'fixture', 'interval': 5});
      },
    );
    await pumpScreen(tester, await loadSheet(tester), GitHubAccountsPage(github: github, active: _yes), AppState());
    await tester.tap(find.text('Sign in with GitHub'));
    await settle(tester);
    expect(find.text('TEST-1234'), findsOneWidget);
    expect(urls, isEmpty);
    expect(find.text('Couldn’t copy the code. Enter it manually.'), findsOneWidget);
    await tester.tap(find.text('Copy code'));
    await settle(tester);
    expect(find.text('TEST-1234'), findsOneWidget);
    expect(tester.takeException(), isNull);
    final copies = <String>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copies.add((call.arguments as Map)['text'] as String);
      return null;
    });
    await tester.tap(find.text('Copy code'));
    await settle(tester);
    expect(copies, ['TEST-1234']);
    await tester.tap(find.text('Open GitHub again'));
    await settle(tester);
    expect(find.text('Open https://github.com/login/device in your browser.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 6));
    expect(requests, ['/login/device/code']);
    expect(find.text('TEST-1234'), findsNothing);
    expect(find.text('Sign in with GitHub'), findsOneWidget);
    expect(github.accounts, isEmpty);
  });

  testWidgets('other sign-in options report invalid input and erase the field when hidden', (tester) async {
    final f = _Fixture();
    final urls = <Uri>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method != 'openLink') return null;
      urls.add(Uri.parse((call.arguments as Map)['url'] as String));
      return true;
    });
    await pumpScreen(
      tester,
      await loadSheet(tester),
      GitHubAccountsPage(github: f.client(), active: _yes),
      AppState(),
      size: const Size(500, 1100),
    );
    await tester.tap(find.text('Other sign-in options'));
    await settle(tester);
    await tester.tap(find.text('Create a token on GitHub'));
    await settle(tester);
    expect(urls.single.path, '/settings/personal-access-tokens/new');
    await tester.enterText(find.byType(EditableText), 'invalid');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text(GitHubProblem.refused.message), findsOneWidget);
    expect(f.calls, isEmpty);
    await tester.tap(find.text('Hide other sign-in options'));
    await settle(tester);
    expect(find.byType(EditableText), findsNothing);
    await tester.tap(find.text('Other sign-in options'));
    await settle(tester);
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, isEmpty);
  });

  testWidgets('retry replaces a missing preview and each issue opens its own link', (tester) async {
    final f = _Fixture();
    final github = f.client();
    final urls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method != 'openLink') return null;
      urls.add((call.arguments as Map)['url'] as String);
      return true;
    });
    final first = GitHubLink.parse('$_url/issues/1')!;
    final second = GitHubLink.parse('$_url/issues/2')!;
    final link = ValueNotifier(first);
    addTearDown(link.dispose);
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Center(
        child: ValueListenableBuilder(
          valueListenable: link,
          builder: (_, value, _) => _card(github, value.url),
        ),
      ),
      AppState(),
    );
    expect(find.text(GitHubProblem.missing.message), findsOneWidget);
    f.respond = (path, _) async => (
      status: 200,
      data: path == first.repoPath
          ? {..._repo, 'private': false}
          : {'title': 'Issue ${path.split('/').last}', 'state': path == first.path ? 'open' : 'closed'},
    );
    await tester.tap(_key('work-again'));
    await settle(tester);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text(GitHubProblem.missing.message), findsNothing);
    expect(urls, isEmpty);
    await tester.tap(find.text('Issue 1'));
    await settle(tester);
    link.value = second;
    await settle(tester);
    expect(find.text('Closed'), findsOneWidget);
    expect(find.text('Issue 1'), findsNothing);
    await tester.tap(find.text('Issue 2'));
    await settle(tester);
    expect(urls, [first.url, second.url]);
  });

  testWidgets('changing drafts clears the suggestion and removes the old listener', (tester) async {
    final first = TextEditingController();
    final second = TextEditingController();
    final focus = FocusNode();
    final draft = ValueNotifier(first);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    addTearDown(focus.dispose);
    addTearDown(draft.dispose);
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Focus(
        focusNode: focus,
        autofocus: true,
        child: ValueListenableBuilder(
          valueListenable: draft,
          builder: (_, value, _) => GitHubSuggestion(controller: value, focus: focus),
        ),
      ),
      AppState(),
    );
    void paste(TextEditingController c) {
      c.value = TextEditingValue(
        text: _url,
        selection: TextSelection.collapsed(offset: _url.length),
      );
    }

    paste(first);
    await tester.pump();
    expect(_key('github-suggestion'), findsOneWidget);
    draft.value = second;
    await tester.pump();
    expect(_key('github-suggestion'), findsNothing);
    first.clear();
    paste(first);
    await tester.pump();
    expect(_key('github-suggestion'), findsNothing);
    paste(second);
    await tester.pump();
    expect(_key('github-suggestion'), findsOneWidget);
  });

  testWidgets('link routing respects both switches, deduplicates and skips existing provider cards', (tester) async {
    final app = AppState();
    final registry = PluginRegistry(const [GitHubPlugin(), EmbedsPlugin()]);
    final store = AppStore(app);
    await pumpScreen(tester, await loadSheet(tester), const SizedBox(key: ValueKey('anchor')), app);
    final context = tester.element(_key('anchor'));
    List<Widget> cards() => linkCardsUnder(
      context,
      '$_url $_url $_url/issues/1 $_url/pull/12',
      registry: registry,
      padded: false,
      skip: (s) => s.endsWith('/issues/1'),
    );
    expect(linkCardsUnder(context, _url).single, isA<Padding>());
    expect(cards().whereType<EmbedCard>(), hasLength(2));
    registry.prefsOf(const EmbedsPlugin(), store).setFlag('others', false);
    expect(linkCardsUnder(context, 'https://unknown.example/article', registry: registry), isEmpty);
    registry.setOn(const GitHubPlugin(), store, true);
    // One list of the two, the repository and its pull request.
    expect([for (final e in cards().whereType<WorkEmbeds>().single.entries) e.link.kind], [WorkKind.repository, WorkKind.pull]);
    expect(cards().whereType<EmbedCard>(), isEmpty);
    registry.setOn(const EmbedsPlugin(), store, false);
    expect(cards().single, isA<WorkEmbeds>());
    registry.setOn(const GitHubPlugin(), store, false);
    expect(cards(), isEmpty);
  });

  for (final install in [true, false]) {
    testWidgets('paste suggestion preserves draft and remembers ${install ? "installation" : "dismissal"}', (tester) async {
      final app = AppState();
      final controller = TextEditingController(text: 'restored $_url');
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      await pumpScreen(
        tester,
        await loadSheet(tester),
        Center(
          child: RepaintBoundary(
            key: const ValueKey('compose-shot'),
            child: ComposerBox(
              draft: (controller, focus),
              typing: true,
              field: ComposerField(controller: controller, focusNode: focus, hint: 'Message', onSubmitted: () {}, enterSends: true),
            ),
          ),
        ),
        app,
        size: const Size(320, 640),
      );
      final suggestion = _key('github-suggestion');
      expect(suggestion, findsNothing);
      Future<void> enter(String text) async {
        await tester.enterText(find.byType(EditableText), text);
        await tester.pump();
      }

      await enter('');
      await enter('https://github.com.evil.com/a/b');
      expect(suggestion, findsNothing);
      await enter('');
      await enter('see $_url/pull/12');
      expect(suggestion, findsOneWidget);
      await enter('');
      expect(suggestion, findsNothing);
      await enter(_url);
      if (autoUpdateGoldenFiles && install) await expectLater(_key('compose-shot'), matchesGoldenFile('../build/github/suggestion.png'));
      await tester.tap(_key(install ? 'github-install' : 'github-dismiss'));
      await settle(tester);
      expect(controller.text, _url);
      expect(app.flag('plugin_github', fallback: false), install);
      expect(app.flag(GitHubSuggestion.dismissed, fallback: false), !install);
      expect(suggestion, findsNothing);
      if (install) {
        await tester.tap(find.text('Sign in'));
        await settle(tester);
        expect(find.byType(GitHubAccountsPage), findsOneWidget);
        await tester.binding.handlePopRoute();
        await settle(tester);
        expect(controller.text, _url);
      }
      await enter('');
      await enter('$_url/issues/4');
      expect(suggestion, findsNothing);
    });
  }
}
