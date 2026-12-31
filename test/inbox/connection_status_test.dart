// How each network's connection stands on Settings › Connections and on its own page (lib/ui/inbox/connection_status.dart).
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/connection_check.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/inbox/connect_apps.dart';
import 'package:ghost_messaging/ui/inbox/connection_status.dart';
import 'package:ghost_messaging/ui/inbox/gm_web_screen.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';

import '../support/list_harness.dart';
import 'inbox_screens_test.dart' show FakeNetwork;

class _Net extends FakeNetwork {
  _Net(String id, String name, this.answer, {super.official, this.account = '@matt'}) : super(id, name, const [], {});
  LinkAnswer answer;
  @override
  final String account;
  @override
  InboxState state = InboxState.ready;
  @override
  String? error;
  final asked = <bool>[];
  @override
  bool get canPing => true;
  @override
  bool get enabled => true;
  @override
  Future<LinkAnswer?> ping({bool now = false}) async {
    asked.add(now);
    return answer;
  }
}

LinkAnswer _well(int ms) => LinkAnswer(connected: true, answered: true, heard: DateTime.now(), took: Duration(milliseconds: ms));
const _gone = LinkAnswer(connected: false, answered: false);

Future<void> _fonts() async {
  for (final (name, file) in [('Inter Variable', 'assets/fonts/InterVariable-latin.ttf'), ('Arimo', 'assets/fonts/ArimoVariable.ttf')]) {
    await (FontLoader(name)..addFont(File(file).readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)))).load();
  }
}

void main() {
  setUpAll(_fonts);
  late List<_Net> nets;
  late ConnectionCheck before;
  late DateTime now;
  var online = true;
  _Net net(String id) => nets.firstWhere((n) => n.id == id);

  setUp(() {
    ListPhone(const []).install();
    online = true;
    now = DateTime.now();
    nets = [
      _Net('telegram', 'Telegram', _well(38), official: true),
      _Net('signal', 'Signal', _well(61), official: true, account: '+1 555 0100'),
      _Net('whatsapp', 'WhatsApp', const LinkAnswer(connected: false, answered: false, held: 'WhatsApp has paused this account for 2 hours.'), account: '+1 555 0100'),
      _Net('discord', 'Discord', _well(44)),
      _Net('slack', 'Slack', _gone, account: 'matt'),
      _Net('teams', 'Teams', const LinkAnswer(connected: true, answered: false), account: 'Matt'),
      _Net('instagram', 'Instagram', _well(52), account: 'matt'),
    ];
    Inbox.instance = Inbox.of(nets);
    before = ConnectionCheck.instance;
    ConnectionCheck.instance = ConnectionCheck(now: () => now, online: () async => online)..follow(() => nets);
    addInboxSettings();
  });
  tearDown(() {
    SettingsSources.remove(inboxSettingsSections);
    ConnectionCheck.instance.dispose();
    ConnectionCheck.instance = before;
    Inbox.instance = null;
  });

  Finder inRow(String id, Finder f) => find.descendant(of: find.byKey(ValueKey('connection-$id')), matching: f);

  for (final device in [NativeClient.android, NativeClient.iphone, NativeClient.browser]) {
    testWidgets('only Android offers direct Google Messages on mobile and web ($device)', (tester) async {
      final previous = NativeClient.overrideForTest;
      NativeClient.overrideForTest = device;
      addTearDown(() => NativeClient.overrideForTest = previous);
      Inbox.instance = Inbox.of([]);
      await pumpScreen(tester, await loadSheet(tester), const SettingsSectionScreen('connections'), AppState());
      await settle(tester);
      final row = inRow('gmessages', find.text('Google Messages'));
      if (device == NativeClient.android) {
        expect(row, findsOneWidget);
        await tester.tap(row);
        await settle(tester);
        expect(find.byType(GmWebScreen), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      } else {
        expect(row, findsNothing);
      }
    });
  }

  Future<void> shoot(WidgetTester tester, String name) async {
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('shots/$name.png'));
  }

  testWidgets('a row whose connection isn\'t well says so, and follows it', (tester) async {
    final sheet = await loadSheet(tester);
    for (final (platform, size, theme) in [('mobile', const Size(412, 1000), 'light'), ('mobile', const Size(412, 1000), 'dark'), ('desktop', const Size(900, 860), 'dark')]) {
      net('slack').answer = _gone;
      now = now.add(const Duration(minutes: 10));
      await tester.pumpWidget(const SizedBox());
      await pumpScreen(tester, sheet, const SettingsSectionScreen('connections'), AppState()..setTheme(theme), size: size, platform: platform, theme: theme);
      await tester.pump(const Duration(milliseconds: 400));
      // Opened, each was asked.
      expect(net('telegram').asked, isNotEmpty);
      expect(inRow('telegram', find.byKey(const ValueKey('link-up'))), findsNothing);
      expect(inRow('whatsapp', find.text('Paused')), findsOneWidget);
      expect(inRow('teams', find.text('Not answering')), findsOneWidget);
      expect(find.text('4 of 7 connected'), findsOneWidget);
      expect(find.text('Checked just now'), findsOneWidget);
      // Lost since the last platform's turn: long enough to say so.
      ConnectionCheck.instance.said(net('discord'), false);
      await tester.pump();
      expect(inRow('discord', find.text('Reconnecting…')), findsOneWidget);
      expect(find.text('3 of 7 connected'), findsOneWidget);
      await shoot(tester, 'connections-$platform-$theme');
      ConnectionCheck.instance.said(net('discord'), true);
      await tester.pump();
      expect(inRow('discord', find.text('Reconnecting…')), findsNothing);
      expect(find.text('4 of 7 connected'), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Check now asks each service itself', (tester) async {
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const SettingsSectionScreen('connections'), AppState(), size: const Size(412, 1000), platform: 'mobile', theme: 'light');
    await tester.pump(const Duration(milliseconds: 400));
    expect(net('slack').asked, [false]);
    // Straight after the page asked by itself, too.
    net('slack').answer = _well(20);
    await tester.tap(find.byKey(const ValueKey('connection-check')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(net('slack').asked, [false, true]);
    expect(find.text('5 of 7 connected'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one that signed this device out says so, with why, and is not asked', (tester) async {
    final sheet = await loadSheet(tester);
    net('slack')
      ..state = InboxState.signedOut
      ..error = 'Slack signed this device out. Sign in again to carry on.';
    await pumpScreen(tester, sheet, const SettingsSectionScreen('connections'), AppState(), size: const Size(412, 1200), platform: 'mobile', theme: 'light');
    await tester.pump(const Duration(milliseconds: 400));
    expect(inRow('slack', find.text('Signed out')), findsOneWidget);
    expect(inRow('slack', find.textContaining('signed this device out')), findsOneWidget);
    expect(net('slack').asked, isEmpty);
    expect(find.textContaining('of 6 connected'), findsOneWidget);
    await shoot(tester, 'connections-signed-out');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a network\'s own page says what its state means', (tester) async {
    final sheet = await loadSheet(tester);
    Future<void> page(String id) async {
      await tester.pumpWidget(const SizedBox());
      await pumpScreen(tester, sheet, SettingsSectionScreen('inbox-$id', key: ValueKey(id)), AppState(), size: const Size(412, 700), platform: 'mobile', theme: 'light');
      await tester.pump(const Duration(milliseconds: 400));
    }

    final row = find.byType(LinkRow);
    Finder says(Object words) => find.descendant(of: row, matching: words is String ? find.text(words) : find.textContaining((words as RegExp).pattern));
    await page('telegram');
    expect(says('Connected'), findsOneWidget);
    expect(says('Answered just now'), findsOneWidget);
    await shoot(tester, 'connection-page-well');
    await page('teams');
    expect(says('Teams isn\'t answering right now. Uplink will keep trying.'), findsOneWidget);
    await page('whatsapp');
    expect(says('WhatsApp has paused this account for 2 hours.'), findsOneWidget);
    await page('slack');
    expect(says('Uplink is connecting to Slack.'), findsOneWidget);
    now = now.add(const Duration(minutes: 5));
    await page('slack');
    expect(says(RegExp('Uplink can\'t reach Slack')), findsOneWidget);
    await shoot(tester, 'connection-page-down');
    online = false;
    now = now.add(const Duration(minutes: 5));
    await page('slack');
    expect(says('Offline'), findsOneWidget);
    // Signal lets a device go whose phone nobody uses.
    net('signal').answer = const LinkAnswer(connected: true, answered: true, phoneIdle: true);
    await page('signal');
    expect(says(RegExp('hasn\'t been opened on your phone')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the Connect window\'s tiles say the same of each', (tester) async {
    final sheet = await loadSheet(tester);
    net('instagram')
      ..state = InboxState.signedOut
      ..error = 'Instagram signed this device out. Sign in again to carry on.';
    Finder inTile(String id, Finder f) => find.descendant(of: find.byKey(ValueKey('setup-app-$id')), matching: f);
    for (final theme in ['dark', 'light']) {
      await tester.pumpWidget(const SizedBox());
      net('slack').answer = _gone;
      now = now.add(const Duration(minutes: 10));
      net('telegram').asked.clear();
      await pumpScreen(tester, sheet, const ConnectWindow(), AppState()..setTheme(theme), size: const Size(900, 760), platform: 'desktop', theme: theme);
      await tester.pump(const Duration(milliseconds: 400));
      // Opened, each was asked, but nothing more of its service than that.
      expect(net('telegram').asked, [false]);
      for (final (id, words, state) in [
        ('telegram', 'Connected', 'up'),
        ('whatsapp', 'Paused', 'held'),
        ('teams', 'Not answering', 'silent'),
        ('slack', theme == 'dark' ? 'Connecting…' : 'Not connected', theme == 'dark' ? 'connecting' : 'down'),
        ('instagram', 'Signed out', 'out'),
      ]) {
        expect(inTile(id, find.text(words)), findsOneWidget, reason: '$id $words');
        expect(inTile(id, find.byKey(ValueKey('link-$state'))), findsOneWidget, reason: '$id $state');
      }
      ConnectionCheck.instance.said(net('discord'), false);
      await tester.pump();
      expect(inTile('discord', find.text('Reconnecting…')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await shoot(tester, 'connect-window-$theme');
      // Out of sight while a window over it is up.
      double shown() => tester.widget<AnimatedOpacity>(find.descendant(of: find.byType(ConnectWindow), matching: find.byType(AnimatedOpacity)).first).opacity;
      expect(shown(), 1);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
      unawaited(navigator.push(PageRouteBuilder<void>(opaque: false, pageBuilder: (_, _, _) => const SizedBox.expand())));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(shown(), 0);
      navigator.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(shown(), 1);
      ConnectionCheck.instance.said(net('discord'), true);
      net('slack').answer = _well(20);
      await ConnectionCheck.instance.checkAll(byHand: true);
      await tester.pump();
      expect(inTile('slack', find.text('Connected')), findsOneWidget);
      net('slack').answer = _gone;
      ConnectionCheck.instance.said(net('slack'), false);
    }
    await tester.pumpWidget(const SizedBox());
  });

  test('Settings\' search reads the rows as they stand', () async {
    await ConnectionCheck.instance.checkAll();
    expect(const LinksRow().findable, [('4 of 7 connected', 'Checked just now')]);
    expect(LinkRow(net('teams')).findable.single.$1, 'Not answering');
  });
}
