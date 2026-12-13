import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/ui/desk_title_bar.dart';
import 'package:ghost_messaging/looks.dart';
import 'package:ghost_messaging/ui/nav_style.dart';
import 'package:ghost_messaging/ui/shell.dart';
import 'package:ghost_messaging/ui/window_chrome.dart';

import 'support/drawn_ink.dart';
import 'support/list_harness.dart';
import 'support/space_call_harness.dart';

/// The computer's window as Discord's and Slack's are (Matt, 2026-12-12: "make the top titlebar on mac the same color
/// as the navigation rail and make the top corner of the app rounded so the main body of the app feels like it flows
/// into a card"): the title strip in the rail's tone, and the body beside the rail a card whose top corner is round.
/// Pictures in build/desk-card/.
void main() {
  for (final (look, theme, direction) in [
    (Look.ghost, 'dark', TextDirection.ltr),
    (Look.ghost, 'light', TextDirection.ltr),
    (Look.ghost, 'dark', TextDirection.rtl),
    (Look.mist, 'light', TextDirection.ltr),
    (Look.lamplight, 'dark', TextDirection.ltr),
    (Look.sharp, 'dark', TextDirection.ltr),
  ]) {
    final name = '${look.name}-$theme-${direction.name}';
    testWidgets('the strip in the rail\'s tone and the body a card beside it ($name)', (tester) async {
      final sheet = (await SpaceHarness.load(tester)).sheet;
      ListPhone([ListPhone.conversation(1, '+15551230001', 'See you at 7', name: 'Maya Chen')]).install();
      final state = AppState()..set(NavStyle.pref, NavStyle.rail.name);
      state.setLook(look);
      final nav = GlobalKey<NavigatorState>();
      await pumpScreen(
        tester,
        sheet,
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [DeskTitleBar(navigator: nav), const Expanded(child: UnderStrip(child: AppShell()))]),
        state,
        size: const Size(1100, 700),
        platform: 'desktop',
        theme: theme,
        direction: direction,
      );
      await settle(tester);
      expect(tester.takeException(), isNull);
      final drawn = await Drawn.of(tester, tester.element(find.byType(Column).first));
      drawn.keep('build/desk-card/$name.png');
      final rtl = direction == TextDirection.rtl;
      final rail = tester.getRect(find.byKey(const ValueKey('shell-rail')));
      final strip = tester.getRect(find.byKey(const ValueKey('desk-title-bar')));
      // The strip and the rail are one tone.
      final x = rail.center.dx;
      expect(drawn.at(Offset(x, rail.bottom - 4)), drawn.at(Offset(rtl ? 1100 - 300 : 300, strip.center.dy)), reason: 'the rail\'s ground and the strip\'s, away from their buttons');
      // The card's corner: the rail's tone at its very corner, the body's a little way in.
      final corner = tester.getRect(find.byKey(const ValueKey('shell-card-corner')));
      expect(corner.top, strip.bottom);
      final out = Offset(rtl ? corner.right - 1 : corner.left + 1, corner.top + 1);
      expect(drawn.at(out), drawn.at(Offset(x, rail.bottom - 4)), reason: 'outside the round, the rail\'s tone');
      expect(find.byKey(const ValueKey('shell-card-top')), findsOneWidget);
    });
  }
}
