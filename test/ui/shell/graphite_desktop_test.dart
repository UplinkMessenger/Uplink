// The Graphite look on a computer: the launch wait, the sidebar and its menus, tabs, selection and hover. The rules
// behind it are in lib/kit/graphite.dart.

import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/desktop/ui/launch_splash.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/kit/graphite.dart';
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/settings/settings.dart' show SettingsScreen;
import 'package:ghost_messaging/ui/chat/conversations.dart' show ConversationsScreen;
import 'package:ghost_messaging/ui/circles/circle_screen.dart' show showCircleMenu;
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/plugins/ui.dart';
import 'package:ghost_messaging/ui/circles/circle_list.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/inbox/inbox_selector.dart';
import 'package:glacier/glacier.dart';
import '../../support/circle_sample.dart';
import '../../studio/fixtures.dart' show SampleChat, WorkspaceFixture;
import '../../studio/network_selector.dart';
import '../../support/list_harness.dart';

class _ConnectingChat extends SampleChat {
  _ConnectingChat() : super('signal', 'Signal', 2, 'Signal message', 5);
  InboxState phase = InboxState.signingIn;
  @override
  InboxState get state => phase;

  void transition(InboxState next) {
    phase = next;
    notifyListeners();
  }
}

void main() {
  testWidgets('a restored desktop waits for rooms, account data and history just once', (tester) async {
    ListPhone([]).install();
    final app = AppState()..set(Account.desktopSyncKey, 'history');
    final step = ValueNotifier<SplashStep>((words: 'Starting Uplink', progress: null));
    final local = Completer<void>(), cloud = Completer<void>();
    var finished = false;
    final run = waitForDesktopSync(app, step, local: local.future, account: cloud.future).then((_) => finished = true);
    expect(step.value.words, 'Syncing your account…');
    local.complete();
    await tester.pump();
    expect(finished, isFalse);
    cloud.complete();
    await tester.pump();
    expect(step.value.words, 'Syncing messages…');
    expect(finished, isFalse);
    app.setFlag('history_done', true);
    await run;
    expect(finished, isTrue);
    expect(app.choice(Account.desktopSyncKey, ''), isEmpty);
    step.value = (words: 'Starting Uplink', progress: null);
    await waitForDesktopSync(app, step, local: Completer<void>().future, account: Completer<void>().future);
    expect(step.value.words, 'Starting Uplink');
  });

  testWidgets('an offline peer does not block startup or interrupt a late sync', (tester) async {
    ListPhone([]).install();
    final app = AppState()..set(Account.desktopSyncKey, 'history');
    final step = ValueNotifier<SplashStep>((words: '', progress: null));
    final cloud = Completer<void>();
    final run = waitForDesktopSync(app, step, local: Future.value(), account: cloud.future);
    await tester.pump(const Duration(seconds: 16));
    await run;
    expect(app.choice(Account.desktopSyncKey, ''), isEmpty);
    expect(app.flag('history_done', fallback: false), isFalse);
    step.dispose();
    cloud.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the Circle menu opens under the trailing edge of the title inside the sidebar', (tester) async {
    ListPhone([]).install();
    await pumpScreen(tester, await loadSheet(tester), Padding(
      padding: const EdgeInsets.only(top: 41, left: 69),
      child: Align(alignment: Alignment.topLeft, child: SizedBox(width: 314, child: Builder(builder: (context) {
        return CircleList(view: sampleCircleView(wide: true, onMenuAt: (at) => showCircleMenu(context, sampleCircle, anchor: at)));
      }))),
    ), AppState()..setTheme('dark'), platform: 'desktop', theme: 'dark', size: const Size(1100, 680));
    final title = tester.getRect(find.byType(TreeTitle));
    await tester.tapAt(Offset(title.right - 18, title.center.dy));
    await settle(tester);
    final menu = tester.getRect(find.byKey(const ValueKey('choice-menu')));
    expect(menu.right, closeTo(title.right, .1));
    expect(menu.top, closeTo(title.bottom + 4, .1));
    expect(find.text('Circle settings'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('away is solid amber while busy still carries the dash', (tester) async {
    ListPhone([]).install();
    await pumpScreen(tester, await loadSheet(tester), const Row(children: [
      PresenceDot(presence: InboxPresence(network: 'Uplink', away: true), size: 14),
      PresenceDot(presence: InboxPresence(network: 'Uplink', busy: true), size: 14),
    ]), AppState());
    final away = tester.widget<Container>(find.byKey(const ValueKey('presence-away')));
    expect((away.decoration as BoxDecoration).color, const Color(0xfff0b232));
    expect(away.child, isNull);
    expect(tester.widget<Container>(find.byKey(const ValueKey('presence-busy'))).child, isNotNull);
  });

  testWidgets('Graphite keeps circle creation and joining in the single New menu', (tester) async {
    ListPhone([]).install();
    final state = AppState()..setTheme('dark')..set(NavStyle.pref, NavStyle.rail.name);
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), state,
        size: const Size(1100, 800), platform: 'desktop', theme: 'dark');
    await settle(tester);
    expect(find.byKey(const ValueKey('rail-add-circle')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('rail-new')));
    await settle(tester);
    expect(find.text('New circle'), findsOneWidget);
    expect(find.text('Join a circle by link'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (platform, width) in [('desktop', 1000.0), ('mobile', 360.0)]) {
    testWidgets('workspace networks, enabled sign-ins and reconnects keep their tabs on $platform', (tester) async {
      ListPhone([ListPhone.conversation(1, '+15550202', 'Hi', name: 'Aria')]).install();
      final state = AppState()
        ..setTheme('dark')
        ..set('inbox_on_signal', 'on')
        ..set(NavStyle.pref, NavStyle.rail.name);
      final orbit = WorkspaceFixture(true);
      // A previous platform's snapshot would start real isolate I/O inside
      // the next widget test's fake clock. Each install starts empty.
      final folder = Directory.systemTemp.createTempSync('graphite-discord-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final discord = AccountHelper(discordService, link: () async => orbit.lines, folder: folder.path);
      final signal = _ConnectingChat();
      final networks = [discord, signal, SampleChat('messenger', 'Messenger', 1, 'Hi!', 3)];
      Inbox.instance = Inbox.of(networks);
      addTearDown(() {
        discord.dispose();
        Inbox.instance = null;
      });
      for (final n in networks) {
        n.listStore = state;
        await n.start(state);
      }
      await pumpScreen(tester, await loadSheet(tester), const AppShell(), state, platform: platform, theme: 'dark', size: Size(width, 800));
      Finder tab(String name) => find.byKey(ValueKey('selector-split-$name'));
      expect(discord.workspaces, isNotEmpty);
      expect(tab('Discord'), findsOneWidget);
      expect(tab('Messenger'), findsOneWidget);
      await tester.tap(tab('Signal'));
      await settle(tester);
      expect(find.text('Aria'), findsNothing);
      signal.transition(InboxState.signedOut);
      await settle(tester);
      expect(tester.widget<GlacierPressable>(tab('Signal')).selected, isTrue);
      expect(find.text('Not signed in to Signal'), findsOneWidget);
      signal.transition(InboxState.ready);
      await settle(tester);
      expect(find.descendant(of: find.byType(ConversationsScreen), matching: find.text('Signal message')), findsOneWidget);
      await tester.tap(tab('Discord'));
      await settle(tester);
      expect(tester.widget<GlacierPressable>(tab('Discord')).selected, isTrue);
      final messages = tester.getRect(find.byType(ConversationsScreen));
      await tester.tap(find.byKey(const ValueKey('rail-settings')));
      await settle(tester);
      expect(tester.getRect(find.byType(SettingsScreen)).right, closeTo(messages.right, .1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('desktop circle scroll has one fixed viewport even with a partly collapsed banner', (tester) async {
    ListPhone([]).install();
    await pumpScreen(tester, await loadSheet(tester), CircleList(view: sampleCircleView(wide: true)),
        AppState()..setTheme('dark'), platform: 'desktop', theme: 'dark', size: const Size(320, 430));
    final position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    double height() => tester.getSize(find.byKey(const ValueKey('circle-banner-strip'))).height;
    final full = height();
    final viewport = position.viewportDimension;
    final limit = position.maxScrollExtent;
    expect(limit, greaterThan(64));
    position.jumpTo(26);
    await settle(tester);
    expect(height(), closeTo(full - 26, .1));
    expect(position.viewportDimension, viewport);
    expect(position.maxScrollExtent, limit);
    position.pointerScroll(2000);
    await settle(tester);
    final bottom = height();
    for (var i = 0; i < 8; i++) {
      position.pointerScroll(10);
      await tester.pump(const Duration(milliseconds: 16));
      expect(position.pixels, position.maxScrollExtent);
      expect(height(), bottom);
    }
    position.pointerScroll(-2000);
    await settle(tester);
    expect(height(), full);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Graphite softens structural lines without dimming focus or changing widths', (tester) async {
    final sheet = await loadSheet(tester);
    final page = Tokens.root(sheet, attrs: {'platform': 'desktop', 'theme': 'dark'});
    final side = page.child(classes: {'app-side'});
    final rail = page.child(classes: {'app-side', 'app-rail'});
    final list = side.child(classes: {'settingsGraphiteList'});
    final detail = page.child(classes: {'settingsGraphiteDetail'});
    final card = detail.child(classes: {'setk__card'});
    for (final scope in [page, side, rail, list, detail, card]) {
      for (final token in ['app-rule', 'glacier-border', 'glacier-border-subtle', 'glacier-glass-border']) {
        expect(scope.color(token).a, closeTo(.5, .005), reason: '${scope.classes} $token');
      }
    }
    expect(rail.color('app-rail-rule').a, closeTo(.5, .005));
    expect(page.color('app-graphite-edge').a, closeTo(.5, .005));
    expect(page.color('app-card-rule').a, closeTo(.045, .005));
    expect(page.color('glacier-focus-ring').a, 1);
    expect(page.color('app-graphite-unread').a, 1);
    expect(page.len('glacier-hairline'), 1);
    final phone = Tokens.root(sheet, attrs: {'platform': 'mobile', 'theme': 'dark'});
    expect(phone.graphite, isTrue);
    for (final token in ['app-rule', 'app-paper', 'app-graphite-selection', 'app-graphite-unread']) {
      expect(phone.color(token), page.color(token), reason: token);
    }
  });

  testWidgets('a mouse hover is drawn only by the control, including on Playful', (tester) async {
    ListPhone([]).install();
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Center(
        child: GlacierPressable(
          onPressed: () {},
          builder: (context, state) => SizedBox.square(dimension: 48, child: Text(state.hovered ? 'Here' : 'Out')),
        ),
      ),
      AppState()..setMotion('playful'),
      platform: 'desktop',
      theme: 'dark',
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byType(GlacierPressable)));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Here'), findsOneWidget);
    final overlay = find.descendant(
      of: find.byType(GlacierPressable),
      matching: find.byWidgetPredicate((w) => w is CustomPaint && w.foregroundPainter != null),
    );
    expect(overlay, findsNothing);
    await mouse.removePointer();
  });

  testWidgets('Graphite shares one selection across the local and network groups', (tester) async {
    ListPhone([ListPhone.conversation(1, '+15550202', 'Hi', name: 'Aria')]).install();
    final state = AppState()
      ..setTheme('dark')
      ..set(NavStyle.pref, NavStyle.rail.name);
    final networks = [
      SampleChat('whatsapp', 'WhatsApp', 1, 'WhatsApp message', 4),
      SampleChat('signal', 'Signal', 2, 'Signal message', 5),
      SampleChat('telegram', 'Telegram', 6, 'Telegram message', 6),
    ];
    Inbox.instance = Inbox.of(networks);
    addTearDown(() => Inbox.instance = null);
    for (final n in networks) {
      await n.start(state);
    }
    await pumpScreen(
      tester,
      await loadSheet(tester),
      const AppShell(),
      state,
      platform: 'desktop',
      theme: 'dark',
      size: const Size(1150, 800),
    );
    await settle(tester);
    Finder key(String name) => find.byKey(ValueKey(name));
    Finder tab(String name) => key('selector-split-$name');
    final local = tester.getRect(key('inbox-sections'));
    final remote = tester.getRect(key('inbox-networks'));
    expect(local.height, 40);
    expect(remote.left - local.right, closeTo(7, .01));
    expect(tester.getRect(tab('Filter')).left - remote.right, closeTo(7, .01));
    expect(tester.getSize(tab('Filter')), const Size.square(40));
    expect(find.byType(SplitInboxSelector), findsOneWidget);
    String heading() {
      final page = find.descendant(of: find.byType(ConversationsScreen), matching: find.byType(GhostPage));
      return (tester.widget<GhostPage>(page).titleWidget as Text).data!;
    }
    expect(heading(), 'Messages');
    expect(find.byWidgetPredicate((w) => w is IconTap && w.label == 'New message' && w.icon == Lucide.squarePen), findsOneWidget);
    await tester.tap(tab('Codes'));
    await settle(tester);
    expect(heading(), 'Codes');
    tester.widget<GlacierPressable>(tab('Codes')).focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(tester.widget<GlacierPressable>(tab('WhatsApp')).selected, isTrue);
    expect(heading(), 'WhatsApp');
    expect(tester.widget<GlacierPressable>(tab('Codes')).selected, isFalse);
    // The dashboard beside the list can show the same sender and snippet.
    Finder inList(String text) => find.descendant(of: find.byType(ConversationsScreen), matching: find.text(text));
    expect(inList('Sam Rivera'), findsOneWidget);
    await tester.tap(tab('Messages'));
    await settle(tester);
    expect(heading(), 'Messages');
    expect(inList('Aria'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the selector playground drives the real inbox and retains the original control', (tester) async {
    ListPhone([ListPhone.conversation(1, '+15550202', 'Checking in', name: 'Aria')]).install();
    final state = AppState()
      ..setTheme('dark')
      ..set(NavStyle.pref, NavStyle.rail.name);
    final networks = [
      SampleChat('whatsapp', 'WhatsApp', 1, 'WhatsApp message', 4),
      SampleChat('signal', 'Signal', 2, 'Signal message', 5),
      SampleChat('telegram', 'Telegram', 6, 'Telegram message', 6),
    ];
    Inbox.instance = Inbox.of(networks);
    addTearDown(() => Inbox.instance = null);
    for (final n in networks) {
      await n.start(state);
    }
    await pumpScreen(
      tester,
      await loadSheet(tester),
      const SelectorPlayground(),
      state,
      platform: 'desktop',
      theme: 'dark',
      size: const Size(1280, 830),
    );
    await settle(tester);
    Finder key(String name) => find.byKey(ValueKey(name));
    Future<void> press(Finder item) async {
      await tester.ensureVisible(item);
      await tester.tap(item);
      await settle(tester);
    }

    for (final look in Treatment.values) {
      await press(key('pick-${look.name}'));
      expect(key('selector-${look.name}-Messages'), findsNWidgets(2));
    }
    await press(key('selector-line-Signal'));
    expect(find.text('Zoe Ellis'), findsOneWidget);
    expect(find.text('Aria'), findsNothing);
    await press(find.text('Mono'));
    await press(find.text('20 px'));
    await press(find.text('36 px'));
    await press(find.text('Original'));
    final tabs = tester.widget<SectionTabs>(find.byType(SectionTabs));
    expect(tabs.marks.length, 3);
    expect(tabs.chosen, '*inbox-signal');
    await press(find.text('Reset'));
    await press(key('selector-split-Messages').first);
    expect(find.text('Aria'), findsOneWidget);
    await press(key('selector-dot-Filter'));
    expect(find.text('Personal & other'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
