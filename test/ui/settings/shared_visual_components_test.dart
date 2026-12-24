// Small drawing parts used all over the app: watched rows, the held and edited marks, menu shortcuts, loading shapes,
// pixel emoji and the developer's test status page.
import 'package:flutter/rendering.dart' show BoxHitTestResult;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/pixel_emoji.dart';
import 'package:ghost_messaging/dev/test_status.dart';
import 'package:ghost_messaging/kit/context_menu.dart';
import 'package:ghost_messaging/ui/common/boned.dart';
import 'package:ghost_messaging/ui/chat/flat_line.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/settings/test_status_pane.dart';
import 'package:ghost_messaging/ui/calls/watched.dart';
import 'package:glacier/glacier.dart' show GlacierContext, PressState;

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

class _Presence extends ValueNotifier<int> {
  _Presence(super.value);
  bool get attached => hasListeners;
}

void main() {
  testWidgets('A watched row detaches from its old source and redraws only for visible changes', (t) async {
    final first = _Presence(1), second = _Presence(2);
    final current = ValueNotifier(first);
    addTearDown(() {
      current.dispose();
      first.dispose();
      second.dispose();
    });
    var builds = 0;
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ValueListenableBuilder<ValueNotifier<int>>(
          valueListenable: current,
          builder: (_, source, _) => Watched(
            listenable: source,
            of: () => [source.value.isEven],
            builder: (_) {
              builds++;
              return Text(source.value.isEven ? 'Online' : 'Away');
            },
          ),
        ),
      ),
    );
    expect(find.text('Away'), findsOneWidget);
    current.value = second;
    await t.pump();
    expect(find.text('Online'), findsOneWidget);
    expect(first.attached, isFalse);
    final changed = builds;
    first.value = 3;
    second.value = 4;
    await t.pump();
    await t.pump();
    expect(builds, changed);
    second.value = 5;
    await t.pump();
    await t.pump();
    expect(find.text('Away'), findsOneWidget);
    expect(builds, changed + 1);
    await t.pumpWidget(const SizedBox());
    expect(second.attached, isFalse);
  });

  test('Held-message annotation keeps the edited marker typography and dims the author ink', () {
    const style = TextStyle(fontSize: 18, fontWeight: FontWeight.w600);
    const ink = Color(0xff104765);
    final held = heldMark(style, ink) as TextSpan;
    final edited = editedMark(style, ink) as TextSpan;
    expect(held.text, '  (held for review)');
    expect(held.style, edited.style);
    expect(held.style!.color, ink.withValues(alpha: 0.55));
    expect(held.style!.fontSize, lessThan(style.fontSize!));
    expect(held.recognizer, isNull);
  });

  testWidgets('Menu shortcuts remain opposite the label and hint in both reading directions', (t) async {
    ListPhone(const []).install();
    final sheet = await loadSheet(t);
    for (final direction in TextDirection.values) {
      await pumpScreen(
        t,
        sheet,
        Center(
          child: Builder(
            builder: (context) => menuRow(
              context.tokens,
              const PressState(focused: true),
              'Mute',
              leading: const Text('•'),
              hint: 'Silence this chat',
              trailing: const Text('⌘M'),
            ),
          ),
        ),
        AppState(),
        direction: direction,
      );
      final label = t.getCenter(find.text('Mute')), hint = t.getCenter(find.text('Silence this chat'));
      final key = t.getCenter(find.text('⌘M')), dot = t.getCenter(find.text('•'));
      expect(label.dy, lessThan(hint.dy));
      expect(label.dx, direction == TextDirection.ltr ? lessThan(key.dx) : greaterThan(key.dx));
      expect(label.dx, direction == TextDirection.ltr ? greaterThan(dot.dx) : lessThan(dot.dx));
    }
  });

  testWidgets('Physical surfaces and custom thumbnail shapes stay masked and outside the hit area during loading', (
    t,
  ) async {
    ListPhone(const []).install();
    const missing = DecorationImage(image: AssetImage('never-request.png'));
    await pumpScreen(
      t,
      await loadSheet(t),
      const Center(
        child: Boned(
          child: PhysicalModel(
            color: Color(0xffcdcdcd),
            borderRadius: BorderRadius.all(Radius.circular(12)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 36,
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadiusDirectional.only(topStart: Radius.circular(14)),
                      ),
                      image: missing,
                    ),
                  ),
                ),
                SizedBox.square(
                  dimension: 36,
                  child: DecoratedBox(
                    decoration: ShapeDecoration(shape: BeveledRectangleBorder(), image: missing),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      AppState(),
      direction: TextDirection.rtl,
    );
    final box = t.allRenderObjects.whereType<RenderBoned>().toSet().single;
    expect(box.size, const Size(72, 36));
    expect(box.hitTest(BoxHitTestResult(), position: const Offset(16, 12)), isFalse);
    expect(
      box,
      paints
        ..rrect()
        ..rrect()
        ..rrect(),
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('Pixel emoji eviction leaves visible older glyphs drawable and bounds the cache', (t) async {
    PixelEmoji.forget();
    addTearDown(PixelEmoji.forget);
    const style = TextStyle(fontSize: 16);
    final words = List.generate(404, (i) => String.fromCharCode(0x1f300 + i));
    Future<void> draw(int n) => t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(),
          child: Wrap(
            children: [for (final word in words.take(n)) PixelEmoji(word, key: ValueKey(word), style: style)],
          ),
        ),
      ),
    );
    await draw(399);
    expect(PixelEmoji.made, 399);
    await draw(404);
    expect(PixelEmoji.made, 400);
    final oldest = find.byKey(ValueKey(words.first));
    t.renderObject<RenderBox>(oldest).markNeedsPaint();
    await t.pump();
    expect(oldest, findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('An empty developer status pane labels each missing run without inventing a score', (t) async {
    final fetch = TestStatusStore.fetch;
    TestStatusStore.instance.seed(TestStatus.none);
    TestStatusStore.fetch = (_, _) async => null;
    addTearDown(() {
      TestStatusStore.instance.seed(null);
      TestStatusStore.fetch = fetch;
    });
    final h = await SpaceHarness.load(t);
    addTearDown(t.view.reset);
    await h.shoot(
      t,
      const SettingsSectionScreen('tests'),
      'tests-none',
      size: const Size(412, 960),
      choices: const {'dev_mode': 'on'},
    );
    for (final id in ['unit', 'e2e']) {
      final row = find.byKey(ValueKey('test-suite-$id'));
      expect(find.descendant(of: row, matching: find.text('Not run yet')), findsOneWidget);
    }
    expect(find.byType(TestBar), findsNothing);
  });
}
