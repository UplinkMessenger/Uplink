// Editing the TL;DR page's layout: add, move, resize, undo and save, by mouse, touch and keyboard.
// It never reads or sends a message while editing. The grid's own rules are in test/tldr/tldr_layout_test.dart.
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/chat/scheduled.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/tldr/tldr_layout.dart';
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';
import 'package:ghost_messaging/ui/shell/shell.dart' show AppShell;
import 'package:ghost_messaging/ui/wallet/wallet_entry.dart';
import 'package:ghost_messaging/ui/wallet/wallet_home.dart' show WalletPlace;
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import '../../support/wallet_harness.dart' show MemoryVault;

import '../../support/drawn_ink.dart';
import '../../support/list_harness.dart';

Finder by(String name) => find.byKey(ValueKey('tldr-$name'));
Finder tile(String name) => by('widget-$name');

Future<void> press(WidgetTester tester, String name) async {
  await tester.ensureVisible(by(name));
  await tester.tap(by(name));
  await settle(tester);
}

class _PairedCalls implements SmsCalls {
  final phone = Sms.calls;
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) => phone.invokeMethod<T>(method, arguments);
}

class _TestPortfolio extends Wallet {
  _TestPortfolio() : super(vault: MemoryVault());
  int queries = 0;
  @override
  bool get ready => true;
  @override
  String? addressOn(WalletChain chain) => address;
  String? address = '0x1111111111111111111111111111111111111111';
  void changeAddress(String? next) {
    address = next;
    notifyListeners();
  }
  @override
  Future<BigInt?> balance(WalletChain chain, {WalletAsset? asset}) async {
    queries++;
    return BigInt.from(42000) * BigInt.from(10).pow(asset?.places ?? 18);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')
      ..addFont(rootBundle.load('assets/fonts/InterVariable-latin.ttf'));
    await loader.load();
  });
  late ListPhone phone;

  setUp(() {
    phone = ListPhone([])..install();
    Inbox.instance = Inbox.of([]);
  });
  tearDown(() {
    Scheduled.instance.reset();
    Inbox.instance = null;
  });

  Future<AppState> open(WidgetTester tester, {double width = 1024, double height = 840, bool rtl = false,
      AppState? app, double scale = 1, String theme = 'dark'}) async {
    final state = app ?? AppState();
    await pumpScreen(tester, await loadSheet(tester), Builder(builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: const TldrDashboard(),
    )), state, size: Size(width, height), platform: 'desktop', theme: theme,
      direction: rtl ? TextDirection.rtl : TextDirection.ltr);
    await settle(tester);
    return state;
  }

  testWidgets('wallet widgets stay private until revealed and send no balance to the layout', (tester) async {
    final old = Wallet.instance;
    final wallet = _TestPortfolio();
    Wallet.instance = wallet;
    addTearDown(() => Wallet.instance = old);
    final layout = TldrLayout.decode('[["walletBalances",0,0,6,5],["walletActions",6,0,6,5]]');
    final state = AppState()..set(TldrLayout.preference, layout.encode());
    await open(tester, app: state);
    expect(by('wallet-send'), findsOneWidget);
    expect(by('wallet-receive'), findsOneWidget);
    expect(by('wallet-stardust'), findsOneWidget);
    expect(wallet.queries, 0);
    await press(tester, 'wallet-eye');
    expect(wallet.queries, 4);
    expect(find.text('42,000'), findsNWidgets(4));
    expect(state.choice(TldrLayout.preference, ''), layout.encode());
    await press(tester, 'wallet-eye');
    expect(find.text('42,000'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('wallet tiles hide on background, clear on disconnect and route to the picker', (tester) async {
    final old = Wallet.instance;
    final wallet = _TestPortfolio();
    Wallet.instance = wallet;
    addTearDown(() => Wallet.instance = old);
    final state = AppState()..set(TldrLayout.preference, '[["walletBalances",0,0,6,5]]');
    await open(tester, app: state);
    await press(tester, 'wallet-eye');
    expect(find.text('42,000'), findsNWidgets(4));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(find.text('42,000'), findsNothing);
    await press(tester, 'wallet-eye');
    expect(find.text('42,000'), findsNWidgets(4));
    wallet.changeAddress('0x2222222222222222222222222222222222222222');
    await settle(tester);
    expect(find.text('42,000'), findsNothing);
    // The wallet can become unavailable between laying out the eye and pressing it.
    wallet.changeAddress(null);
    await tester.tap(by('wallet-eye'));
    await settle(tester);
    expect(tester.widget<WalletEntry>(find.byType(WalletEntry)).place, WalletPlace.overview);
    expect(find.text('42,000', skipOffstage: false), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a paired client cannot operate wallet shortcuts restored from a saved layout', (tester) async {
    final calls = _PairedCalls();
    Sms.calls = calls;
    addTearDown(() => Sms.calls = calls.phone);
    await open(tester, app: AppState()..set(TldrLayout.preference, '[["walletActions",0,0,6,5]]'));
    expect(find.text('Wallet unavailable'), findsOneWidget);
    expect(by('wallet-send'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the dashboard Send shortcut passes its destination to the shell', (tester) async {
    final state = AppState()
      ..setFlag(tldrChoice, true)
      ..set(TldrLayout.preference, '[["walletActions",0,0,6,5]]');
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), state, size: const Size(1440, 980), platform: 'desktop');
    await settle(tester);
    await press(tester, 'wallet-send');
    expect(tester.widget<WalletEntry>(find.byType(WalletEntry)).place, WalletPlace.send);
    await tester.pumpWidget(const SizedBox());
  });

  void checkPositions(WidgetTester tester) {
    final rects = <Rect>[];
    for (final id in TldrWidget.values) {
      final finder = tile(id.name);
      if (finder.evaluate().isEmpty) continue;
      final r = tester.getRect(finder);
      expect(r.left, greaterThanOrEqualTo(0), reason: id.name);
      expect(r.right, lessThanOrEqualTo(tester.view.physicalSize.width / tester.view.devicePixelRatio + .01), reason: id.name);
      expect(rects.any((other) => other.overlaps(r)), isFalse, reason: id.name);
      rects.add(r);
    }
    expect(tester.takeException(), isNull);
  }


  Future<void> field(WidgetTester tester, String name, String value) async {
    final target = find.descendant(of: by(name), matching: find.byType(EditableText));
    await tester.ensureVisible(target);
    await tester.enterText(target, value);
    await settle(tester);
  }

  Future<void> settings(WidgetTester tester, String id) async {
    await press(tester, 'options-$id');
    await tester.tap(find.text('Widget settings'));
    await settle(tester);
    expect(by('settings-apply'), findsOneWidget);
  }

  testWidgets('pick two feeds, edit one, undo, resize and reopen without losing identity', (tester) async {
    final state = await open(tester);
    await press(tester, 'edit');
    for (var i = 0; i < 2; i++) {
      await press(tester, 'add');
      await field(tester, 'widget-search', 'feed');
      expect(by('add-favorites'), findsNothing);
      await press(tester, 'add-feed');
    }
    expect(tile('feed'), findsOneWidget);
    expect(tile('feed-1'), findsOneWidget);
    await settings(tester, 'feed-1');
    await field(tester, 'setting-title', 'My launch');
    await press(tester, 'density-compact');
    await press(tester, 'tone-mint');
    await press(tester, 'hours-6');
    await field(tester, 'setting-people', 'Maya, Lucas');
    await field(tester, 'setting-keywords', 'launch');
    await field(tester, 'setting-exclude', 'staging');
    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/feed-settings.png');
    await press(tester, 'settings-apply');
    expect(find.text('My launch'), findsWidgets);
    expect(state.choice(TldrLayout.preference, ''), isEmpty);
    await press(tester, 'remove-feed');
    expect(tile('feed'), findsNothing);
    await press(tester, 'undo');
    expect(tile('feed'), findsOneWidget);
    final before = tester.getSize(tile('feed-1'));
    await tester.ensureVisible(by('resize-feed-1'));
    await tester.drag(by('resize-feed-1'), const Offset(0, -70));
    await settle(tester);
    expect(tester.getSize(tile('feed-1')).height, lessThan(before.height));
    await press(tester, 'save');
    await Sms.instance.prefsWritten();
    await tester.pumpWidget(const SizedBox());
    final restored = AppState();
    await restored.load();
    await open(tester, app: restored);
    expect(find.text('My launch'), findsOneWidget);
    final slots = TldrLayout.decode(restored.choice(TldrLayout.preference, '')).slots;
    expect(slots.singleWhere((s) => s.key == 'feed').options, const TldrOptions());
    expect(
      slots.singleWhere((s) => s.key == 'feed-1').options,
      const TldrOptions(
        title: 'My launch',
        density: WidgetDensity.compact,
        tone: WidgetTone.mint,
        hours: 6,
        people: 'Maya, Lucas',
        keywords: 'launch',
        exclude: 'staging',
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings can be applied, undone, reset and cancelled on a small RTL phone', (tester) async {
    await open(tester, width: 320, height: 620, scale: 1.45, rtl: true);
    await press(tester, 'edit');
    await settings(tester, 'brief');
    await field(tester, 'setting-title', 'Morning');
    await press(tester, 'settings-apply');
    expect(find.text('Morning'), findsWidgets);
    await settings(tester, 'brief');
    await press(tester, 'settings-reset');
    expect(find.text('Morning'), findsNothing);
    await press(tester, 'undo');
    expect(find.text('Morning'), findsWidgets);
    await press(tester, 'cancel');
    expect(find.text('Morning'), findsNothing);
    expect(phone.prefs, isNot(contains(TldrLayout.preference)));
    expect(tester.takeException(), isNull);
  });

  testWidgets('every optional widget can be added, configured, removed and restored in the editor', (tester) async {
    await open(tester, width: 1024, height: 760);
    await press(tester, 'edit');
    for (final id in TldrWidget.values.skip(9)) {
      await press(tester, 'add');
      await press(tester, 'add-${id.name}');
      await settings(tester, id.name);
      await press(tester, 'tone-blue');
      await press(tester, 'settings-apply');
      await press(tester, 'remove-${id.name}');
      expect(tile(id.name), findsNothing);
      await press(tester, 'undo');
      expect(tile(id.name), findsOneWidget);
      checkPositions(tester);
    }
    await press(tester, 'save');
    for (final id in TldrWidget.values.skip(9)) {
      expect(tile(id.name), findsOneWidget);
    }
  });

  testWidgets('rapid resizing with every widget installed keeps the board stable and undo restores each gesture', (tester) async {
    var layout = TldrLayout.daily;
    for (final id in TldrWidget.values) {
      layout = layout.add(id);
    }
    for (var i = 1; i < 4; i++) {
      layout = layout.add(TldrWidget.feed, another: true).configure('feed-$i', TldrOptions(title: 'Feed $i'));
    }
    final state = AppState()..set(TldrLayout.preference, layout.encode());
    await open(tester, width: 1200, height: 900, app: state);
    await press(tester, 'edit');
    final initial = tester.getRect(tile('brief'));
    for (var i = 0; i < 4; i++) {
      final anchor = tester.getCenter(by('resize-brief'));
      final pointer = await tester.startGesture(anchor, kind: PointerDeviceKind.mouse);
      for (var j = 1; j <= 16; j++) {
        await pointer.moveTo(anchor + Offset(j * (i.isEven ? -8.0 : 8.0), j * 4.0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await pointer.up();
      await settle(tester);
      checkPositions(tester);
      expect(tester.getRect(tile('brief')), isNot(initial));
      await press(tester, 'undo');
      expect(tester.getRect(tile('brief')), initial);
      expect(find.text('Feed 3'), findsWidgets);
    }
    await press(tester, 'save');
    expect(TldrLayout.decode(state.choice(TldrLayout.preference, '')).slots, layout.slots);
    expect(tester.takeException(), isNull);
  });

  testWidgets('editing alone never writes or reads messages, cancel reverts, Save survives a new AppState', (tester) async {
    final state = await open(tester);
    for (final id in ['brief', 'mentions', 'unread', 'dms', 'upcoming']) {
      expect(tile(id), findsOneWidget);
    }
    expect(by('move-brief'), findsNothing);
    expect(by('resize-brief'), findsNothing);
    final original = tester.getRect(tile('unread'));
    await tester.drag(tile('unread'), const Offset(320, 0));
    await settle(tester);
    expect(tester.getRect(tile('unread')), original);
    await press(tester, 'edit');
    await press(tester, 'remove-dms');
    expect(tile('dms'), findsNothing);
    expect(phone.prefs, isNot(contains(TldrLayout.preference)));
    await press(tester, 'cancel');
    expect(tile('dms'), findsOneWidget);
    await press(tester, 'edit');
    await press(tester, 'remove-dms');
    await press(tester, 'add');
    await tester.tap(find.text('Group chats').last);
    await settle(tester);
    expect(tile('chats'), findsOneWidget);
    expect(tile('dms'), findsNothing);
    await press(tester, 'save');
    await Sms.instance.prefsWritten();
    expect(phone.prefs[TldrLayout.preference], state.choice(TldrLayout.preference, ''));
    expect(phone.asked.where((s) => s.startsWith('markRead')), isEmpty);
    await tester.pumpWidget(const SizedBox());
    final reopened = AppState();
    await reopened.load();
    await open(tester, app: reopened);
    expect(tile('chats'), findsOneWidget);
    expect(tile('dms'), findsNothing);
    expect(by('move-chats'), findsNothing);
    checkPositions(tester);
    await press(tester, 'edit');
    await press(tester, 'reset');
    expect(tile('dms'), findsOneWidget);
    await press(tester, 'undo');
    expect(tile('chats'), findsOneWidget);
    await press(tester, 'cancel');
  });

  for (final rtl in [false, true]) {
    testWidgets('drag across a neighbor and resize with live feedback, undo per gesture, RTL $rtl', (tester) async {
      final state = await open(tester, rtl: rtl);
      await press(tester, 'edit');
      final start = tester.getRect(tile('unread'));
      final dest = tester.getRect(tile('dms'));
      final gesture = await tester.startGesture(tester.getCenter(by('move-unread')), kind: PointerDeviceKind.mouse);
      final offset = dest.center - start.center;
      await gesture.moveBy(offset / 3);
      await tester.pump();
      expect(tester.getCenter(tile('unread')).dx, closeTo(start.center.dx + offset.dx / 3, 1));
      await gesture.moveBy(offset * (2 / 3));
      await tester.pump();
      await gesture.up();
      await settle(tester);
      expect(tester.getRect(tile('unread')), dest);
      expect(tester.getRect(tile('dms')), start);
      final old = tester.getSize(tile('brief'));
      await tester.drag(by('resize-brief'), Offset(rtl ? 84 : -84, 62));
      await settle(tester);
      final resized = tester.getSize(tile('brief'));
      expect(resized.width, lessThan(old.width));
      expect(resized.height, closeTo(old.height + 60, 1));
      checkPositions(tester);
      await press(tester, 'undo');
      expect(tester.getSize(tile('brief')), old);
      expect(tester.getRect(tile('unread')), dest);
      await press(tester, 'save');
      final saved = TldrLayout.decode(state.choice(TldrLayout.preference, ''));
      expect(saved.slots[2].id, TldrWidget.dms);
      expect(saved.slots[3].id, TldrWidget.unread);
      tester.view.physicalSize = const Size(740, 1700);
      await settle(tester);
      expect(tester.getRect(tile('dms')).bottom, lessThan(tester.getRect(tile('unread')).top));
      tester.view.physicalSize = const Size(2048, 1680);
      await settle(tester);
      expect(tester.getRect(tile('unread')), dest);
      checkPositions(tester);
    });
  }

  testWidgets('a cancelled pointer restores the original positions and a new drag works', (tester) async {
    await open(tester);
    await press(tester, 'edit');
    final r = tester.getRect(tile('brief'));
    final gesture = await tester.startGesture(tester.getCenter(by('move-brief')));
    await gesture.moveBy(const Offset(410, 0));
    await tester.pump();
    await gesture.cancel();
    await settle(tester);
    expect(tester.getRect(tile('brief')), r);
    await tester.drag(by('move-brief'), const Offset(410, 0));
    await settle(tester);
    expect(tester.getRect(tile('brief')).right, greaterThan(r.right));
    await press(tester, 'undo');
    expect(tester.getRect(tile('brief')), r);
    checkPositions(tester);
  });

  testWidgets('stacked touch moves, vertical resize, body scrolling and sticky actions', (tester) async {
    await open(tester, width: 360, height: 800);
    await press(tester, 'edit');
    final width = tester.getSize(tile('brief')).width;
    await tester.drag(by('move-brief'), const Offset(10, 240));
    await settle(tester);
    expect(tester.getRect(tile('brief')).top, greaterThan(tester.getRect(tile('mentions')).top));
    final old = tester.getSize(tile('mentions')).height;
    await tester.drag(by('resize-mentions'), const Offset(-140, 60));
    await settle(tester);
    expect(tester.getSize(tile('mentions')).height, old + 60);
    expect(tester.getSize(tile('mentions')).width, width);
    final before = tester.getRect(tile('mentions'));
    await tester.drag(tile('mentions'), const Offset(0, -200));
    await settle(tester);
    expect(tester.getRect(tile('mentions')).top, lessThan(before.top));
    expect(by('save').hitTestable(), findsOneWidget);
    await press(tester, 'save');
    checkPositions(tester);
  });

  testWidgets('holding a drag near the bottom scrolls past several cards and releases cleanly', (tester) async {
    await open(tester, width: 370, height: 620);
    await press(tester, 'edit');
    final gesture = await tester.startGesture(tester.getCenter(by('move-brief')));
    await gesture.moveTo(const Offset(150, 615));
    await tester.pump();
    final start = tester.getTopLeft(tile('mentions')).dy;
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 55));
    }
    expect(tester.getTopLeft(tile('mentions')).dy, lessThan(start - 180));
    expect(tester.getCenter(by('move-brief')).dy, closeTo(615, 22));
    await gesture.up();
    await settle(tester);
    final end = tester.getTopLeft(tile('brief')).dy;
    expect(end, greaterThan(tester.getTopLeft(tile('unread')).dy));
    await settle(tester);
    expect(tester.getTopLeft(tile('brief')).dy, end);
    expect(by('save').hitTestable(), findsOneWidget);
    checkPositions(tester);
  });

  testWidgets('keyboard undo, Escape and move/size menus work without a drag', (tester) async {
    final app = await open(tester);
    final start = tester.getRect(tile('brief'));
    await press(tester, 'edit');
    await press(tester, 'options-brief');
    await tester.tap(find.text('Wider'));
    await settle(tester);
    expect(tester.getSize(tile('brief')).width, greaterThan(start.width));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(tester.getRect(tile('brief')), start);
    await press(tester, 'remove-brief');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(by('save'), findsNothing);
    expect(tester.getRect(tile('brief')), start);
    expect(app.choice(TldrLayout.preference, ''), isEmpty);
    await press(tester, 'edit');
    await press(tester, 'options-brief');
    await tester.tap(find.text('Taller'));
    await settle(tester);
    await press(tester, 'save');
    expect(TldrLayout.decode(app.choice(TldrLayout.preference, '')).slots.first.h, 7);
    await tester.pumpWidget(const SizedBox());
    await open(tester, app: app);
    expect(tester.getSize(tile('brief')).height, start.height + 60);
    checkPositions(tester);
  });

  testWidgets('new widgets are revealed below the fold and the last one can move up on a phone', (tester) async {
    await open(tester, width: 360, height: 670);
    await press(tester, 'edit');
    await press(tester, 'add');
    await tester.tap(find.text('Group chats').last);
    await settle(tester);
    expect(by('move-chats').hitTestable(), findsOneWidget);
    await press(tester, 'options-chats');
    expect(find.text('Wider'), findsNothing);
    await tester.tap(find.text('Move up'));
    await settle(tester);
    expect(tester.getTopLeft(tile('chats')).dy, lessThan(tester.getTopLeft(tile('upcoming')).dy));
    await press(tester, 'undo');
    expect(tester.getTopLeft(tile('chats')).dy, greaterThan(tester.getTopLeft(tile('upcoming')).dy));
    await press(tester, 'save');
    checkPositions(tester);
  });

  testWidgets('Up next reflects scheduled changes and does not expose the message body', (tester) async {
    Scheduled.instance.start(await open(tester));
    final message = await Scheduled.instance.add((kind: 'text', target: '123', who: 'Theo'),
      'Personal reminder', DateTime.now().add(const Duration(hours: 1)));
    await settle(tester);
    expect(find.descendant(of: tile('upcoming'), matching: find.text('Theo')), findsOneWidget);
    expect(find.text('Personal reminder'), findsNothing);
    await press(tester, 'upcoming-$message');
    expect(find.text('Change the time'), findsOneWidget);
    Navigator.of(tester.element(find.text('Change the time').first)).pop();
    await settle(tester);
    Scheduled.instance.cancel(message);
    await settle(tester);
    expect(find.text('No scheduled messages'), findsOneWidget);
    checkPositions(tester);
  });

  testWidgets('all widgets can be removed, saved empty, and recovered without resetting preferences', (tester) async {
    final state = await open(tester);
    await press(tester, 'edit');
    for (final s in TldrLayout.daily.slots.reversed) {
      await press(tester, 'remove-${s.id.name}');
    }
    await press(tester, 'save');
    expect(state.choice(TldrLayout.preference, 'missing'), '[]');
    await tester.tap(find.text('Add widget'));
    await settle(tester);
    await tester.tap(find.text('Daily brief').last);
    await settle(tester);
    expect(tile('brief'), findsOneWidget);
    await press(tester, 'save');
    expect(TldrLayout.decode(state.choice(TldrLayout.preference, '')).slots.single.id, TldrWidget.brief);
    checkPositions(tester);
  });

  testWidgets('minimum sizes, very narrow panes, text scaling and every widget', (tester) async {
    var layout = TldrLayout.daily;
    for (final id in TldrWidget.values) {
      layout = layout.add(id);
      final slot = layout.slots.singleWhere((s) => s.id == id);
      layout = layout.resize(slot, -12, -12);
    }
    final state = AppState()..set(TldrLayout.preference, layout.encode());
    await open(tester, app: state, scale: 1.5, width: 1024);
    for (final width in [1024, 850, 720, 520, 380, 320, 280, 1024]) {
      tester.view.physicalSize = Size(width * 2, 1600);
      await settle(tester);
      checkPositions(tester);
      await press(tester, 'edit');
      checkPositions(tester);
      if (width == 1024) (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/edit-min.png');
      await press(tester, 'cancel');
    }
  });
}
