// The banner that says a new version is ready (lib/ui/shell/update_banner.dart), across the window on a computer. Covers each
// step from Update now to Relaunch now, and the places it stays out of. On a phone it is a card in the list.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/link/link.dart';
import 'package:ghost_messaging/desktop/main.dart';
import 'package:ghost_messaging/desktop/remote.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/desktop/ui/desk_title_bar.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/shell/update_banner.dart';
import 'package:ghost_messaging/ui/shell/window_chrome.dart' show MacChrome;

import '../../support/drawn_ink.dart';
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

class _Store implements LinkStore {
  @override
  Future<PairedPhone?> load() async => null;
  @override
  Future<void> save(PairedPhone phone) async {}
  @override
  Future<void> clear() async {}
}

/// On a computer, a newer Uplink is told in one banner across the whole window, under the title strip, whichever page is
/// open (lib/ui/shell/update_banner.dart, UpdateUnder); on a phone, in the card at the top of the list, as before.
void main() {
  const ready = UpdateState(phase: 'ready', available: '0.14.12');
  final banner = find.byKey(const ValueKey('update-banner'));
  final strip = find.byKey(const ValueKey('desk-title-bar'));

  tearDown(() => UpdateNotice.instance.debugSet(const UpdateState()));

  Future<void> say(WidgetTester tester, UpdateState u) async {
    UpdateNotice.instance.debugSet(u);
    await settle(tester);
  }

  /// The computer's whole app (lib/desktop/main.dart), on its own; with its title strip, or under the system's own.
  Future<AppState> open(WidgetTester tester, {Size size = const Size(1280, 800), String theme = 'dark', bool titled = true}) async {
    final dir = Directory.systemTemp.createTempSync('ghost-update-banner');
    final had = MacChrome.stripEnabled;
    final calls = Sms.calls;
    MacChrome.stripEnabled = titled;
    addTearDown(() {
      MacChrome.stripEnabled = had;
      Sms.calls = calls;
      Sms.standalone = false;
      DeskTitleBar.setup.value = false;
      dir.deleteSync(recursive: true);
    });
    tester.view.physicalSize = size * 2.0;
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final sheet = (await SpaceHarness.load(tester)).sheet;
    late final StandaloneCalls own;
    await tester.runAsync(() => (own = StandaloneCalls(Directory('${dir.path}/standalone'), keychain: false)).load());
    Sms.calls = own;
    Sms.standalone = true;
    await tester.runAsync(() => Me.instance.start(MemoryMeStore()..set('me_username', 'matt'), ValueNotifier(0), () => null));
    addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
    final store = DeskStore(dir, keychain: false);
    final link = PhoneLink(store: _Store(), name: 'Test Mac', app: '0.14.11');
    final state = AppState()..setTheme(theme);
    await tester.pumpWidget(DesktopApp(sheet: sheet, state: state, link: link, calls: LinkCalls(link, store), store: store));
    await settle(tester);
    return state;
  }

  for (final theme in ['dark', 'light']) {
    testWidgets('one banner across the window under the title strip, over every page, and gone with its cross ($theme)', (tester) async {
      final state = await open(tester, theme: theme);
      final shell = find.byType(AppShell);
      expect(banner, findsNothing);
      expect(tester.getRect(shell).top, tester.getRect(strip).bottom);

      await say(tester, ready);
      void across() {
        final at = tester.getRect(banner);
        expect(at.left, 0);
        expect(at.width, 1280, reason: 'over the rail, the list and the page alike');
        expect(at.top, tester.getRect(strip).bottom);
        expect(find.text('Uplink 0.14.12 is ready'), findsOneWidget, reason: 'said once');
        expect(find.text('Relaunch now'), findsOneWidget);
        expect(tester.getRect(shell).top, at.bottom, reason: 'the app moves down, nothing is covered');
        expect(tester.getRect(shell).bottom, 800);
      }

      across();
      (await Drawn.of(tester, tester.element(find.byType(DesktopApp)))).keep('build/update-banner/list-$theme.png');
      tester.state<AppShellState>(shell).settings('appearance');
      await settle(tester);
      across();
      (await Drawn.of(tester, tester.element(find.byType(DesktopApp)))).keep('build/update-banner/settings-$theme.png');
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('update-banner-close')));
      await settle(tester);
      expect(banner, findsNothing);
      expect(state.choice('update_dismissed', ''), '0.14.12');
      expect(tester.getRect(shell).top, tester.getRect(strip).bottom);
      await say(tester, const UpdateState(phase: 'ready', available: '0.14.13'));
      expect(banner, findsOneWidget, reason: 'back for the next version');
    });
  }

  testWidgets('not over a video or a call at full screen, nor over signing up', (tester) async {
    await open(tester);
    await say(tester, ready);
    for (final (on, off) in <(VoidCallback, VoidCallback)>[
      (() => MacChrome.covered.value = true, () => MacChrome.covered.value = false),
      (() => MacChrome.onboarding.value = 1, () => MacChrome.onboarding.value = 0),
      (() => DeskTitleBar.setup.value = true, () => DeskTitleBar.setup.value = false),
    ]) {
      addTearDown(off);
      on();
      await tester.pump();
      expect(banner, findsNothing, reason: 'gone at once');
      off();
      await tester.pump();
      expect(banner, findsOneWidget);
    }
  });

  testWidgets('one found while the window is in use waits for a page to open or the window to come to the front', (tester) async {
    await open(tester);
    final notice = UpdateNotice.instance;
    final under = find.byType(AppShell);
    final at = tester.getRect(under);
    notice.debugHear(const UpdateState(phase: 'ready', available: '0.14.13'));
    await settle(tester);
    expect(banner, findsNothing);
    expect(tester.getRect(under), at, reason: 'nothing moves under the pointer');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(find.text('Uplink 0.14.13 is ready'), findsOneWidget);
    // What stands there already goes on by itself.
    notice.debugHear(const UpdateState(phase: 'ready', available: '0.14.14'));
    await settle(tester);
    expect(find.text('Uplink 0.14.14 is ready'), findsOneWidget);

    notice.dismiss(AppState.of(tester.element(under)));
    await settle(tester);
    expect(banner, findsNothing);
    notice.debugHear(const UpdateState(phase: 'ready', available: '0.14.15'));
    await settle(tester);
    expect(banner, findsNothing);
    UpdateWatch().didPush(PageRouteBuilder<void>(pageBuilder: (_, _, _) => const SizedBox()), null);
    await settle(tester);
    expect(find.text('Uplink 0.14.15 is ready'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a narrow window: its whole width, the name left out, everything on one line', (tester) async {
    await open(tester, size: const Size(400, 700));
    await say(tester, ready);
    expect(tester.getRect(banner).width, 400);
    expect(find.text('0.14.12 is ready'), findsOneWidget);
    final words = tester.getRect(find.text('0.14.12 is ready')), act = tester.getRect(find.text('Relaunch now'));
    expect(act.center.dy, closeTo(words.center.dy, 1));
    expect(act.right, lessThan(tester.getRect(find.byKey(const ValueKey('update-banner-close'))).left));
    expect(tester.takeException(), isNull);
    (await Drawn.of(tester, tester.element(find.byType(DesktopApp)))).keep('build/update-banner/narrow.png');
  });

  testWidgets('with no title strip of the app\'s own (Linux) it is at the window\'s top', (tester) async {
    await open(tester, titled: false);
    await say(tester, ready);
    expect(tester.getRect(banner).topLeft, Offset.zero);
    expect(tester.getRect(banner).width, 1280);
    expect(tester.getRect(find.byType(AppShell)).top, tester.getRect(banner).bottom);
  });

  testWidgets('each state: Update now asks for it, a percentage and a bar while it comes, Relaunch now installs it; right to left too', (tester) async {
    final sheet = await loadSheet(tester);
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      calls.add(call.method);
      return null;
    });
    await pumpScreen(tester, sheet, const UpdateUnder(child: SizedBox.expand()), AppState(), size: const Size(1280, 800), platform: 'desktop', direction: TextDirection.rtl);
    final act = find.byKey(const ValueKey('update-banner-act'));
    final cross = find.byKey(const ValueKey('update-banner-close'));

    await say(tester, const UpdateState(phase: 'available', available: '0.14.12', auto: false));
    expect(find.text('Uplink 0.14.12 is out'), findsOneWidget);
    expect(tester.getRect(find.text('Update now')).right, lessThan(tester.getRect(find.text('Uplink 0.14.12 is out')).left), reason: 'read from the right');
    expect(tester.getRect(cross).left, lessThan(20));
    await tester.tap(act);
    expect(calls, contains('updateCheck'));

    await say(tester, const UpdateState(phase: 'downloading', available: '0.14.12', auto: false, progress: 0.4));
    expect(find.text('Getting Uplink 0.14.12 · 40%'), findsOneWidget);
    expect(act, findsNothing);
    final bar = tester.getRect(find.descendant(of: banner, matching: find.byType(FractionallySizedBox)).first);
    expect(bar.bottom, tester.getRect(banner).bottom);

    await say(tester, const UpdateState(phase: 'installing', available: '0.14.12'));
    expect(find.text('Installing Uplink 0.14.12…'), findsOneWidget);
    expect(act, findsNothing);

    await say(tester, ready);
    await tester.tap(act);
    expect(calls, contains('updateInstall'));

    for (final phase in ['available', 'downloading', 'failed', 'idle']) {
      await say(tester, UpdateState(phase: phase, available: '0.14.12', auto: true, canInstall: true));
      expect(banner, findsNothing, reason: '$phase, fetched by itself');
    }
  });

  testWidgets('a downloaded phone update opens install permission when Android requires it', (tester) async {
    final sheet = await loadSheet(tester);
    final actions = <String>[];
    var allowed = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'update') return {'phase': 'ready', 'available': '1.0.3', 'canInstall': allowed};
      if (['allowInstalls', 'updateInstall', 'updateCheck'].contains(call.method)) actions.add(call.method);
      return null;
    });
    await pumpScreen(tester, sheet, const Center(child: UpdateCard()), AppState());
    await settle(tester);
    expect(find.text('Uplink 1.0.3 is ready'), findsOneWidget);
    expect(UpdateNotice.instance.update.canInstall, isFalse);
    final act = find.byKey(const ValueKey('update-card-act'));
    await tester.tap(act);
    await tester.pump();
    expect(actions, ['allowInstalls']);

    Future<void> returnFromSettings() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
    }

    await returnFromSettings();
    expect(find.text('Open settings'), findsOneWidget);
    await tester.tap(find.text('Uplink 1.0.3 is ready'));
    await tester.pump();
    expect(actions, ['allowInstalls', 'allowInstalls']);
    allowed = true;
    await returnFromSettings();
    expect(find.text('Open settings'), findsNothing);
    await tester.tap(find.text('Relaunch now'));
    await tester.pump();
    expect(actions, ['allowInstalls', 'allowInstalls', 'updateInstall']);
  });

  testWidgets('on a phone, the card at the top of the list, as before', (tester) async {
    final sheet = await loadSheet(tester);
    ListPhone([ListPhone.conversation(1, '+15551230001', 'See you at 7', name: 'Maya Chen')]).install();
    await pumpScreen(tester, sheet, const AppShell(), AppState()..set(NavStyle.pref, NavStyle.dock.name));
    await say(tester, ready);
    expect(banner, findsNothing);
    expect(find.descendant(of: find.byType(UpdateCard), matching: find.text('Uplink 0.14.12 is ready')), findsOneWidget);
    expect(find.text('Relaunch now'), findsOneWidget);
    expect(tester.getSize(find.byType(UpdateCard)).width, 412);
    final progress = find.descendant(of: find.byType(UpdateCard), matching: find.byType(FractionallySizedBox));
    expect(progress, findsNothing);
    for (final fraction in <double?>[null, 0.4, 1.0]) {
      await say(tester, UpdateState(phase: 'downloading', available: '0.14.13', auto: false, progress: fraction));
      expect(tester.widget<FractionallySizedBox>(progress).widthFactor, fraction ?? 0.04);
      expect(find.text('Relaunch now'), findsNothing);
    }
    await say(tester, const UpdateState(phase: 'installing', available: '0.14.13'));
    expect(progress, findsNothing);
  });
}
