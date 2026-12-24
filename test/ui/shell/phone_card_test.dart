import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/ui/shell/nav_rail.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/shell/window_chrome.dart';
import 'package:glacier/glacier.dart';

import '../../support/drawn_ink.dart';
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

/// The computer's card (test/desktop/desk_card_test.dart) under a phone's status bar: the bar and the rail one ground in the
/// rail's tone, and the body beside the rail a card with the same round corner and hairline, on Android and the
/// iPhone, both reading directions, folded and opened out. Pictures in build/phone-card/.
void main() {
  const top = 24.0;
  const phone = Size(412, 892);
  Finder key(String k) => find.byKey(ValueKey(k));
  Color ground(WidgetTester tester, Finder at) => tester.element(at).tokens.color('glacier-bg');
  bool near(Color a, Color b) => (a.r - b.r).abs() < 2 / 255 && (a.g - b.g).abs() < 2 / 255 && (a.b - b.b).abs() < 2 / 255;

  Future<void> open(WidgetTester tester, Look look, String theme, {Size size = phone, TextDirection direction = TextDirection.ltr, NavStyle style = NavStyle.rail, double bar = top}) async {
    final sheet = (await SpaceHarness.load(tester)).sheet;
    ListPhone([
      for (final (i, n) in const ['Maya Chen', 'Jo Bloggs', 'Sam Lee'].indexed) ListPhone.conversation(i + 1, '+1555123000$i', 'See you at 7', name: n),
    ]).install();
    final state = AppState()..set(NavStyle.pref, style.name)..setTheme(theme);
    state.setLook(look);
    tester.view.padding = FakeViewPadding(top: bar * 2, bottom: 32);
    await pumpScreen(tester, sheet, const AppShell(), state, size: size, theme: theme, direction: direction);
    expect(tester.takeException(), isNull);
  }

  Future<Drawn> draw(WidgetTester tester, String name) async {
    final drawn = await Drawn.of(tester, tester.element(find.byType(AppShell)));
    drawn.keep('build/phone-card/${defaultTargetPlatform.name}-$name.png');
    return drawn;
  }

  /// The icons asked of the status bar, as the engine finds them.
  Brightness? icons(WidgetTester tester) => tester.binding.renderViews.first.debugLayer!
      .find<SystemUiOverlayStyle>(Offset(tester.view.physicalSize.width / 2, top))
      ?.statusBarIconBrightness;

  final phones = TargetPlatformVariant(const {TargetPlatform.android, TargetPlatform.iOS});

  for (final (look, theme, direction, where, size) in [
    (Look.orbit, 'dark', TextDirection.ltr, 'phone', phone),
    (Look.orbit, 'dark', TextDirection.rtl, 'phone', phone),
    (Look.orbit, 'dark', TextDirection.ltr, 'fold', Size(750, 832)),
    (Look.orbit, 'dark', TextDirection.ltr, 'sideways', Size(892, 412)),
    (Look.ghost, 'dark', TextDirection.ltr, 'phone', phone),
    (Look.ghost, 'light', TextDirection.ltr, 'phone', phone),
    (Look.porcelain, 'light', TextDirection.ltr, 'phone', phone),
  ]) {
    final name = '${look.name}-$theme-${direction.name}-$where';
    testWidgets('the status bar in the rail\'s tone and the body a card beside it ($name)', (tester) async {
      await open(tester, look, theme, size: size, direction: direction);
      final drawn = await draw(tester, name);
      final rail = tester.getRect(key('shell-rail'));
      final tone = ground(tester, find.byType(NavRail));
      final rtl = direction == TextDirection.rtl;

      // One ground: the bar from edge to edge and the rail down to its foot, with no line or band where they meet.
      expect(tester.getRect(key('shell-status-bar')), Rect.fromLTWH(0, 0, size.width, top));
      for (final x in [4.0, size.width * 0.3, size.width / 2, size.width - 4]) {
        for (final y in [2.0, top / 2, top - 0.5]) {
          expect(near(drawn.at(Offset(x, y)), tone), isTrue, reason: 'the bar at $x, $y: ${drawn.at(Offset(x, y))}, not the rail\'s $tone');
        }
      }
      for (final y in [top + 0.5, top + 2, size.height - 4]) {
        expect(near(drawn.at(Offset(rtl ? rail.right - 2 : 2, y)), tone), isTrue, reason: 'the rail at $y');
      }
      expect(icons(tester), theme == 'dark' ? Brightness.light : Brightness.dark);

      // The corner, the computer's own size, under the bar on the rail's side: the rail's tone outside the round, the
      // list's inside it, and the hairline on from it to the window's end.
      const r = UnderStrip.corner;
      final corner = tester.getRect(key('shell-card-corner'));
      expect(corner, Rect.fromLTWH(rtl ? rail.left - r : rail.right, top, r, r));
      Offset inside(double dx, double dy) => Offset(rtl ? corner.right - dx : corner.left + dx, corner.top + dy);
      expect(near(drawn.at(inside(1, 1)), tone), isTrue, reason: 'outside the round');
      expect(near(drawn.at(inside(r - 1, r - 1)), ground(tester, find.descendant(of: key('shell-side'), matching: find.byType(Offstage)).first)), isTrue, reason: 'inside it, the list');
      expect(tester.getRect(key('shell-card-top')), Rect.fromLTRB(rtl ? 0 : corner.right, top, rtl ? corner.left : size.width, top + 1));
    }, variant: phones);
  }

  testWidgets('a page over the list has no corner, at rest or on its way', (tester) async {
    await open(tester, Look.orbit, 'dark');
    final android = defaultTargetPlatform == TargetPlatform.android;
    final tone = ground(tester, find.byType(NavRail));
    final at = tester.getRect(key('shell-card-corner')).topLeft + const Offset(1, 1);
    const page = Color(0xFF336699);
    tester.state<AppShellState>(find.byType(AppShell)).show(const ColoredBox(color: page), showing: 'contacts');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    // Where the list still is the bar and the rail are as they were.
    var drawn = await Drawn.of(tester, tester.element(find.byType(AppShell)));
    expect(near(drawn.at(const Offset(4, top / 2)), tone), isTrue);
    expect(near(drawn.at(const Offset(4, top + 4)), tone), isTrue);
    // Nearly over: the page covers the corner, which is under it.
    await tester.pump(const Duration(milliseconds: 200));
    expect(key('shell-card-corner'), findsOneWidget, reason: 'still on its way');
    drawn = await Drawn.of(tester, tester.element(find.byType(AppShell)));
    expect(drawn.at(at), page, reason: 'the page is over the corner');
    await settle(tester);

    expect(key('shell-card-corner'), findsNothing);
    drawn = await draw(tester, 'page');
    expect(drawn.at(Offset(at.dx, top + 2)), page);
    expect(drawn.at(const Offset(1, top + 2)), page);
    // On Android the bar stays in its one tone over every page, the hairline now the whole width; an iPhone's page has
    // the bar for its own, as it did.
    expect(near(drawn.at(const Offset(200, top / 2)), android ? tone : page), isTrue);
    if (android) {
      expect(tester.getRect(key('shell-card-top')), Rect.fromLTWH(0, top, phone.width, 1));
    } else {
      expect(key('shell-card-top'), findsNothing);
      expect(key('shell-status-bar'), findsNothing);
    }

    tester.state<AppShellState>(find.byType(AppShell)).close();
    await settle(tester);
    expect(key('shell-card-corner'), findsOneWidget, reason: 'the list is back');
  }, variant: phones);

  testWidgets('no card where a computer has none, without the rail; nor with no status bar over the window', (tester) async {
    await open(tester, Look.orbit, 'dark', style: NavStyle.classic);
    expect(key('shell-card-corner'), findsNothing);
    expect(key('shell-card-top'), findsNothing);
    await open(tester, Look.orbit, 'dark', bar: 0);
    expect(key('shell-card-corner'), findsNothing);
    expect(key('shell-card-top'), findsNothing);
  }, variant: phones);
}
