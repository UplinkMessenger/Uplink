import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/ui/qr.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/app/keep_running.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/ui/inbox/inbox_signin_helper.dart';

import '../support/space_call_harness.dart';
import 'map_helper.dart';

/// Discord's helper as a sign-in with a code needs it (native/bridges/discord/PROTOCOL.md, Signing in with a code).
class _Helper with MapHelper {
  final asked = <Map<String, Object?>>[];
  final _out = StreamController<Map<String, Object?>>.broadcast();
  bool linked = false;
  String? refuses;

  @override
  Stream<Map<String, Object?>> get heard => _out.stream;

  @override
  void say(Map<String, Object?> line) {
    asked.add(line);
    final op = line['op'];
    final refused = op == 'link' ? refuses : null;
    final result = switch (op) { 'status' => {'linked': linked}, 'chats' || 'workspaces' => const [], _ => null };
    scheduleMicrotask(() {
      if (!_out.isClosed) _out.add({'id': line['id'], 'ok': refused == null, 'result': result, 'error': refused});
    });
  }

  /// Something said of the sign-in last asked for, or of the one numbered [of].
  void tell(String ev, {Map<String, Object?> more = const {}, int? of}) =>
      _out.add({'ev': ev, 'try': of ?? asked.lastWhere((r) => r['op'] == 'link')['try'], ...more});

  /// Signed in, as any sign-in ends: with a session of this device's [own], or a browser's.
  void done({bool own = true}) => _out.add({'ev': 'linked', 'me': '7', 'name': 'Matt', 'handle': 'matt', if (own) 'own': true});

  void die() => unawaited(_out.close());

  @override
  Future<void> close() async {}

  List<String> get ops => [for (final r in asked) '${r['op']}'];
}

Future<void> _settle() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

const _qr = {'url': 'https://discord.com/ra/a-made-up-code-of-about-the-usual-length-0123', 'timeout': 300};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    dir = Directory.systemTemp.createTempSync('ghost-code');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  group('the sign-in', () {
    Future<(AccountHelper, _Helper)> started({bool linked = false}) async {
      final helper = _Helper()..linked = linked;
      final n = AccountHelper(discordService, link: () async => helper.lines, folder: dir.path);
      addTearDown(n.dispose);
      await n.start(AppState());
      await _settle();
      return (n, helper);
    }

    test('a step at a time: the code, whose phone, approved, the check, signed in; and shared with no other device', () async {
      final shared = <String>[];
      AccountHelper.onShare = (id, _) => shared.add(id);
      addTearDown(() => AccountHelper.onShare = null);
      final (n, helper) = await started();
      expect(n.codeSignIn, isNull);

      unawaited(n.beginCode());
      expect((n.state, n.codeSignIn?.qr), (InboxState.signingIn, null));
      await _settle();
      helper.tell('qr', more: _qr);
      await _settle();
      expect(n.codeSignIn?.qr, _qr['url']);

      helper.tell('link_scanned', more: {'name': 'matt'});
      await _settle();
      expect((n.codeSignIn?.who, n.codeSignIn?.qr, n.codeSignIn?.approved), ('matt', null, false));

      helper.tell('link_agreed');
      await _settle();
      expect((n.codeSignIn?.approved, n.codeSignIn?.check), (true, null));

      helper.tell('link_check', more: {'url': 'http://127.0.0.1:5/x'});
      await _settle();
      expect(n.codeSignIn?.check, 'http://127.0.0.1:5/x');

      helper.done();
      await _settle();
      expect((n.state, n.account, n.codeSignIn), (InboxState.ready, '@matt', null));
      expect(helper.ops.where((o) => o == 'link' || o == 'sign_in'), ['link']);
      expect(shared, isEmpty);

      // Nothing of a sign-in that is over is taken.
      helper.tell('link_failed', more: {'error': 'late', 'again': true});
      await _settle();
      expect((n.state, n.codeSignIn), (InboxState.ready, null));
    });

    test('left: the helper is told, and what it still says is passed over; a session that came all the same signs in', () async {
      final (n, helper) = await started();
      await n.beginCode();
      n.endCode();
      await _settle();
      expect((n.state, n.codeSignIn, helper.ops.last), (InboxState.signedOut, null, 'link_cancel'));
      helper.tell('qr', more: _qr);
      await _settle();
      expect(n.codeSignIn, isNull);
      n.endCode(); // twice is once
      expect(helper.ops.where((o) => o == 'link_cancel'), hasLength(1));
      helper.done();
      await _settle();
      expect(n.state, InboxState.ready);
    });

    test('a new code in place of one under way: the end of the old one is not taken for the new one\'s', () async {
      final (n, helper) = await started();
      await n.beginCode();
      final old = helper.asked.last['try']! as int;
      await n.beginCode();
      helper.tell('link_failed', more: {'error': 'the old one', 'again': true}, of: old);
      helper.tell('qr', more: _qr);
      await _settle();
      expect((n.codeSignIn?.error, n.codeSignIn?.qr), (null, _qr['url']));
    });

    test('failed: said in the helper\'s words, with a new code only where another try is no harm', () async {
      final (n, helper) = await started();
      await n.beginCode();
      helper.tell('link_failed', more: {'error': 'Discord wants more checks. Try again in a few hours.', 'again': false});
      await _settle();
      expect((n.state, n.codeSignIn?.error, n.codeSignIn?.again), (InboxState.signedOut, 'Discord wants more checks. Try again in a few hours.', false));
      // Its own words, on its own screen: not the network's standing error.
      expect(n.error, isNull);
      await n.beginCode();
      expect((n.state, n.codeSignIn?.error), (InboxState.signingIn, null));
      helper.tell('link_failed', more: {'error': ''});
      await _settle();
      expect((n.codeSignIn?.error, n.codeSignIn?.again), ('The sign-in did not finish. Try again.', true));
    });

    test('a helper that can\'t, or that stops, is said', () async {
      final (n, helper) = await started();
      helper.refuses = 'unknown op';
      await n.beginCode();
      await _settle();
      expect((n.state, n.codeSignIn?.error), (InboxState.signedOut, 'unknown op'));
      helper.refuses = null;
      await n.beginCode();
      helper.die();
      await _settle();
      expect((n.state, n.codeSignIn?.error), (InboxState.signedOut, 'The part of Uplink that signs in to Discord stopped. Try again.'));
    });

    test('switched on again while it runs: the same helper, not a second one signed in as the same person', () async {
      final helper = _Helper()..linked = true;
      var made = 0;
      final n = AccountHelper(discordService, link: () async {
        made++;
        return helper.lines;
      }, folder: dir.path);
      addTearDown(n.dispose);
      await n.start(AppState());
      await _settle();
      await n.start(AppState());
      await _settle();
      expect((made, n.state), (1, InboxState.ready));
      // One that ended is another matter.
      await n.releaseRuntime();
      await n.start(AppState());
      expect(made, 2);
    });

    test('signing out of a session of its own, or leaving a code, does not take the sign-in the account keeps', () async {
      final gone = <String>[];
      AccountHelper.onUnshare = gone.add;
      addTearDown(() => AccountHelper.onUnshare = null);
      final (n, helper) = await started();
      await n.beginCode();
      await n.signOut();
      await n.beginCode();
      helper.done();
      await _settle();
      expect((n.state, n.ownSession), (InboxState.ready, true));
      await n.signOut();
      expect(n.ownSession, isFalse);
      expect(gone, isEmpty);
      helper.done(own: false);
      await _settle();
      expect((n.state, n.ownSession), (InboxState.ready, false));
      await n.signOut();
      expect(gone, ['discord']);
    });

    test('with no helper to ask, it is said in words about Uplink, not about Discord\'s own app', () async {
      final (n, helper) = await started();
      helper.die();
      await _settle();
      await n.beginCode();
      expect(n.codeSignIn?.error, 'The part of Uplink that signs in to Discord stopped. Try again.');
      expect(n.codeSignIn?.again, isTrue);
    });

    test('a session made with a code is not given to the account\'s other devices; a browser\'s is', () async {
      final (n, _) = await started(linked: true);
      final kept = File('${dir.path}/session.json');
      kept.writeAsStringSync('{"token": "a-session-of-its-own", "me": "7", "own": true}');
      expect(await n.heldSignIn(), isNull);
      kept.writeAsStringSync('{"token": "a-browsers-session", "me": "7"}');
      expect((await n.heldSignIn())?.cookies, {'token': 'a-browsers-session'});
    });

    test('Discord alone has it, and its warning says how it signs in', () {
      expect([messengerService, instagramService, linkedInService, xService, slackService].where((s) => s.byCode), isEmpty);
      expect(discordService.byCode, isTrue);
      expect(discordService.codeWarning, contains('a session of its own that you approve on your phone'));
      expect(discordService.warning, contains('the session of a browser signed in to your account'));
      expect(slackService.warning, contains('the session of a browser signed in to your account'));
    });
  });

  group('the screen', () {
    /// Whether the phone has Discord's app.
    var hasApp = true;

    /// The screen, past its warning, in each theme.
    Future<void> each(WidgetTester tester, Future<void> Function(SpaceHarness h, AccountHelper n, _Helper helper, bool dark, List<String> opened) body) async {
      final h = await SpaceHarness.load(tester);
      final opened = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
        if (call.method != 'openLink') return null;
        final asked = call.arguments as Map, app = asked['app'];
        if (app != null && !hasApp) return false;
        opened.add('${app == null ? '' : '$app '}${asked['url']}');
        return true;
      });
      for (final dark in [false, true]) {
        opened.clear();
        final helper = _Helper();
        final n = AccountHelper(discordService, link: () async => helper.lines, folder: '${dir.path}/$dark');
        await tester.runAsync(() => n.start(AppState()));
        await h.shoot(tester, HelperSignInScreen(network: n, synced: () async => null), 'code-warning', dark: dark);
        // Nothing is asked of Discord before the warning is agreed to.
        expect(helper.ops, isNot(contains('link')));
        await tester.tap(find.byKey(const ValueKey('helper-agree')));
        await tester.pump();
        await body(h, n, helper, dark, opened);
        await tester.pump(const Duration(seconds: 7)); // a toast goes
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        n.dispose();
      }
    }

    testWidgets('the code; whose phone it is; the check in the person\'s browser; then it closes', (tester) async {
      await each(tester, (h, n, helper, dark, opened) async {
        await h.again(tester, 'code-asking', dark: dark);
        expect(helper.ops.where((o) => o == 'link'), hasLength(1));
        expect(find.textContaining('point it at this code'), findsOneWidget);
        // The steps for a browser's sign-in are another way, not here.
        expect(find.byKey(const ValueKey('helper-pasted')), findsNothing);

        helper.tell('qr', more: _qr);
        await h.again(tester, 'code-shown', dark: dark);
        expect(tester.widget<QrView>(find.byType(QrView)).data, _qr['url']);

        helper.tell('link_scanned', more: {'name': 'matt_example'});
        await h.again(tester, 'code-scanned', dark: dark);
        expect(find.text('matt_example'), findsOneWidget);
        // Nothing here ends a sign-in nearly done but the window's own cross and a new code.
        expect(find.byKey(const ValueKey('code-other-way')), findsNothing);
        expect(find.byType(QrView), findsNothing);

        helper.tell('link_agreed');
        await h.again(tester, 'code-approved', dark: dark);
        expect(find.text('Signing in…'), findsOneWidget);

        // Opened by the person, never by itself.
        helper.tell('link_check', more: {'url': 'http://127.0.0.1:5/x'});
        await h.again(tester, 'code-check', dark: dark);
        expect(opened, isEmpty);
        await tester.tap(find.byKey(const ValueKey('code-check')));
        await tester.pump();
        expect(opened, ['http://127.0.0.1:5/x']);
        await tester.pump();
        expect(find.text('Open the check again'), findsOneWidget);

        helper.done();
        await tester.pump();
        await tester.pump();
        // As it goes, it stays what it was: not the first step again, nor the next sign-in's title.
        expect(find.textContaining('point it at this code'), findsNothing);
        expect(find.text('Sign in to Discord'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 600));
        expect(n.state, InboxState.ready);
        expect(find.textContaining('Signed in to Discord as @matt'), findsOneWidget);
      });
    });

    testWidgets('a failure says why, with a new code where one may be had', (tester) async {
      await each(tester, (h, n, helper, dark, opened) async {
        await tester.pump();
        helper.tell('link_failed', more: {'error': 'The code ran out before it was scanned.', 'again': true});
        await h.again(tester, 'code-failed', dark: dark);
        expect(find.text('The code ran out before it was scanned.'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('code-again')));
        await tester.pump();
        await tester.pump();
        expect(helper.ops.where((o) => o == 'link'), hasLength(2));
        helper.tell('link_failed', more: {'error': 'Discord asked for a second check. Wait a few hours.', 'again': false});
        await tester.pump();
        await tester.pump();
        expect(find.text('Discord asked for a second check. Wait a few hours.'), findsOneWidget);
        expect(find.byKey(const ValueKey('code-again')), findsNothing);
        expect(find.byKey(const ValueKey('code-other-way')), findsNothing, reason: 'another way in is another try');
      });
    });

    testWidgets('a browser\'s sign-in instead, and back; leaving lets go of the code', (tester) async {
      await each(tester, (h, n, helper, dark, opened) async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300)); // the window grows to the step
        await tester.ensureVisible(find.byKey(const ValueKey('code-other-way')));
        await tester.tap(find.byKey(const ValueKey('code-other-way')));
        await tester.pump();
        await tester.pump();
        expect((helper.ops.last, n.state), ('link_cancel', InboxState.signedOut));
        await h.again(tester, 'code-other-way', dark: dark);
        await tester.tap(find.byKey(const ValueKey('helper-by-code')));
        await tester.pump();
        await tester.pump();
        expect((helper.ops.last, n.state), ('link', InboxState.signingIn));
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        expect((helper.ops.last, n.codeSignIn), ('link_cancel', null));
      });
    });

    testWidgets('on an Android phone: Discord\'s own app is handed the code, and Uplink stays connected behind it', (tester) async {
      final kept = <List<String>>[];
      KeepRunning.instance = KeepRunning(keep: (names, {required calls}) => kept.add(names))..networks(const ['Slack']);
      NativeClient.overrideForTest = NativeClient.android;
      addTearDown(() {
        KeepRunning.instance = null;
        NativeClient.overrideForTest = null;
      });
      await each(tester, (h, n, helper, dark, opened) async {
        // Kept from before the person leaves for Discord.
        expect(kept.last, ['Slack', 'Discord']);
        await h.again(tester, 'code-phone-asking', dark: dark);
        expect(find.byType(QrView), findsNothing);
        // Nothing to open until Discord has given a code.
        await tester.tap(find.byKey(const ValueKey('code-open-app')), warnIfMissed: false);
        await tester.pump();
        expect(opened, isEmpty);

        helper.tell('qr', more: _qr);
        await h.again(tester, 'code-phone', dark: dark);
        await tester.tap(find.byKey(const ValueKey('code-open-app')));
        await tester.pump();
        // In Discord's app alone: a browser would be asked to sign in itself.
        expect(opened, ['com.discord ${_qr['url']}']);

        helper.tell('link_scanned', more: {'name': 'matt_example'});
        await h.again(tester, 'code-phone-scanned', dark: dark);
        expect(find.textContaining('That device is this phone'), findsOneWidget);
        expect(kept.last, ['Slack', 'Discord']);

        // It joins the networks signed in before the screen has gone: Android is asked for nothing new.
        final said = kept.length;
        KeepRunning.instance!.networks(const ['Discord', 'Slack']);
        helper.done();
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(n.state, InboxState.ready);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        expect(kept, hasLength(said));
        KeepRunning.instance!.networks(const ['Slack']);
      });
    });

    testWidgets('on an Android phone without Discord\'s app, or with it on another: the code is drawn; leaving lets the phone rest', (tester) async {
      final kept = <List<String>>[];
      KeepRunning.instance = KeepRunning(keep: (names, {required calls}) => kept.add(names));
      NativeClient.overrideForTest = NativeClient.android;
      addTearDown(() {
        KeepRunning.instance = null;
        NativeClient.overrideForTest = null;
      });
      await each(tester, (h, n, helper, dark, opened) async {
        helper.tell('qr', more: _qr);
        await tester.pump();
        await tester.pump();
        if (dark) {
          await tester.tap(find.byKey(const ValueKey('code-draw')));
          await tester.pump();
          expect(opened, isEmpty);
        } else {
          hasApp = false;
          await tester.tap(find.byKey(const ValueKey('code-open-app')));
          await tester.pump();
          await tester.pump();
          hasApp = true;
          expect(find.textContaining('could not be opened'), findsOneWidget);
        }
        await h.again(tester, 'code-phone-drawn', dark: dark);
        expect(tester.widget<QrView>(find.byType(QrView)).data, _qr['url']);
        expect(kept.last, ['Discord']);
        await tester.pump(const Duration(seconds: 7));
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        expect(helper.ops.last, 'link_cancel');
        expect(kept.last, isEmpty);
      });
    });
  });
}
