import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/settings_type.dart' show pageText;
import 'package:ghost_messaging/ui/chat/flat_line.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show InboxQuote;

import '../../support/drawn_ink.dart';
import '../../support/list_harness.dart';

/// A message that is quoted, and one that mentions you, stand on a ground of their own with no bar down either edge
/// (docs/development/interface.md, rule 1), and their words start as far from the edge they are read from, whichever
/// way round the app is drawn. Arabic, Hebrew, Persian and Urdu draw it mirrored (lib/l10n/words.dart). Each is drawn
/// here both ways round and looked at dot by dot.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// [child] alone on the page's ground, 300 wide in the middle of a phone's screen, drawn [direction].
  Widget alone(TextDirection direction, WidgetBuilder child) => Directionality(
        key: ValueKey(direction),
        textDirection: direction,
        child: Builder(builder: (context) => ColoredBox(color: context.tokens.color('glacier-bg'), child: Center(child: SizedBox(width: 300, child: child(context))))),
      );

  /// The ground [widget] paints: a box with corners, or a plain wash.
  Rect boxOf(WidgetTester tester, Finder widget) =>
      tester.getRect(find.descendant(of: widget, matching: find.byWidgetPredicate((w) => w is DecoratedBox || w is ColoredBox)).first);

  /// Whether [box] has a bar down its left edge and down its right, as drawn: a dot in the 3 at the edge that is not
  /// the colour of the dots just past them, half way down (where a corner's curve is not, and the words are further in).
  Future<({bool left, bool right})> bars(WidgetTester tester, Rect box) async {
    final drawn = await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single);
    bool barred(double edge, double inward) => drawn.at(Offset(edge + inward * 1.5, box.center.dy)) != drawn.at(Offset(edge + inward * 4.5, box.center.dy));
    return (left: barred(box.left, 1), right: barred(box.right, -1));
  }

  /// [widget] has a ground with no bar on either side, and [words] start [gap] in from the edge they are read from.
  Future<void> plainGround(WidgetTester tester, Finder widget, TextDirection direction, {required Finder words, required double gap, double extra = 0}) async {
    final box = boxOf(tester, widget);
    expect(box.width, 300 + 2 * extra, reason: '$direction: the wash extends equally into both gutters');
    expect(await bars(tester, box), (left: false, right: false), reason: '$direction: no bar down either edge');
    final said = tester.getRect(words);
    expect(direction == TextDirection.ltr ? said.left - box.left : box.right - said.right, moreOrLessEquals(gap, epsilon: 0.01), reason: '$direction: the words start as far from the edge');
    expect(tester.takeException(), isNull, reason: '$direction');
  }

  testWidgets('a quoted message over a channel\'s line is a plain ground, mirrored too', (tester) async {
    final sheet = await loadSheet(tester);
    for (final direction in TextDirection.values) {
      await pumpScreen(tester, sheet, alone(direction, (context) => FlatQuote(who: 'Maya Chen', text: 'See you at 7', ink: context.tokens.color('app-ink'))), AppState());
      final t = tester.element(find.byType(FlatQuote)).tokens;
      await plainGround(tester, find.byType(FlatQuote), direction, words: find.text('Maya Chen'), gap: t.space(2));
    }
  });

  testWidgets('a quoted message in a bubble is a plain ground, mirrored too', (tester) async {
    final sheet = await loadSheet(tester);
    for (final direction in TextDirection.values) {
      await pumpScreen(tester, sheet, alone(direction, (context) => InboxQuote(sender: 'Maya Chen', text: 'See you at 7', ink: context.tokens.color('app-ink'))), AppState());
      final t = tester.element(find.byType(InboxQuote)).tokens;
      await plainGround(tester, find.byType(InboxQuote), direction, words: find.text('Maya Chen'), gap: t.space(2));
    }
  });

  testWidgets('a message that mentions you is on a wash alone, mirrored too', (tester) async {
    final sheet = await loadSheet(tester);
    for (final direction in TextDirection.values) {
      await pumpScreen(
        tester,
        sheet,
        alone(
          direction,
          // A run's second message: no face, so the wash is bare by both its edges.
          (context) => FlatLine(
            name: 'Maya Chen',
            at: DateTime(2026, 12, 4, 14, 30),
            first: false,
            mentionsMe: true,
            face: (size) => SizedBox.square(dimension: size),
            body: (context, maxWidth) => Text('@matt are you in?', style: pageText(context.tokens, context.tokens.fontSize('md'), color: context.tokens.color('app-ink'))),
          ),
        ),
        AppState(),
      );
      final t = tester.element(find.byType(FlatLine)).tokens;
      // The wash's own room, and the gutter a run's first message has its face in.
      final extra = 12 - t.space(1);
      await plainGround(tester, find.byType(FlatLine), direction, words: find.text('@matt are you in?'), gap: FlatLine.wordsLeft(t) + extra, extra: extra);
    }
  });
}
