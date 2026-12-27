import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart';
import 'package:ghost_messaging/inbox/synced_sign_in.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/plugins/plugin_sync.dart';
import 'package:ghost_messaging/ui/inbox/inbox_signin_helper.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/people/me.dart' show NetworkMark;
import 'package:ghost_messaging/ui/network/network_warning.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';

import '../support/plugin_device.dart';
import '../support/shared_record.dart';
import '../support/space_call_harness.dart';
import 'map_helper.dart';

/// Signing in to Messenger, Instagram and LinkedIn (lib/ui/inbox/inbox_signin_helper.dart) and their place in Settings, drawn
/// to build/shots/helper-* with --update-goldens.
class _Helper with MapHelper {
  final asked = <Map<String, Object?>>[];
  final _out = StreamController<Map<String, Object?>>.broadcast();
  Object? Function(Map<String, Object?> r) answer = (_) => null;

  @override
  Stream<Map<String, Object?>> get heard => _out.stream;

  @override
  void say(Map<String, Object?> line) {
    asked.add(line);
    Map<String, Object?> reply;
    try {
      reply = {'id': line['id'], 'ok': true, 'result': line['op'] == 'status' ? {'linked': false} : answer(line)};
    } on StateError catch (e) {
      reply = {'id': line['id'], 'ok': false, 'error': e.message};
    }
    scheduleMicrotask(() => _out.add(reply));
  }

  @override
  Future<void> close() async {}
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('ghost-helper-ui'));
  tearDown(() {
    Inbox.instance = null;
    dir.deleteSync(recursive: true);
  });

  testWidgets('the warning is agreed to first; then the steps; a bad paste is said, a good one signs in', (tester) async {
    final h = await SpaceHarness.load(tester);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    for (final dark in [false, true]) {
      final helper = _Helper();
      final n = AccountHelper(instagramService, link: () async => helper.lines, folder: '${dir.path}/$dark');
      await tester.runAsync(() => n.start(AppState()));
      final opened = <String>[];
      await h.shoot(tester, HelperSignInScreen(network: n, onOpenPrivate: (url) async {
        opened.add(url);
        return true;
      }), 'helper-warning', dark: dark);
      // Nothing but the warning until it is agreed to.
      expect(find.text(NetworkWarning.words), findsOneWidget);
      expect(find.textContaining('Instagram doesn\'t support or allow other apps'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('network-warning-more')));
      await h.again(tester, 'helper-warning-more', dark: dark);
      expect(find.textContaining('Instagram doesn\'t support or allow other apps'), findsOneWidget);
      expect(find.byKey(const ValueKey('helper-pasted')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('helper-agree')));
      await h.again(tester, 'helper-steps', dark: dark);
      expect(find.text('Sign in to Instagram in a private window'), findsOneWidget);
      // The extension's card comes first now: the paste box is further down the list.
      await tester.scrollUntilVisible(find.byKey(const ValueKey('helper-pasted')), 200, scrollable: find.byType(Scrollable).first);
      expect(find.byKey(const ValueKey('helper-pasted')), findsOneWidget);
      expect(helper.asked.where((r) => r['op'] == 'sign_in'), isEmpty);

      // Something pasted that is not the request.
      await tester.enterText(find.byType(EditableText), 'sessionid=only');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('helper-sign-in')));
      await h.again(tester, 'helper-missing', dark: dark);
      expect(find.textContaining('missing csrftoken, ds_user_id'), findsOneWidget);
      expect(helper.asked.where((r) => r['op'] == 'sign_in'), isEmpty);

      // The request itself.
      helper.answer = (r) => r['op'] == 'sign_in' ? {'me': '42', 'name': 'Matt', 'handle': 'matt'} : (r['op'] == 'chats' ? const [] : null);
      await tester.enterText(find.byType(EditableText), "curl 'https://www.instagram.com/' -H 'cookie: sessionid=s; csrftoken=c; ds_user_id=42'");
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('helper-sign-in')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 100));
      expect(n.state, InboxState.ready);
      expect(n.account, '@matt');
      await tester.pump(const Duration(seconds: 7));
      n.dispose();
    }
  });

  testWidgets('each has its mark, its page of Settings with the warning, and "Not in this build" without its helper', (tester) async {
    final h = await SpaceHarness.load(tester);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    final helper = _Helper();
    final signedOut = AccountHelper(messengerService, link: () async => helper.lines, folder: '${dir.path}/m');
    final none = AccountHelper(linkedInService, link: () async => null, folder: '${dir.path}/l');
    final insta = AccountHelper(instagramService, link: () async => null, folder: '${dir.path}/i');
    Inbox.instance = Inbox.of([signedOut, insta, none]);
    final store = AppState();
    await tester.runAsync(() async {
      for (final n in Inbox.instance.networks) {
        n.listStore = store;
        await n.start(store);
      }
    });
    addInboxSettings();
    addTearDown(() => SettingsSources.remove(inboxSettingsSections));
    for (final dark in [false, true]) {
      await h.shoot(tester, const SettingsSectionScreen('connections'), 'helper-connections', dark: dark);
      expect(find.text('Messenger'), findsOneWidget);
      expect(find.text('Instagram'), findsOneWidget);
      expect(find.text('LinkedIn'), findsOneWidget);
      // Their own logos, not a letter.
      for (final w in tester.widgetList<NetworkMark>(find.byType(NetworkMark))) {
        expect(find.descendant(of: find.byWidget(w), matching: find.byType(CustomPaint)), findsWidgets, reason: '${w.network.name} has a mark');
      }
      store.set('inbox_on_messenger', 'off'); // the shared store carries a switch between the two runs; start each off
      await h.shoot(tester, const SettingsSectionScreen('inbox-messenger'), 'helper-settings', dark: dark);
      // A plugin is off until switched on; then its warning and sign-in show.
      expect(find.text('Use Messenger'), findsOneWidget);
      expect(find.text('Sign in'), findsNothing);
      await tester.tap(find.descendant(of: find.byKey(const ValueKey('plugin-switch')), matching: find.byType(GlacierSwitch)));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pumpAndSettle();
      expect(find.text(NetworkWarning.words), findsOneWidget);
      expect(find.text('Sign in'), findsOneWidget);
      await h.shoot(tester, const SettingsSectionScreen('inbox-linkedin'), 'helper-not-in-build', dark: dark);
      expect(find.text('Not in this build'), findsOneWidget);
      expect(find.text('Sign in'), findsNothing);
    }
  });

  testWidgets('a sign-in the extension synced is offered first among the browser\'s ways: one press signs Discord in with its token', (tester) async {
    final h = await SpaceHarness.load(tester);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    final helper = _Helper();
    final n = AccountHelper(discordService, link: () async => helper.lines, folder: '${dir.path}/discord');
    await tester.runAsync(() => n.start(AppState()));
    await h.shoot(tester, HelperSignInScreen(network: n, synced: () async => const SyncedSignIn({'token': 'synced-token'}, at: 1)), 'helper-synced');
    expect(find.textContaining('Android phones'), findsNothing, reason: 'the session its code makes stays on this computer');
    await tester.tap(find.byKey(const ValueKey('helper-agree')));
    await tester.pump();
    // On a computer a code comes first (inbox_code_signin_test.dart); the browser's sign-in is one press further.
    expect(find.text('Use the sign-in you have'), findsNothing);
    await tester.pump(const Duration(milliseconds: 300)); // the window grows to the step
    await tester.ensureVisible(find.byKey(const ValueKey('code-other-way')));
    await tester.tap(find.byKey(const ValueKey('code-other-way')));
    await tester.pumpAndSettle();
    expect(find.text('Use the sign-in you have'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('helper-synced-sign-in')));
    await tester.tap(find.byKey(const ValueKey('helper-synced-sign-in')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    final asked = helper.asked.lastWhere((r) => r['op'] == 'sign_in');
    expect((asked['cookies'] as Map)['token'], 'synced-token');
    await tester.pump(const Duration(seconds: 7)); // the "Signed in" toast goes
  });

  group('on an Android phone', () {
    setUp(() => NativeClient.overrideForTest = NativeClient.android);
    tearDown(() => NativeClient.overrideForTest = null);

    testWidgets('it asks for the sign-in to be made on the computer, never for a browser extension, and leaves once it has come', (tester) async {
      final h = await SpaceHarness.load(tester);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
      for (final dark in [false, true]) {
        final helper = _Helper()..answer = (r) => {'linked': true, 'me': '1', 'name': 'Matt'};
        final n = AccountHelper(slackService, link: () async => helper.lines, folder: '${dir.path}/phone-$dark');
        await tester.runAsync(() => n.start(AppState()));
        await h.shoot(tester, HelperSignInScreen(key: UniqueKey(), network: n, synced: () async => null), 'helper-phone-warning', dark: dark);
        await tester.tap(find.byKey(const ValueKey('helper-agree')));
        await h.again(tester, 'helper-phone', dark: dark);
        expect(find.textContaining('press Connect and sign in to Slack there'), findsOneWidget);
        expect(find.byKey(const ValueKey('helper-waits')), findsOneWidget);
        expect(find.byKey(const ValueKey('helper-extension')), findsNothing);
        expect(find.byKey(const ValueKey('helper-pasted')), findsNothing);

        // Who has no Uplink on a computer still has the steps, without the extension.
        await tester.tap(find.byKey(const ValueKey('helper-alone')));
        await h.again(tester, 'helper-phone-alone', dark: dark);
        expect(find.byKey(const ValueKey('helper-extension')), findsNothing);
        expect(find.byKey(const ValueKey('helper-pasted')), findsOneWidget);

        // Signed in with what the computer made (CurlSync): said once.
        await tester.runAsync(() => n.signInSynced(const SyncedSignIn({'d': 'xoxd-1', 'token': 'xoxc-1'}, at: 1)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.textContaining('Signed in to Slack'), findsOneWidget);
        await tester.pump(const Duration(seconds: 7));
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      }
    });

    testWidgets('Connections says what is on on another device and not here yet; signing in by hand is switching on, for every device', (tester) async {
      final h = await SpaceHarness.load(tester);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
      final was = PluginSync.instance;
      addTearDown(() => PluginSync.instance = was);
      final sync = PluginDevice(FakeRecord())..open();
      PluginSync.instance = sync;
      final app = AppState()..set('inbox_on_slack', 'off')..set('inbox_on_messenger', 'off');
      final helper = _Helper()..answer = (r) => {'linked': true, 'me': '1', 'name': 'Matt'};
      final slack = AccountHelper(slackService, link: () async => helper.lines, folder: '${dir.path}/c-slack'), messenger = AccountHelper(messengerService, link: () async => _Helper().lines, folder: '${dir.path}/c-messenger');
      Inbox.instance = Inbox.of([slack, messenger]);
      addInboxSettings();
      addTearDown(() => SettingsSources.remove(inboxSettingsSections));
      for (final n in [slack, messenger]) {
        n.listStore = app;
      }
      sync.switched('netslack', true);
      await h.shoot(tester, const SettingsSectionScreen('connections'), 'helper-phone-connections');
      Finder on(String id) => find.descendant(of: find.byKey(ValueKey('connection-$id')), matching: find.text('On your other devices, not on this one yet'));
      expect(on('slack'), findsOneWidget);
      expect(on('messenger'), findsNothing);

      // Switched off here, then signed in to here by hand: on again, by a newer line for the other devices to go by.
      sync.switched('netslack', false);
      await tester.runAsync(() => slack.start(app));
      final done = openInboxSignIn(tester.element(find.byKey(const ValueKey('connection-slack'))), slack);
      await h.again(tester, 'helper-phone-connections-window');
      await tester.tap(find.byKey(const ValueKey('helper-agree')));
      await h.again(tester, 'helper-phone-connections-waits');
      expect(sync.saidOn('netslack'), isFalse);
      await tester.runAsync(() => slack.signInSynced(const SyncedSignIn({'d': 'xoxd-1', 'token': 'xoxc-1'}, at: 1)));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await done;
      expect(sync.saidOn('netslack'), isTrue);
      await tester.pump(const Duration(seconds: 7));
      await sync.close();
    });

    testWidgets('X waits the same way, then asks for its passcode alone; a sign-in that is there already is offered first', (tester) async {
      final h = await SpaceHarness.load(tester);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
      SyncedSignIn? kept;
      final n = AccountHelper(xService, link: () async => _Helper().lines, folder: '${dir.path}/phone-x');
      await tester.runAsync(() => n.start(AppState()));
      await h.shoot(tester, HelperSignInScreen(network: n, synced: () async => kept), 'helper-phone-x-warning');
      await tester.tap(find.byKey(const ValueKey('helper-agree')));
      await h.again(tester, 'helper-phone-x');
      expect(find.byKey(const ValueKey('helper-waits')), findsOneWidget);
      expect(find.byKey(const ValueKey('helper-passcode')), findsNothing);
      kept = const SyncedSignIn({'auth_token': 'a', 'ct0': 'c'}, at: 1);
      n.waitsForPasscode = true;
      await h.again(tester, 'helper-phone-x-came');
      expect(find.byKey(const ValueKey('helper-passcode')), findsOneWidget);
      expect(find.byKey(const ValueKey('helper-waits')), findsNothing);

      final slack = AccountHelper(slackService, link: () async => _Helper().lines, folder: '${dir.path}/phone-slack');
      await tester.runAsync(() => slack.start(AppState()));
      await h.shoot(tester, HelperSignInScreen(key: UniqueKey(), network: slack, synced: () async => const SyncedSignIn({'d': 'xoxd-1', 'token': 'xoxc-1'}, at: 1)), 'helper-phone-kept-warning');
      await tester.tap(find.byKey(const ValueKey('helper-agree')));
      await h.again(tester, 'helper-phone-kept');
      expect(find.byKey(const ValueKey('helper-synced-sign-in')), findsOneWidget);
      expect(find.byKey(const ValueKey('helper-waits')), findsOneWidget);
    });
  });

  testWidgets('X, signed in to on another device, asks for its passcode alone, and offers the other ways', (tester) async {
    final h = await SpaceHarness.load(tester);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    final helper = _Helper();
    final n = AccountHelper(xService, link: () async => helper.lines, folder: '${dir.path}/x');
    await tester.runAsync(() => n.start(AppState()));
    n.waitsForPasscode = true;
    await h.shoot(tester, HelperSignInScreen(network: n, synced: () async => const SyncedSignIn({'auth_token': 'a', 'ct0': 'c'}, at: 1, agent: 'Browser/1')), 'helper-x-passcode');
    expect(find.byKey(const ValueKey('helper-agree')), findsNothing, reason: 'agreed to where it was signed in to');
    expect(find.text('Use the sign-in you have'), findsOneWidget);
    expect(find.byKey(const ValueKey('helper-pasted')), findsNothing);
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('helper-passcode')), matching: find.byType(EditableText)), '1234');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('helper-synced-sign-in')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    final asked = helper.asked.lastWhere((r) => r['op'] == 'sign_in');
    expect((asked['cookies'], asked['passcode'], asked['agent']).toString(), '({auth_token: a, ct0: c}, 1234, Browser/1)');
    await tester.pump(const Duration(seconds: 7));

    // Another way, for a person who would rather: the ways there have always been.
    n.waitsForPasscode = false;
    final again = AccountHelper(xService, link: () async => _Helper().lines, folder: '${dir.path}/x2');
    await tester.runAsync(() => again.start(AppState()));
    again.waitsForPasscode = true;
    await h.shoot(tester, HelperSignInScreen(key: UniqueKey(), network: again, synced: () async => const SyncedSignIn({'auth_token': 'a', 'ct0': 'c'}, at: 1)), 'helper-x-passcode-2');
    await tester.ensureVisible(find.byKey(const ValueKey('helper-another-way')));
    await tester.tap(find.byKey(const ValueKey('helper-another-way')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('helper-pasted')), findsOneWidget);
  });
}
