import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/kit/gradient_fill.dart' show GradientShapes;
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart' show ConversationsScreen;
import 'package:ghost_messaging/ui/name_tags/name_tags.dart' show NameTag;
import 'package:ghost_messaging/ui/shell/nav_bar.dart' show NavRing;
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind;

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/profile_art.dart';

/// New and More under the circles, scrolling with them, and your profile and Settings as a panel over the foot of
/// the rail and the list together (Matt, 2026-12-10: "also justify the +, friends buttons under the circles in the same
/// sliding part of the navigation rail, make the profile render over the bottom of the sidebar like discord does in
/// this screenshot but replace the notification bell with the settings button"; lib/ui/people/profile_bubble.dart's
/// ProfilePanel, lib/ui/shell/nav_rail.dart, lib/ui/shell/shell.dart).
///
/// Since 2026-12-11 that panel is an island, plain where you wear none ("Show plain name"). What it grows to hold is
/// test/ui/people/profile_island_test.dart's.
Finder _key(String k) => find.byKey(ValueKey(k));

Circle _circle(int i) => Circle(
      seed: '${i % 10}' * 64,
      owner: '',
      manifest: CircleManifest(owner: '', version: 1, name: 'Circle $i', hue: 'indigo', icon: 'sparkles', spaces: [CircleSpace(seed: '${i % 10}a' * 32, name: 'General', kind: SpaceKind.text)]),
    );

Future<void> _fonts() async {
  final loader = FontLoader('Inter Variable')
    ..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
  await loader.load();
}

const _wide = Size(1000, 760);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_fonts);
  late AppState state;

  setUp(() {
    ListPhone([ListPhone.conversation(1, '+15551230001', 'See you at 7', name: 'Maya Chen')]).install();
    state = AppState();
  });
  tearDown(Circles.instance.clear);

  Future<void> frame(WidgetTester tester, {Size size = _wide, int circles = 3, Cosmetics? wearing, bool dark = false, TextDirection? direction, String name = 'Matt'}) async {
    final store = MemoryMeStore()..set('me_username', 'matt')..set('me_display', name);
    if (wearing != null) store.set('me_cosmetics', jsonEncode(wearing.toJson()));
    await tester.runAsync(() => Me.instance.start(store, ValueNotifier(0), () => null));
    addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
    for (var i = 0; i < circles; i++) {
      await Circles.instance.join(_circle(i));
    }
    state.set(NavStyle.pref, NavStyle.rail.name);
    state.setTheme(dark ? 'dark' : 'light');
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), state, size: size, platform: 'desktop', direction: direction);
  }

  final circlesList = find.byKey(const PageStorageKey('rail-circles'));

  testWidgets('Contacts scrolls between Wallet and New below the last circle', (tester) async {
    await frame(tester, size: const Size(1000, 520), circles: 10);
    final contacts = _key('rail-contacts');
    expect(contacts.hitTestable(), findsNothing);
    expect(_key('rail-new').hitTestable(), findsNothing);
    await tester.dragUntilVisible(_key('rail-new'), circlesList, const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(find.descendant(of: circlesList, matching: _key('rail-new')), findsOneWidget);
    // No circle's plus beside New's: New's plus starts a circle or joins one too.
    expect(_key('rail-add-circle'), findsNothing);
    final last = tester.getRect(_key('rail-circle-${_circle(9).seed}'));
    expect(tester.getRect(_key('rail-new')).top, greaterThan(last.bottom - 1));
    // Scrolled to the end, the plus is clear of the panel over the rail's foot.
    await tester.drag(circlesList, const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.getRect(_key('rail-new')).bottom, lessThanOrEqualTo(tester.getRect(_key('profile-panel')).top));
    expect(tester.widget<NavRing>(contacts).item.label, 'Contacts');
    final initial = tester.getRect(contacts);
    expect(initial.top, greaterThan(tester.getRect(_key('rail-wallet')).bottom - 1));
    expect(initial.bottom, lessThan(tester.getRect(_key('rail-new')).top + 1));
    expect(contacts.hitTestable(), findsOneWidget);
    final before = tester.getRect(_key('rail-new')).top;
    await tester.drag(circlesList, const Offset(0, 60));
    await tester.pumpAndSettle();
    expect(tester.getRect(_key('rail-new')).top, greaterThan(before + 30));
    final delta = tester.getRect(_key('rail-new')).top - before;
    expect(tester.getRect(contacts).top - initial.top, closeTo(delta, 1));
    expect(contacts.hitTestable(), findsOneWidget);
  });

  testWidgets('at rest the island is your face, your name and Settings at the rail\'s foot, and no wider than the three', (tester) async {
    await frame(tester);
    final panel = tester.getRect(_key('profile-panel'));
    final rail = tester.getRect(_key('shell-rail')), side = tester.getRect(_key('shell-side'));
    expect(panel.left, lessThan(rail.right), reason: 'from the rail');
    expect(panel.left, greaterThanOrEqualTo(6), reason: 'a little space between it and the window\'s edge');
    expect(panel.right, lessThan(side.center.dx), reason: 'no wider than what is in it: the list\'s foot is clear');
    expect(panel.bottom, lessThan(side.bottom));
    // Your face inside it, a step in from its start, top and foot, with how you are shown on it; your name a step
    // after it, plain where you wear no nameplate; Settings a step after that,
    // in the island's round end ("with the settings cog included to the right").
    final face = tester.getRect(_key('profile-bubble-face')), name = tester.getRect(_key('island-name')), settings = tester.getRect(_key('rail-settings'));
    expect(face.left, greaterThan(panel.left + 2));
    expect(face.top, greaterThan(panel.top + 2));
    expect(face.bottom, lessThan(panel.bottom - 2));
    expect(face.width, closeTo(46, 1));
    expect(_key('profile-bubble-mode-online'), findsOneWidget);
    expect(find.descendant(of: _key('island-name'), matching: find.text('Matt')), findsOneWidget);
    expect(_key('island-plate'), findsNothing);
    expect(name.left, greaterThan(face.right));
    expect(name.center.dy, closeTo(panel.center.dy, 1));
    expect(settings.left - name.right, closeTo(name.left - face.right, 0.5), reason: 'the same step before the name and after it');
    expect(settings.right, lessThan(panel.right));
    expect(settings.center.dy, closeTo(panel.center.dy, 1));
    expect(panel.right - settings.right, closeTo(settings.top - panel.top, 2), reason: 'centred in the round end');
    // A capsule: its ends as round as it is tall.
    final shape = tester.widget<Container>(_key('profile-panel')).decoration! as BoxDecoration;
    expect((shape.borderRadius! as BorderRadius).topLeft.x, closeTo(panel.height / 2, 0.5));
    // No word for how you are shown: the mark on your face says it.
    expect(find.text('Online'), findsNothing);
    // It keeps the room the panel had: the lists end clear of it.
    expect(side.bottom - AppShell.pillRoom(tester.element(find.byType(ConversationsScreen).first)), lessThanOrEqualTo(panel.top));
    // Settings is the circle at its end, and only there: no face and no Settings left at the rail's foot.
    expect(_key('rail-settings'), findsOneWidget);
    expect(_key('rail-profile'), findsOneWidget);
    expect(find.descendant(of: _key('shell-rail'), matching: _key('rail-settings')), findsNothing);
    // The name is part of what opens your card.
    await tester.tapAt(name.center);
    await settle(tester);
    expect(_key('profile-peek-name'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // A name too long for the foot is cut short, and the island stops at the list's edge with Settings still in it.
  testWidgets('a long name is cut short: the island no wider than the foot', (tester) async {
    await frame(tester, name: 'Matt Wilson the Very Long Named of the Northern Reaches and Beyond');
    final panel = tester.getRect(_key('profile-panel')), side = tester.getRect(_key('shell-side'));
    final name = tester.getRect(_key('island-name')), settings = tester.getRect(_key('rail-settings'));
    expect(panel.right, lessThan(side.right));
    expect(panel.right, greaterThan(side.right - 16), reason: 'across the foot, as when it has grown');
    expect(name.right, lessThan(settings.left));
    expect(settings.right, lessThan(panel.right));
    expect(panel.right - settings.right, closeTo(settings.top - panel.top, 2));
    expect(tester.takeException(), isNull);
  });

  // No name chosen: your username, as everywhere you are named.
  testWidgets('no display name: your username', (tester) async {
    await frame(tester, name: '');
    expect(find.descendant(of: _key('island-name'), matching: find.text('matt')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Where you wear one, your
  // name on it is between your face and Settings while the island holds nothing else; the island is as much wider.
  testWidgets('a nameplate worn: at rest your name is on it, between your face and Settings', (tester) async {
    NameTag.debugTime = 0;
    addTearDown(() => NameTag.debugTime = null);
    await frame(tester);
    final plain = tester.getRect(_key('profile-panel'));
    expect(_key('island-plate'), findsNothing, reason: 'none worn: your name plain');
    await frame(tester, wearing: const Cosmetics(nameplate: 'galaxy-5-prismatic-uplink'));
    expect(_key('island-name'), findsNothing, reason: 'on the plate, once');
    final panel = tester.getRect(_key('profile-panel')), side = tester.getRect(_key('shell-side'));
    final face = tester.getRect(_key('profile-bubble-face')), plate = tester.getRect(_key('island-plate')), settings = tester.getRect(_key('rail-settings'));
    expect(find.descendant(of: _key('island-plate'), matching: find.byType(NameTag)), findsOneWidget);
    expect(tester.widget<NameTag>(find.descendant(of: _key('island-plate'), matching: find.byType(NameTag))).id, 'galaxy-5-prismatic-uplink');
    expect(plate.left, greaterThan(face.right));
    expect(plate.right, lessThan(settings.left));
    expect(plate.top, greaterThan(panel.top), reason: 'a step clear of its top and foot');
    expect(plate.bottom, lessThan(panel.bottom));
    expect(plate.width, greaterThan(40));
    // The island is as wide as the plate makes it, and otherwise as it is with a plain name: where it starts, how
    // tall, the same step before the plate and after it, Settings centred in its round end.
    expect(panel.left, plain.left);
    expect(panel.top, plain.top);
    expect(panel.height, plain.height);
    expect(settings.left - plate.right, closeTo(plate.left - face.right, 0.5));
    expect(panel.right, lessThan(side.right));
    expect(panel.right - settings.right, closeTo(settings.top - panel.top, 2));
    // The plate is part of what opens your card.
    await tester.tapAt(plate.center);
    await settle(tester);
    expect(_key('profile-peek-name'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // A name too long for the foot: the plate is made smaller to fit, and the island stops at the list's edge.
  testWidgets('a nameplate worn on a long name: made smaller to fit, the island no wider than the foot', (tester) async {
    NameTag.debugTime = 0;
    addTearDown(() => NameTag.debugTime = null);
    await frame(tester, name: 'Matt Wilson the Very Long Named of the Northern Reaches', wearing: const Cosmetics(nameplate: 'galaxy-5-prismatic-uplink'));
    final panel = tester.getRect(_key('profile-panel')), side = tester.getRect(_key('shell-side'));
    final plate = tester.getRect(_key('island-plate')), settings = tester.getRect(_key('rail-settings'));
    expect(panel.right, lessThan(side.right));
    expect(plate.right, lessThan(settings.left));
    expect(settings.right, lessThan(panel.right));
    expect(tester.takeException(), isNull);
  });

  testWidgets('its Settings button opens Settings, and wears its count', (tester) async {
    await frame(tester);
    expect(tester.widget<NavRing>(_key('rail-settings')).shown, isFalse);
    await tester.tap(_key('rail-settings'));
    await settle(tester);
    expect(tester.widget<NavRing>(_key('rail-settings')).shown, isTrue);
    expect(find.text('Search settings'), findsOneWidget);
  });

  testWidgets('the pointer on your face changes nothing, and Settings is round', (tester) async {
    await frame(tester);
    BoxDecoration? ringOf() => tester
        .widgetList<Container>(find.descendant(of: _key('rail-settings'), matching: find.byType(Container)))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .firstWhere((d) => d.border != null);
    final ring = ringOf()!;
    final size = tester.getSize(_key('rail-settings'));
    expect((ring.borderRadius! as BorderRadius).topLeft.x, greaterThanOrEqualTo(size.width / 2), reason: 'a circle, not a square');
    Iterable<Object?> panelPaint() => [
          for (final c in tester.widgetList<Container>(find.descendant(of: _key('rail-profile'), matching: find.byType(Container)))) c.decoration,
          for (final a in tester.widgetList<AnimatedScale>(find.descendant(of: _key('rail-profile'), matching: find.byType(AnimatedScale)))) a.scale,
        ];
    final before = panelPaint().toList();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(_key('profile-bubble-face')));
    await tester.pumpAndSettle();
    expect(panelPaint().toList(), before, reason: 'nothing lights or grows with the pointer on your face');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a press on your face hangs your card above the island, and a second puts it away', (tester) async {
    await frame(tester);
    expect(_key('profile-peek-name'), findsNothing);
    await tester.tap(_key('profile-bubble-face'));
    await settle(tester);
    expect(_key('profile-peek-name'), findsOneWidget);
    expect(tester.getRect(_key('profile-peek-all')).bottom, lessThan(tester.getRect(_key('profile-panel')).top));
    await tester.tap(_key('profile-bubble-face'));
    await settle(tester);
    expect(_key('profile-peek-name'), findsNothing);
  });

  testWidgets('the lists leave the panel room at their foot', (tester) async {
    await frame(tester);
    final scope = tester.element(find.byType(ConversationsScreen).first);
    expect(AppShell.pillRoom(scope), greaterThanOrEqualTo(tester.getSize(_key('profile-panel')).height));
  });

  // What scrolls behind the panel fades out under it, in the rail's tone and the list's.
  testWidgets('under the panel the rail and the list fade out, each in its own tone', (tester) async {
    await frame(tester);
    final panel = tester.getRect(_key('profile-panel')), face = tester.getRect(_key('profile-bubble-face'));
    final rail = tester.getRect(_key('shell-rail')), side = tester.getRect(_key('shell-side'));
    final railFade = tester.getRect(_key('shell-profile-fade-rail')), sideFade = tester.getRect(_key('shell-profile-fade-side'));
    expect(railFade.left, rail.left);
    expect(railFade.right, rail.right);
    expect(sideFade.left, side.left, reason: 'the line between the rail and the list left showing');
    expect(sideFade.right, side.right);
    for (final fade in [railFade, sideFade]) {
      expect(fade.bottom, side.bottom, reason: 'down to the window\'s foot');
      expect(fade.top, lessThan(face.top - 16), reason: 'beginning above the panel, so what nears it fades');
    }
    expect(panel.right, lessThan(sideFade.right));
    // Laid under the panel, and no press is taken from what is behind it.
    for (final fade in ['shell-profile-fade-rail', 'shell-profile-fade-side']) {
      expect(find.descendant(of: _key(fade), matching: find.byType(IgnorePointer)), findsWidgets);
    }
    // At the list's end what is last stands clear of the fade: only what scrolls on fades.
    expect(side.bottom - AppShell.pillRoom(tester.element(find.byType(ConversationsScreen).first)), lessThanOrEqualTo(sideFade.top + 0.5));
    final order = tester.allElements.map((e) => e.widget.key).whereType<ValueKey<String>>().map((k) => k.value).toList();
    expect(order.indexOf('shell-profile-fade-side'), lessThan(order.indexOf('shell-profile-panel')));
    expect(tester.takeException(), isNull);
  });

  // The fade ends over a plain box of the tone, the two meeting where the panel begins, between two pixels as often as not.
  // Where the fade is poured (GradientShapes) the box is put in place of what is beneath it: laid over it, as anywhere
  // else, it let the list show in a line along the panel's top.
  testWidgets('where the fade under the panel ends nothing of the list shows through', (tester) async {
    addTearDown(() => GradientShapes.hereForTest = null);
    for (final poured in [true, false]) {
      GradientShapes.hereForTest = poured;
      await tester.pumpWidget(const SizedBox());
      await frame(tester);
      for (final fade in ['shell-profile-fade-rail', 'shell-profile-fade-side']) {
        final boxes = find.descendant(of: _key(fade), matching: find.byType(DecoratedBox));
        expect(boxes, findsNWidgets(2));
        expect(tester.getRect(boxes.first).bottom, tester.getRect(boxes.last).top);
        expect(tester.getRect(boxes.last).top, closeTo(tester.getRect(_key('profile-panel')).top, 0.01));
        BoxDecoration of(Finder box) => tester.widget<DecoratedBox>(box).decoration as BoxDecoration;
        final tone = of(boxes.last);
        expect(tone.color, (of(boxes.first).gradient! as LinearGradient).colors.last);
        expect(tone.color!.a, 1);
        expect(tone.backgroundBlendMode, poured ? BlendMode.src : null);
      }
    }
  });

  // Right to left (ar, fa, he, ur): the island at the window's right, your face at its right end, Settings at its left.
  testWidgets('right to left: the island at the right, Settings to the left of your face', (tester) async {
    NameTag.debugTime = 0;
    addTearDown(() => NameTag.debugTime = null);
    // A nameplate worn: between the two, your face at its right.
    await frame(tester, direction: TextDirection.rtl, wearing: const Cosmetics(nameplate: 'galaxy-5-prismatic-uplink'));
    final plate = tester.getRect(_key('island-plate'));
    expect(plate.right, lessThan(tester.getRect(_key('profile-bubble-face')).left));
    expect(plate.left, greaterThan(tester.getRect(_key('rail-settings')).right));
    expect(tester.getRect(_key('profile-panel')).right, lessThanOrEqualTo(tester.view.physicalSize.width / tester.view.devicePixelRatio - 6));
    await frame(tester, direction: TextDirection.rtl);
    final wide = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    final panel = tester.getRect(_key('profile-panel'));
    final face = tester.getRect(_key('profile-bubble-face')), settings = tester.getRect(_key('rail-settings'));
    expect(panel.right, lessThanOrEqualTo(wide - 6));
    final name = tester.getRect(_key('island-name'));
    expect(name.right, lessThan(face.left), reason: 'your name to the left of your face');
    expect(name.left, greaterThan(settings.right));
    expect(panel.left, greaterThan(tester.getRect(_key('shell-side')).center.dx), reason: 'no wider than the three');
    expect(face.right, lessThan(panel.right - 2));
    expect(settings.right, lessThan(face.left));
    expect(settings.left - panel.left, closeTo(settings.top - panel.top, 2), reason: 'centred in the round end');
    expect(tester.takeException(), isNull);
  });

  // A picture of a list and a rail full to the panel: what is behind it fades out under it.
  testWidgets('pictures: the panel over a full list (dark)', (tester) async {
    // Each dated in a year gone, drawn the same whatever today is.
    ListPhone([
      for (var i = 1; i <= 14; i++) {...ListPhone.conversation(i, '+1555123${'$i'.padLeft(4, '0')}', 'Message $i', name: 'Person $i'), 'date': DateTime(2020, 1, 20 - i).millisecondsSinceEpoch},
    ]).install();
    NameTag.debugTime = 0;
    addTearDown(() => NameTag.debugTime = null);
    await frame(tester, size: const Size(760, 520), dark: true, circles: 10);
    await settleProfileArt(tester);
    // Partway down, rows and circles under the panel.
    await tester.drag(find.descendant(of: _key('shell-side'), matching: find.byType(Scrollable)).first, const Offset(0, -90));
    await tester.drag(circlesList, const Offset(0, -90));
    await tester.pumpAndSettle();
    await expectLater(find.byType(WidgetsApp), matchesGoldenFile('expected/profile-panel-dark-full.png'));
  });

  // Pictures of the window's bottom left with the island at rest, your name between your face and Settings: light,
  // dark, a nameplate worn (your name on it), and right to left.
  for (final (name, dark, rtl, plate) in [('light', false, false, false), ('dark', true, false, false), ('dark-plate', true, false, true), ('light-rtl', false, true, false)]) {
    testWidgets('pictures: the panel ($name)', (tester) async {
      // No conversation, whose time would be today's, and the plate still at one moment.
      ListPhone([]).install();
      NameTag.debugTime = 0;
      addTearDown(() => NameTag.debugTime = null);
      await frame(tester, size: const Size(760, 520), dark: dark, direction: rtl ? TextDirection.rtl : null, wearing: plate ? const Cosmetics(nameplate: 'galaxy-5-prismatic-uplink') : null);
      // Graphite keeps the rail compact. Its equipped nameplate is visible
      // inside the profile, rather than beside the rail icon.
      if (plate) {
        await tester.tap(_key('rail-profile'));
        await settle(tester);
        expect(_key('profile-peek-plate'), findsOneWidget);
      }
      await settleProfileArt(tester);
      await expectLater(find.byType(WidgetsApp), matchesGoldenFile('expected/profile-panel-$name.png'));
    });
  }
}
