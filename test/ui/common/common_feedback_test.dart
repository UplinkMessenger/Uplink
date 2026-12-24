// Small shared parts: where the update banner sits under a header (lib/ui/common/page.dart), the spinner, the line
// above unread messages, and the dates of a digest.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/common/common.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

void main() {
  testWidgets('the update banner follows the lowest visible header on the active page', (t) async {
    final covered = ValueNotifier(false);
    addTearDown(covered.dispose);
    const marker = ValueKey('list header');
    await t.pumpWidget(
      WidgetsApp(
        color: const Color(0xff223344),
        pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(settings: settings, pageBuilder: (c, _, _) => builder(c)),
        home: Stack(
          children: [
            const Positioned(top: 42, left: 0, right: 0, child: HeaderEnd()),
            Positioned(
              top: 106,
              left: 30,
              width: 360,
              child: HeaderColumn(
                left: 30,
                width: 360,
                child: ValueListenableBuilder<bool>(
                  valueListenable: covered,
                  builder: (_, value, child) => HeaderCover(covered: value, child: child!),
                  child: const HeaderEnd(key: marker),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    final before = HeaderEnd.changed.value;
    expect(HeaderEnd.lowestRect(), const Rect.fromLTWH(30, 106, 360, 0));
    covered.value = true;
    await t.pump();
    expect(HeaderEnd.changed.value, greaterThan(before));
    expect(HeaderEnd.lowest(), 42);
    expect(HeaderEnd.lowestRect()!.width, double.infinity);
    covered.value = false;
    await t.pump();
    final nav = Navigator.of(t.element(find.byKey(marker)));
    nav.push(
      PageRouteBuilder<void>(
        opaque: false,
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (context, _, _) => const Column(children: [SizedBox(height: 20), HeaderEnd()]),
      ),
    );
    await t.pumpAndSettle();
    expect(HeaderEnd.lowest(), 20, reason: 'the previous page is still mounted beneath this route');
    nav.pop();
    await t.pumpAndSettle();
    expect(HeaderEnd.lowest(), 106);
    await t.pumpWidget(const SizedBox());
    expect(HeaderEnd.lowestRect(), isNull);
  });

  testWidgets('a labelled spinner announces progress once, respects reduced motion and repaints on a theme change', (t) async {
    final h = await SpaceHarness.load(t);
    final app = AppState();
    const label = 'Loading voice notes';
    Future<CustomPainter> show(String theme, {bool reduced = false}) async {
      app.setTheme(theme);
      await pumpScreen(
        t,
        h.sheet,
        Center(
          child: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
              child: const GhostSpinner(size: 32, label: label),
            ),
          ),
        ),
        app,
        theme: theme,
      );
      final spinner = find.byType(GhostSpinner);
      expect(find.bySemanticsLabel(label), findsOneWidget);
      expect(find.text(label), findsOneWidget);
      final ring = find.descendant(of: spinner, matching: find.byType(CustomPaint));
      expect(t.getSize(ring), const Size.square(32));
      final painter = t.widget<CustomPaint>(ring).painter!;
      // It goes round by being painted again, and is still with motion reduced.
      var turned = 0;
      void turns() => turned++;
      painter.addListener(turns);
      await t.pump(const Duration(milliseconds: 100));
      painter.removeListener(turns);
      expect(turned, reduced ? 0 : greaterThan(0));
      return painter;
    }

    final light = await show('light');
    final reduced = await show('light', reduced: true);
    expect(reduced.shouldRepaint(light), isFalse);
    final dark = await show('dark', reduced: true);
    expect(dark.shouldRepaint(reduced), isTrue);
    await t.pumpWidget(const SizedBox());
  });

  test('the unread divider repaints when ink, weight or tag extension changes', () {
    const ink = Color(0xffab4262);
    const base = GhostHem(color: ink);
    expect(const GhostHem(color: ink).shouldRepaint(base), isFalse);
    expect(const GhostHem(color: Color(0xfffbaf22)).shouldRepaint(base), isTrue);
    expect(const GhostHem(color: ink, stroke: 3).shouldRepaint(base), isTrue);
    expect(const GhostHem(color: ink, tail: 9).shouldRepaint(base), isTrue);
  });

  test('digest date ranges include both years when they cross New Year', () {
    expect(shortDateRange(DateTime(2025, 12, 30), DateTime(2026, 1, 6)), 'Dec 30, 2025 – Jan 6, 2026');
    expect(shortDateRange(DateTime(2026, 1, 30), DateTime(2026, 2, 2)), 'Jan 30 – Feb 2');
    expect(shortDateRange(DateTime(2026, 2, 2), DateTime(2026, 2, 6)), 'Feb 2 – 6');
  });
}
