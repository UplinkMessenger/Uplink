import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show PointerDeviceKind, kLongPressTimeout, kSecondaryButton;
import 'package:flutter/semantics.dart' show CustomSemanticsAction, SemanticsAction;
import 'package:flutter/services.dart' show FontLoader, LogicalKeyboardKey, TextInputAction;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart' show GlacierContext, GlacierMenu, GlacierMenuItem, TokenSheet;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/workspaces.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show RoomEvent, KeysSigner;
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/ui/shell/nav_bar.dart' show NavItem, NavPill, NavRing;
import 'package:ghost_messaging/ui/shell/nav_rail.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/rail_order.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/workspace/workspace_screen.dart' show showWorkspaceMenu;
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind, VoiceRoute;

import '../../support/list_harness.dart';

/// The rail in the person's own order, with folders.
Circle _circle(String n, String name, String hue) => Circle(
  seed: n * 64,
  owner: '',
  manifest: CircleManifest(
    owner: '',
    version: 1,
    name: name,
    hue: hue,
    icon: 'sparkles',
    spaces: [
      CircleSpace(seed: '${n}a' * 32, name: 'General', kind: SpaceKind.text),
      CircleSpace(seed: '${n}b' * 32, name: 'Lounge', order: 1),
    ],
  ),
);

final _owls = _circle('1', 'Night Owls', 'indigo');
final _alpha = _circle('2', 'Alpha Testers', 'teal');
final _book = _circle('3', 'Book Club', 'coral');

String _k(Circle c) => RailOrder.circleKey(c.seed);
Finder _key(String k) => find.byKey(ValueKey(k));
Finder _entry(Circle c) => _key('rail-entry-${_k(c)}');

/// The circles' order down the rail, as drawn.
List<String> _drawn(WidgetTester tester) {
  final seen = [
    for (final c in [_owls, _alpha, _book])
      if (_key('rail-circle-${c.seed}').evaluate().isNotEmpty) (c.name, tester.getCenter(_key('rail-circle-${c.seed}')).dy),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return [for (final s in seen) s.$1];
}

/// [n] unread messages in [c]'s first space.
void _unread(Circle c, int n) {
  final mine = NetKeys.generate();
  final now = DateTime.now().millisecondsSinceEpoch;
  final s = c.channels.first;
  final store = MemoryHangoutStore()
    ..keepRoster(s.chatRoom, Roster.first(s.owner, kind: SpaceKind.text))
    ..keepMessages(s.chatRoom, [for (var i = 0; i < n; i++) HangoutMessage(id: '${c.seed}-$i', from: 'a', name: 'Maya Chen', text: 'Hi', at: now - 60000 + i)]);
  Voice.instance.putHangout(HangoutRoom(channel: s, route: _NoRoute(mine.id), name: 'Me', signer: KeysSigner(mine), store: store));
}

Future<void> _fonts() async {
  final loader = FontLoader('Inter Variable')
    ..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
  await loader.load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_fonts);
  late AppState state;
  setUp(() {
    ListPhone([ListPhone.conversation(1, '+15551230001', 'See you at 7', name: 'Maya Chen')]).install();
    state = AppState();
  });
  tearDown(() {
    Circles.instance.clear();
    Voice.instance.clearHangouts();
    Voice.instance.clearRead();
  });

  Future<void> frame(WidgetTester tester, {String platform = 'desktop', bool dark = false, TextDirection? direction}) async {
    for (final c in [_owls, _alpha, _book]) {
      Circles.instance.join(c);
    }
    state.set(NavStyle.pref, NavStyle.rail.name);
    state.setTheme(dark ? 'dark' : 'light');
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), state, size: const Size(1000, 760), platform: platform, direction: direction);
  }

  /// Takes [from] with the mouse (or a held finger) and lets go at [to].
  Future<void> drag(WidgetTester tester, Offset from, Offset to, {bool touch = false}) async {
    final g = await tester.startGesture(from, kind: touch ? PointerDeviceKind.touch : PointerDeviceKind.mouse);
    if (touch) await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    await g.moveBy(const Offset(0, 12));
    await tester.pump();
    await g.moveTo(to - const Offset(0, 1));
    await tester.pump();
    await g.moveTo(to);
    await tester.pump();
    await g.up();
    await settle(tester);
  }

  Offset top(WidgetTester tester, Finder f) => tester.getRect(f).topCenter + Offset(0, tester.getSize(f).height * 0.1);
  Offset bottom(WidgetTester tester, Finder f) => tester.getRect(f).topCenter + Offset(0, tester.getSize(f).height * 0.9);

  group('the order itself', () {
    test('a move is kept with the choices, and new things go at the end', () {
      final order = RailOrder(state);
      final present = [_k(_owls), _k(_alpha), _k(_book)];
      expect([for (final s in order.arrange(present)) (s as RailItemSlot).key], present, reason: 'as they come, at first');
      order.place(present, _k(_book), before: _k(_owls));
      final again = RailOrder(state);
      expect([for (final s in again.arrange(present)) (s as RailItemSlot).key], [_k(_book), _k(_owls), _k(_alpha)], reason: 'read back from the choices');
      expect(
        [
          for (final s in again.arrange([...present, 'w:slack:T1'])) (s as RailItemSlot).key,
        ].last,
        'w:slack:T1',
        reason: 'a new one at the end',
      );
    });

    test('dropping one onto another makes a folder; taking one out of a folder of two dissolves it', () {
      final order = RailOrder(state);
      final present = [_k(_owls), _k(_alpha), _k(_book)];
      final id = order.combine(present, _k(_book), _k(_owls))!;
      final slots = order.arrange(present);
      expect(slots.first, isA<RailFolderSlot>());
      expect((slots.first as RailFolderSlot).items, [_k(_owls), _k(_book)]);
      expect((slots[1] as RailItemSlot).key, _k(_alpha));
      order.takeOut(present, _k(_owls));
      expect(order.folder(id), isNull, reason: 'one left is no folder');
      expect([for (final s in order.arrange(present)) (s as RailItemSlot).key], [_k(_book), _k(_owls), _k(_alpha)]);
    });

    test('a drop whose target disappeared preserves the source folder', () {
      final order = RailOrder(state);
      final present = [_k(_owls), _k(_book), _k(_alpha)];
      final id = order.combine(present, _k(_book), _k(_owls))!;
      final before = order.shared;
      expect(order.combine(present, _k(_owls), 'w:slack:missing'), isNull);
      expect(order.shared, before);
      expect(order.folder(id)!.items, [_k(_owls), _k(_book)]);
    });

    test('combining onto a folder member inserts after that member and reuses the folder', () {
      state.keep(RailOrder.pref, '{broken');
      final order = RailOrder(state);
      expect(order.debugEntries, isEmpty);
      final present = [_k(_owls), _k(_book), _k(_alpha)];
      final id = order.combine(present, _k(_book), _k(_owls))!;
      expect(order.combine(present, _k(_alpha), _k(_owls)), id);
      expect(order.debugEntries, hasLength(1));
      expect(order.folder(id)!.items, [_k(_owls), _k(_alpha), _k(_book)]);
    });

    test('a keyboard move crosses a signed-out workspace without dropping it from the saved order', () {
      final order = RailOrder(state);
      final all = [_k(_owls), 'w:slack:T1', _k(_book)];
      order.place(all, _k(_book));
      order.move([_k(_owls), _k(_book)], _k(_book), -1);
      expect(RailOrder(state).debugEntries, [_k(_book), _k(_owls), 'w:slack:T1']);
    });

    test('something not on the rail now keeps its place; a folder with one of its things here is drawn as that one', () {
      final order = RailOrder(state);
      final all = [_k(_owls), 'w:slack:T1', _k(_alpha)];
      order.combine(all, 'w:slack:T1', _k(_owls));
      final now = [_k(_owls), _k(_alpha)];
      expect([for (final s in order.arrange(now)) (s as RailItemSlot).key], now, reason: 'Slack signed out for the moment');
      expect(order.arrange(all).first, isA<RailFolderSlot>(), reason: 'and back again in its folder');
    });
  });

  testWidgets('a circle taken with the mouse and dropped above another stays there, kept with the choices', (tester) async {
    await frame(tester);
    expect(_drawn(tester), ['Night Owls', 'Alpha Testers', 'Book Club']);
    // A click is still a click: no drag for a press that doesn't move.
    await drag(tester, tester.getCenter(_entry(_book)), top(tester, _entry(_owls)));
    expect(_drawn(tester), ['Book Club', 'Night Owls', 'Alpha Testers']);
    expect(state.choice(RailOrder.pref, ''), contains(_book.seed));
    // And below another.
    await drag(tester, tester.getCenter(_entry(_book)), bottom(tester, _entry(_alpha)));
    expect(_drawn(tester), ['Night Owls', 'Alpha Testers', 'Book Club']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a held finger takes one on a phone; held and lifted without moving, it brings up the menu', (tester) async {
    await frame(tester, platform: 'mobile');
    await drag(tester, tester.getCenter(_entry(_alpha)), top(tester, _entry(_owls)), touch: true);
    expect(_drawn(tester), ['Alpha Testers', 'Night Owls', 'Book Club']);
    final g = await tester.startGesture(tester.getCenter(_entry(_book)));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    await g.up();
    await settle(tester);
    expect(find.text('Mark as read'), findsOneWidget, reason: 'the circle\'s menu');
  });

  testWidgets('dropped onto another, a folder of the two; opened, its things under it; one taken out, the folder is gone', (tester) async {
    await frame(tester);
    await drag(tester, tester.getCenter(_entry(_book)), tester.getCenter(_entry(_owls)));
    final order = RailOrder.of(state);
    final f = order.folders.single;
    expect(f.items, [_k(_owls), _k(_book)]);
    expect(_key('rail-folder-${f.id}'), findsOneWidget);
    expect(_key('rail-folder-mini-${f.id}-0'), findsOneWidget);
    expect(_key('rail-folder-mini-${f.id}-1'), findsOneWidget);
    expect(_key('rail-circle-${_owls.seed}'), findsNothing, reason: 'closed, only its face of faces');

    await tester.tap(_key('rail-folder-${f.id}'));
    await settle(tester);
    expect(f.open, isTrue);
    expect(_key('rail-folder-column-${f.id}'), findsOneWidget);
    expect(_drawn(tester), ['Night Owls', 'Book Club', 'Alpha Testers']);

    // A third dropped in, onto the folder's head.
    await drag(tester, tester.getCenter(_entry(_alpha)), bottom(tester, _key('rail-entry-${f.id}')));
    expect(f.items, [_k(_alpha), _k(_owls), _k(_book)], reason: 'just under the open head: first in it');

    // Out again, one at a time, onto the plus at the end.
    await drag(tester, tester.getCenter(_entry(_alpha)), tester.getCenter(_key('rail-new')));
    expect(f.items, [_k(_owls), _k(_book)]);
    await drag(tester, tester.getCenter(_entry(_owls)), tester.getCenter(_key('rail-new')));
    expect(order.folders, isEmpty, reason: 'one left: no folder');
    expect(_key('rail-folder-${f.id}'), findsNothing);
    expect(_drawn(tester), ['Book Club', 'Alpha Testers', 'Night Owls']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a closed folder\'s count is the sum of its things\'', (tester) async {
    _unread(_owls, 2);
    _unread(_book, 3);
    await frame(tester);
    final order = RailOrder.of(state);
    order.combine([_k(_owls), _k(_alpha), _k(_book)], _k(_book), _k(_owls));
    await settle(tester);
    final f = order.folders.single;
    expect(find.descendant(of: _key('rail-folder-count-${f.id}'), matching: find.text('5')), findsOneWidget);
    order.toggle(f.id);
    await settle(tester);
    expect(_key('rail-folder-count-${f.id}'), findsNothing, reason: 'open, each wears its own');
    expect(_key('rail-unread-${_owls.seed}'), findsOneWidget);
  });

  testWidgets('a folder\'s menu renames it and gives it a colour; removed, its things stay', (tester) async {
    await frame(tester);
    final order = RailOrder.of(state);
    order.combine([_k(_owls), _k(_alpha), _k(_book)], _k(_alpha), _k(_owls));
    await settle(tester);
    final f = order.folders.single;
    final mouse = await tester.startGesture(tester.getCenter(_key('rail-folder-${f.id}')), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await mouse.up();
    await settle(tester);
    expect(find.text('Rename folder'), findsOneWidget);
    await tester.tap(find.text('Colour'));
    await settle(tester);
    await tester.tap(_key('circle-hue-coral'));
    await settle(tester);
    expect(f.hue, 'coral');
    final rename = await tester.startGesture(tester.getCenter(_key('rail-folder-${f.id}')), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await rename.up();
    await settle(tester);
    await tester.tap(find.text('Rename folder'));
    await settle(tester);
    await tester.enterText(find.byType(EditableText).last, ' Work ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(f.name, 'Work');
    expect(RailOrder(state).folders.single.name, 'Work', reason: 'kept');
    order.dissolve(f.id);
    await settle(tester);
    expect(_drawn(tester), ['Night Owls', 'Alpha Testers', 'Book Club']);
  });

  Future<void> rightClick(WidgetTester tester, Finder f) async {
    final mouse = await tester.startGesture(tester.getCenter(f), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await mouse.up();
    await settle(tester);
  }

  // GMFB-157, @kevin: "It would be great to be able to sort circles into folders especially if you have like slack and
  // discord linked".
  testWidgets('a circle\'s menu makes a folder with another, and moves it out again; a lone one is offered neither', (tester) async {
    await frame(tester);
    final order = RailOrder.of(state);
    await rightClick(tester, _entry(_owls));
    expect(find.text('Move out of folder'), findsNothing, reason: 'in none');
    await tester.tap(find.text('Move to folder'));
    await settle(tester);
    expect(find.text('New folder'), findsNWidgets(2), reason: 'with either of the others');
    await tester.tap(find.text('Book Club').last);
    await settle(tester);
    final f = order.folders.single;
    expect(f.items, [_k(_book), _k(_owls)]);
    // The third into the folder there is now, by its name.
    order.rename(f.id, 'Evenings');
    await settle(tester);
    await rightClick(tester, _entry(_alpha));
    await tester.tap(find.text('Move to folder'));
    await settle(tester);
    expect(find.text('New folder'), findsNothing, reason: 'nothing else is left loose');
    await tester.tap(find.text('Evenings'));
    await settle(tester);
    expect(f.items, [_k(_book), _k(_owls), _k(_alpha)]);
    order.toggle(f.id);
    await settle(tester);
    await rightClick(tester, _entry(_owls));
    expect(find.text('Move to folder'), findsNothing, reason: 'everything is in this one');
    await tester.tap(find.text('Move out of folder'));
    await settle(tester);
    expect(f.items, [_k(_book), _k(_alpha)]);
    expect(_drawn(tester), ['Book Club', 'Alpha Testers', 'Night Owls']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Slack workspaces and Discord servers go in folders too, dropped or by their menu, beside circles', (tester) async {
    const slack = InboxWorkspace(network: 'slack', id: 'T1', name: 'Acme'), discord = InboxWorkspace(network: 'discord', id: '100', name: 'Chess');
    final workspaces = [
      RailWorkspace(network: AccountHelper(slackService, link: () async => null), workspace: slack, unread: 2),
      RailWorkspace(network: AccountHelper(discordService, link: () async => null), workspace: discord, unread: 1, mentions: 1),
    ];
    final order = RailOrder.of(state);
    final sheet = await loadSheet(tester);
    await pumpScreen(
      tester,
      sheet,
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: Builder(
          builder: (context) => SizedBox(
            width: NavRail.width(context.tokens),
            child: NavRail(
              circles: [_owls],
              openCircle: null,
              home: const NavItem(id: 'messages', icon: Lucide.plus, label: 'Home'),
              items: const [],
              active: 'messages',
              onSelect: (_) {},
              onCircle: (_) {},
              onCircleMenu: (_, _) {},
              workspaces: workspaces,
              onWorkspaceMenu: (w, folders) => showWorkspaceMenu(context, w.network, w.workspace, folders: folders),
              order: order,
            ),
          ),
        ),
      ),
      state,
      size: const Size(1000, 760),
      platform: 'desktop',
    );
    final s = RailOrder.workspaceKey(slack.key), d = RailOrder.workspaceKey(discord.key);
    await drag(tester, tester.getCenter(_key('rail-entry-$d')), tester.getCenter(_key('rail-entry-$s')));
    final f = order.folders.single;
    expect(f.items, [s, d]);
    // Closed, it wears the mentions of the two, over what is only unread.
    expect(find.descendant(of: _key('rail-folder-count-${f.id}'), matching: find.text('1')), findsOneWidget);
    order.toggle(f.id);
    await settle(tester);
    await rightClick(tester, _key('rail-entry-$d'));
    await tester.tap(find.text('Move to folder'));
    await settle(tester);
    await tester.tap(find.text('Night Owls'));
    await settle(tester);
    expect(order.folders.single.items, [_k(_owls), d], reason: 'a folder of the server and the circle; the first, of one, is none');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the edges of a closed folder place a circle beside it, the middle moves it inside', (tester) async {
    await frame(tester);
    final order = RailOrder.of(state);
    final id = order.combine([_k(_owls), _k(_book), _k(_alpha)], _k(_book), _k(_owls))!;
    final head = _key('rail-entry-$id');
    await settle(tester);
    await drag(tester, tester.getCenter(_entry(_alpha)), top(tester, head));
    expect(tester.getCenter(_entry(_alpha)).dy, lessThan(tester.getCenter(head).dy));
    await drag(tester, tester.getCenter(_entry(_alpha)), bottom(tester, head));
    expect(tester.getCenter(_entry(_alpha)).dy, greaterThan(tester.getCenter(head).dy));
    await drag(tester, tester.getCenter(_entry(_alpha)), tester.getCenter(head));
    expect(order.folder(id)!.items, [_k(_owls), _k(_book), _k(_alpha)]);
    expect(_entry(_alpha), findsNothing);
    await tester.tap(head);
    await settle(tester);
    await drag(tester, tester.getCenter(_entry(_alpha)), top(tester, _entry(_book)));
    expect(order.folder(id)!.items, [_k(_owls), _k(_alpha), _k(_book)]);
    expect(_drawn(tester), ['Night Owls', 'Alpha Testers', 'Book Club']);
  });

  Future<void> accessibleRail(WidgetTester tester, {bool bevel = false}) async {
    // The rail alone: in the whole app a first-run card over the page holds the screen reader there.
    final sheet = await loadSheet(tester);
    await pumpScreen(
      tester,
      bevel ? TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]) : sheet,
      Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Builder(
            builder: (context) => SizedBox(
              width: NavRail.width(context.tokens),
              child: NavRail(
                circles: [_owls, _alpha, _book],
                openCircle: null,
                home: const NavItem(id: 'messages', icon: Lucide.plus, label: 'Home'),
                items: const [],
                active: 'messages',
                onSelect: (_) {},
                onCircle: (_) {},
                onCircleMenu: (_, _) {},
                order: RailOrder.of(state),
              ),
            ),
          ),
          const Expanded(child: SizedBox()),
        ],
      ),
      state,
      size: const Size(1000, 760),
      platform: 'desktop',
    );
  }

  testWidgets('screen readers can move a folder and extract its first circle', (tester) async {
    final semantics = tester.ensureSemantics();

    final order = RailOrder.of(state);
    final id = order.combine([_k(_owls), _k(_book), _k(_alpha)], _k(_book), _k(_owls))!;
    order.rename(id, 'Friends');
    _unread(_owls, 2);
    await accessibleRail(tester, bevel: true);
    expect(find.descendant(of: _key('rail-folder-count-$id'), matching: find.text('2')), findsOneWidget);
    Future<void> action(String label, String what) async {
      final node = tester.getSemantics(find.bySemanticsLabel(RegExp('^$label')));
      final act = CustomSemanticsAction.getIdentifier(CustomSemanticsAction(label: what));
      expect(node.getSemanticsData().customSemanticsActionIds, contains(act));
      node.owner!.performAction(node.id, SemanticsAction.customAction, act);
      await settle(tester);
    }
    await action('Friends, Folder', 'Move down');
    final folder = _key('rail-entry-$id');
    expect(tester.getCenter(folder).dy, greaterThan(tester.getCenter(_entry(_alpha)).dy));
    await tester.tap(folder);
    await settle(tester);
    await action('Night Owls', 'Move out of folder');
    expect(order.folders, isEmpty);
    expect(_entry(_owls), findsOneWidget);
    expect(_entry(_book), findsOneWidget);
    semantics.dispose();
  });

  for (final beside in [false, true]) {
    testWidgets('a secondary press on a bevel menu stays anchored to the active ring (beside: $beside)', (tester) async {
      final sheet = await loadSheet(tester);
      final selected = <String>[];
      final item = NavItem(
        id: 'settings', icon: Lucide.plus, label: 'Settings',
        menu: (_) => [
          GlacierMenuItem(onSelect: () => selected.add('theme'), child: const Text('Change theme')),
        ],
      );
      await pumpScreen(
        tester, TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]),
        beside
          ? Center(child: NavRing(key: const ValueKey('nav-settings'), item: item, shown: true, onPressed: () => selected.add('settings')))
          : Align(alignment: Alignment.bottomCenter, child: NavPill(active: 'settings', items: [item], onSelect: selected.add)),
        state, size: const Size(880, 660), platform: 'desktop',
      );
      final ring = _key('nav-settings');
      final before = tester.widget<GlacierMenu>(find.byType(GlacierMenu)).anchor!;
      final center = tester.getCenter(ring);
      expect(before.holds(tester.hitTestOnBinding(center).path, center), isTrue);
      expect(before.holds(tester.hitTestOnBinding(const Offset(1, 1)).path, const Offset(1, 1)), isFalse);
      await rightClick(tester, ring);
      final after = tester.widget<GlacierMenu>(find.byType(GlacierMenu)).anchor!;
      expect(after, before);
      expect(after.hashCode, before.hashCode);
      expect(after.rect()!.contains(center), isTrue);
      await tester.tap(find.text('Change theme'));
      await settle(tester);
      expect(selected, ['theme']);
      await tester.longPress(ring);
      await settle(tester);
      expect(find.text('Change theme'), findsOneWidget);
      await tester.tap(find.text('Change theme'));
      await settle(tester);
      expect(selected, ['theme', 'theme']);
    });
  }

  testWidgets('bevel taskbar keeps short labels, full hover descriptions and unread destinations', (tester) async {
    final sheet = await loadSheet(tester);
    final bevel = TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]);
    final selected = <String>[];
    await pumpScreen(
      tester,
      bevel,
      Align(
        alignment: Alignment.bottomCenter,
        child: NavPill(
          active: 'messages',
          items: const [
            NavItem(id: 'messages', icon: Lucide.plus, label: 'Messages'),
            NavItem(id: 'new', icon: Lucide.plus, label: 'New conversation', short: 'New', count: 3),
          ],
          onSelect: selected.add,
        ),
      ),
      state,
    );
    expect(find.text('New'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(_key('nav-new')));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('New conversation'), findsOneWidget);
    await mouse.removePointer();
    await tester.tap(_key('nav-new'));
    await tester.pump();
    expect(find.text('New conversation'), findsNothing);
    expect(selected, ['new']);
  });

  for (final bevel in [true, false]) {
    testWidgets('workspace and circle badges keep their targets and menus (bevel: $bevel)', (tester) async {
      _unread(_owls, 3);
      state.set('look', 'ghost');
      state.setTheme('light');
      const ws = InboxWorkspace(network: 'slack', id: 'T1', name: 'Acme');
      final work = RailWorkspace(network: AccountHelper(slackService, link: () async => null), workspace: ws, unread: 6, mentions: 2);
      final sheet = await loadSheet(tester);
      final selected = <String>[];
      final menu = <String>[];
      await pumpScreen(
        tester,
        bevel ? TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]) : sheet,
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Builder(
            builder: (context) => SizedBox(
              width: NavRail.width(context.tokens),
              child: NavRail(
                circles: [_owls, _alpha],
                openCircle: _alpha.seed,
                order: bevel ? RailOrder.of(state) : null,
                home: const NavItem(id: 'messages', icon: Lucide.plus, label: 'Home', count: 4),
                items: const [
                  NavItem(id: 'contacts', icon: Lucide.plus, label: 'Contacts', count: 7),
                  NavItem(id: 'settings', icon: Lucide.plus, label: 'Settings'),
                ],
                active: 'messages',
                onSelect: selected.add,
                onCircle: (c) => selected.add(c.name),
                onCircleMenu: (c, _) => menu.add(c.name),
                workspaces: [work],
                openWorkspace: ws.key,
                onWorkspace: (w) => selected.add(w.workspace.name),
                onWorkspaceMenu: (w, _) => menu.add(w.workspace.name),
              ),
            ),
          ),
        ),
        state,
        size: const Size(1000, 760),
        platform: 'desktop',
      );
      final space = _key('rail-workspace-${ws.key}');
      final circle = _key('rail-circle-${_owls.seed}');
      expect(_key('rail-unread-${_owls.seed}'), findsOneWidget);
      expect(_key('rail-workspace-mentions-${ws.key}'), findsOneWidget);
      if (!bevel) expect(_key('rail-workspace-halo-${ws.key}'), findsOneWidget);
      for (final target in [space, circle]) {
        await tester.tap(target);
        await rightClick(tester, target);
      }
      await tester.tap(_key('rail-home'));
      await settle(tester);
      await tester.tap(_key('rail-more'));
      await settle(tester);
      expect(find.descendant(of: _key('rail-contacts'), matching: find.text('7')), findsOneWidget);
      await tester.tap(_key('rail-contacts'));
      await settle(tester);
      expect(selected, ['Acme', 'Night Owls', 'messages', 'contacts']);
      expect(menu, ['Acme', 'Night Owls']);
    });
  }

  testWidgets('a keyboard and a screen reader move one too', (tester) async {
    final semantics = tester.ensureSemantics();
    await accessibleRail(tester);
    final node = tester.getSemantics(find.bySemanticsLabel(RegExp('^Alpha Testers')));
    final up = CustomSemanticsAction.getIdentifier(const CustomSemanticsAction(label: 'Move up'));
    expect(node.getSemanticsData().customSemanticsActionIds, contains(up));
    node.owner!.performAction(node.id, SemanticsAction.customAction, up);
    await settle(tester);
    expect(_drawn(tester), ['Alpha Testers', 'Night Owls', 'Book Club']);
    // Alt and the down arrow move it a place down, once the keyboard's focus is on it, tabbed along the rail to it.
    bool onAlpha() {
      final at = FocusManager.instance.primaryFocus?.context;
      return at != null && find.descendant(of: _key('rail-circle-${_alpha.seed}'), matching: find.byElementPredicate((e) => e == at)).evaluate().isNotEmpty;
    }

    for (var i = 0; i < 12 && !onAlpha(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(onAlpha(), isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await settle(tester);
    expect(_drawn(tester), ['Night Owls', 'Alpha Testers', 'Book Club']);
    for (var i = 0; i < 12 && !onAlpha(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(onAlpha(), isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await settle(tester);
    expect(_drawn(tester), ['Alpha Testers', 'Night Owls', 'Book Club']);
    semantics.dispose();
  });

  // Drawn right to left (ar, fa, he, ur) only up and down count, and the folder's faces read from the right.
  testWidgets('right to left: moved and foldered the same, the faces in a folder from the right', (tester) async {
    await frame(tester, direction: TextDirection.rtl);
    await drag(tester, tester.getCenter(_entry(_book)), top(tester, _entry(_owls)));
    expect(_drawn(tester), ['Book Club', 'Night Owls', 'Alpha Testers']);
    await drag(tester, tester.getCenter(_entry(_alpha)), tester.getCenter(_entry(_owls)));
    final f = RailOrder.of(state).folders.single;
    expect(tester.getCenter(_key('rail-folder-mini-${f.id}-0')).dx, greaterThan(tester.getCenter(_key('rail-folder-mini-${f.id}-1')).dx));
    expect(tester.takeException(), isNull);
  });

  // Pictures of the rail with a folder, closed and open, light and dark.
  for (final dark in [false, true]) {
    for (final open in [false, true]) {
      testWidgets('pictures: a folder ${open ? 'open' : 'closed'} (${dark ? 'dark' : 'light'})', (tester) async {
        _unread(_book, 2);
        await frame(tester, dark: dark);
        final order = RailOrder.of(state);
        final present = [_k(_owls), _k(_alpha), _k(_book)];
        final id = order.combine(present, _k(_book), _k(_owls))!;
        order.recolor(id, 'indigo');
        if (open) order.toggle(id);
        await settle(tester);
        expect(tester.element(find.byType(NavRail)).tokens.isDark, dark);
        await expectLater(find.byType(NavRail), matchesGoldenFile('expected/rail-folder-${open ? 'open' : 'closed'}-${dark ? 'dark' : 'light'}.png'));
      });
    }
  }
}

class _NoRoute implements VoiceRoute {
  _NoRoute(this.me);
  @override
  final String me;
  @override
  Future<List<String>> join(String room, String token) async => const [];
  @override
  void leave(String room) {}
  @override
  void send(String room, Uint8List bytes) {}
  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => const Stream.empty();
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => const Stream.empty();
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}
