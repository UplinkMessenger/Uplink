import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/sign_in_page.dart';
import 'package:ghost_messaging/ui/inbox/inbox_signin_helper.dart';
import 'package:ghost_messaging/ui/network/network_warning.dart';
import 'package:ghost_messaging/ui/inbox/sign_in_page.dart';

import '../support/space_call_harness.dart';
import 'map_helper.dart';

/// Signing in on a service's own page inside the app (lib/ui/inbox/sign_in_page.dart), with a made-up page in the view's place.
/// Drawn to build/shots/page-* with --update-goldens.
class _Helper with MapHelper {
  Completer<void>? wait;
  final asked = <Map<String, Object?>>[];
  final _out = StreamController<Map<String, Object?>>.broadcast();
  Object? Function(Map<String, Object?> r) signIn = (_) => {'me': '1', 'name': 'Matt', 'handle': 'matt'};

  @override
  Stream<Map<String, Object?>> get heard => _out.stream;

  @override
  void say(Map<String, Object?> line) {
    asked.add(line);
    Map<String, Object?> reply;
    try {
      reply = {
        'id': line['id'],
        'ok': true,
        'result': switch (line['op']) { 'status' => {'linked': false}, 'sign_in' => signIn(line), 'chats' || 'workspaces' => const [], _ => null },
      };
    } on StateError catch (e) {
      reply = {'id': line['id'], 'ok': false, 'error': e.message};
    }
    final pending = wait;
    if (line['op'] == 'sign_in' && pending != null) {
      unawaited(pending.future.then((_) => _out.add(reply)));
    } else {
      scheduleMicrotask(() => _out.add(reply));
    }
  }

  @override
  Future<void> close() async {}

  List<Map<String, Object?>> get signIns => [for (final r in asked) if (r['op'] == 'sign_in') r];
}

/// The page: what the app asked of it, and what it says.
class _Page {
  final made = <Map<String, Object?>>[];

  Widget view(Map<String, Object?> asked, PlatformViewCreatedCallback created) => Builder(
    builder: (context) {
      if (made.isEmpty || !identical(made.last['context'], context)) {
        made.add({...asked, 'context': context});
        created(made.length);
      }
      return const ColoredBox(color: Color(0xFFFFFFFF), child: SizedBox.expand());
    },
  );

  Future<void> say(WidgetTester t, String what, Object? more) async {
    final sent = const StandardMethodCodec().encodeMethodCall(MethodCall(what, more));
    await t.binding.defaultBinaryMessenger.handlePlatformMessage('${SignInPageView.viewType}/${made.length}', sent, (_) {});
    await _settle(t);
  }
}

Future<void> _settle(WidgetTester t) async {
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 150));
  }
}

const _safari = 'Mozilla/5.0 (Macintosh) Version/27.0 Safari/605.1.15';

void main() {
  late Directory dir;
  late _Page page;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('ghost-page');
    page = _Page();
    SignInPage.here = true;
    SignInPageView.viewForTest = page.view;
  });
  tearDown(() {
    SignInPage.here = false;
    SignInPageView.viewForTest = null;
    dir.deleteSync(recursive: true);
  });

  Future<(SpaceHarness, AccountHelper, _Helper)> opened(WidgetTester t, HelperService s, {bool agree = true}) async {
    final h = await SpaceHarness.load(t);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    final helper = _Helper();
    final n = AccountHelper(s, link: () async => helper.lines, folder: dir.path);
    addTearDown(n.dispose);
    await t.runAsync(() => n.start(AppState()));
    await h.shoot(t, HelperSignInScreen(network: n, onOpenPrivate: (_) async => true, synced: () async => null), 'page-warning');
    expect(find.text(NetworkWarning.words), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('network-warning-more')));
    await _settle(t);
    expect(find.textContaining('the sign-in you make on ${s.name}\'s own page'), findsOneWidget);
    expect(page.made, isEmpty, reason: 'nothing is asked of the service before the warning is agreed to');
    if (agree) {
      await t.tap(find.byKey(const ValueKey('helper-agree')));
      await _settle(t);
      expect(page.made, hasLength(1));
    }
    return (h, n, helper);
  }

  testWidgets('the embedded sign-in page passes the requested site and cookie names to AppKit only after consent', (t) async {
    await opened(t, xService, agree: false);
    SignInPageView.viewForTest = null;
    final created = <Map>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform_views, (call) async {
      if (call.method == 'create') created.add(call.arguments as Map);
      return null;
    });
    expect(find.byType(AppKitView), findsNothing);
    await t.tap(find.byKey(const ValueKey('helper-agree')));
    await _settle(t);
    expect(find.byType(AppKitView), findsOneWidget);
    expect(created.single['viewType'], SignInPageView.viewType);
    final request = const StandardMessageCodec().decodeMessage(ByteData.sublistView(created.single['params'] as Uint8List)) as Map;
    expect(request['url'], 'https://x.com/i/flow/login');
    expect(request['needed'], ['auth_token', 'ct0']);
  });

  testWidgets('X: its page with the address above it, then the passcode; a wrong one is asked again without the page', (t) async {
    final (h, n, helper) = await opened(t, xService);
    expect(page.made.single, containsPair('url', 'https://x.com/i/flow/login'));
    expect(page.made.single['needed'], ['auth_token', 'ct0']);
    expect(page.made.single['taken'], containsAll(['auth_token', 'ct0', 'twid']));
    await page.say(t, 'at', {'host': 'accounts.google.com', 'loading': false, 'back': true});
    expect(find.text('accounts.google.com'), findsOneWidget);
    expect(find.textContaining('the real page at accounts.google.com'), findsOneWidget);
    await page.say(t, 'at', {'host': 'x.com', 'loading': false, 'back': false});
    await h.again(t, 'page-shown');
    expect(find.text('x.com'), findsOneWidget);

    await page.say(t, 'signedIn', {'cookies': {'auth_token': 'a', 'ct0': 'c'}, 'values': <String, String>{}, 'agent': _safari});
    expect(find.byKey(const ValueKey('sign-in-page-host')), findsNothing);
    expect(find.text('Not signed in'), findsNothing);
    expect(helper.signIns, isEmpty);
    await h.again(t, 'page-passcode');

    helper.signIn = (r) => r['passcode'] == '1234' ? {'me': '1', 'name': 'Matt', 'handle': 'matt'} : throw StateError('X did not take that passcode');
    for (final (code, state) in [('99', InboxState.signedOut), ('9999', InboxState.signedOut), ('1234', InboxState.ready)]) {
      await t.enterText(find.byType(EditableText), code);
      await t.pump();
      if (code == '1234') {
        helper.wait = Completer<void>();
        await t.testTextInput.receiveAction(TextInputAction.done);
        await _settle(t);
        expect(find.text('Asking X for your chats…'), findsOneWidget);
        expect(find.byKey(const ValueKey('page-finish')), findsNothing);
        helper.wait!.complete();
      } else {
        await t.tap(find.byKey(const ValueKey('page-finish')), warnIfMissed: false);
      }
      await _settle(t);
      expect(n.state, state);
      expect(find.text('X did not take that passcode'), code == '9999' ? findsOneWidget : findsNothing);
    }
    expect([for (final r in helper.signIns) r['passcode']], ['9999', '1234']);
    expect(helper.signIns.last, containsPair('agent', _safari));
    expect(helper.signIns.last, containsPair('cookies', {'auth_token': 'a', 'ct0': 'c'}));
    expect(page.made, hasLength(1));
    await t.pump(const Duration(seconds: 7));
  });

  testWidgets('Slack: every workspace opened on the page is signed in to, and one that isn\'t taken doesn\'t stop the rest', (t) async {
    final (_, n, helper) = await opened(t, slackService);
    helper.signIn = (r) {
      final token = (r['cookies'] as Map)['token'];
      if (token == 'xoxc-2') throw StateError('Slack did not take that token');
      return {'me': 'U', 'name': 'Matt', 'handle': 'matt', 'team': 'T$token', 'team_name': '$token', 'team_domain': 'x'};
    };
    expect(page.made.single['needed'], ['d']);
    expect(page.made.single['hosts'], isEmpty, reason: 'a company\'s own sign-in may come between');
    await page.say(t, 'signedIn', {'cookies': {'d': 'xoxd-1'}, 'values': {'T1': 'xoxc-1', 'T2': 'xoxc-2', 'T3': 'xoxc-3'}, 'agent': _safari});
    await _settle(t);
    expect([for (final r in helper.signIns) (r['cookies'] as Map)['token']], ['xoxc-1', 'xoxc-2', 'xoxc-3']);
    expect(helper.signIns.every((r) => (r['cookies'] as Map)['d'] == 'xoxd-1' && r['agent'] == _safari), isTrue);
    expect(n.state, InboxState.ready);
    await t.pump(const Duration(seconds: 7));
  });

  testWidgets('Messenger: says whose cookies they are; a refusal offers the page again or the browser', (t) async {
    final (h, _, helper) = await opened(t, messengerService);
    helper.signIn = (_) => throw StateError('Messenger wants you to confirm it\'s you');
    const got = {'cookies': {'xs': 'x', 'c_user': '1', 'datr': 'd'}, 'values': <String, String>{}, 'agent': _safari};
    await page.say(t, 'signedIn', got);
    await _settle(t);
    expect(helper.signIns.single, containsPair('site', 'facebook'));
    expect(find.text('Messenger wants you to confirm it\'s you'), findsOneWidget);
    await h.again(t, 'page-refused');
    await t.tap(find.byKey(const ValueKey('page-again')));
    await _settle(t);
    expect(page.made, hasLength(2));
    expect(find.text('Messenger wants you to confirm it\'s you'), findsNothing);
    // The browser's way, and back to the page.
    await t.tap(find.byKey(const ValueKey('sign-in-page-other-way')));
    await _settle(t);
    expect(find.text('Sign in to Messenger in a private window'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('helper-by-page')));
    await _settle(t);
    expect(page.made, hasLength(3));
    await t.pump(const Duration(seconds: 7));
  });

  testWidgets('a page that can\'t be reached says so and is tried again; one that would go elsewhere is held', (t) async {
    final (h, _, _) = await opened(t, instagramService);
    await page.say(t, 'failed', -1009);
    expect(find.textContaining('couldn\'t be reached'), findsOneWidget);
    await h.again(t, 'page-failed');
    await t.tap(find.byKey(const ValueKey('sign-in-page-again')));
    await _settle(t);
    expect(page.made, hasLength(2));
    await page.say(t, 'outside', 'example.com');
    expect(find.textContaining('wanted to go on to example.com'), findsOneWidget);
    await t.pump(const Duration(seconds: 7));
  });

  test('the addresses that come after signing in, and those that don\'t', () {
    bool done(SignInPage p, String url) => RegExp(p.done!).hasMatch(url);
    for (final url in ['https://www.facebook.com/', 'https://www.facebook.com/?sk=welcome', 'https://web.facebook.com/home.php', 'https://www.facebook.com/messages/t/123/', 'https://www.facebook.com/messages']) {
      expect(done(messengerPage, url), isTrue, reason: url);
    }
    for (final url in ['https://www.facebook.com/login/', 'https://www.facebook.com/checkpoint/?next', 'https://www.facebook.com/two_step_verification/x', 'https://m.facebook.com/', 'https://www.facebook.com.evil.example/']) {
      expect(done(messengerPage, url), isFalse, reason: url);
    }
    for (final url in ['https://www.instagram.com/', 'https://www.instagram.com/accounts/onetap/?next=%2F', 'https://www.instagram.com/direct/inbox/', 'https://www.instagram.com/direct/t/1/']) {
      expect(done(instagramPage, url), isTrue, reason: url);
    }
    for (final url in ['https://www.instagram.com/accounts/login/', 'https://www.instagram.com/challenge/x', 'https://www.instagram.com/accounts/suspended/']) {
      expect(done(instagramPage, url), isFalse, reason: url);
    }
    expect(done(slackPage, 'https://app.slack.com/client/T1/C1'), isTrue);
    expect(done(slackPage, 'https://acme.slack.com/sign_in_with_password'), isFalse);
    final match = RegExp(slackPage.detour!['match']!), take = RegExp(slackPage.detour!['take']!);
    for (final (url, team) in [('slack://T0ABC/magic-login/9', 'T0ABC'), ('https://acme.slack.com/ssb/redirect?team=E0XY&x=1', 'E0XY'), ('https://acme.slack.com/ssb/redirect', null)]) {
      expect(match.hasMatch(url), isTrue, reason: url);
      expect(take.firstMatch(url)?.group(1), team);
    }
    expect(match.hasMatch('https://app.slack.com/client/T1'), isFalse);
  });
}
