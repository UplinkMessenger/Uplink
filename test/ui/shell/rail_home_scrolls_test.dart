import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart' show GlacierContext;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/ui/shell/nav_bar.dart' show NavItem;
import 'package:ghost_messaging/ui/shell/nav_rail.dart';
import 'package:ghost_messaging/ui/people/special_badges.dart' show uplinkLogoIcon;
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind;

import '../../support/list_harness.dart';

/// Home, at the rail's head, scrolls with the circles under it, where it had stood still above them.
Circle _circle(int n) => Circle(
  seed: '$n'.padLeft(2, '0') * 32,
  owner: '',
  manifest: CircleManifest(
    owner: '',
    version: 1,
    name: 'Circle $n',
    hue: 'teal',
    icon: 'sparkles',
    spaces: [CircleSpace(seed: '${n}a'.padLeft(4, '0') * 16, name: 'General', kind: SpaceKind.text)],
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppState state;
  setUp(() {
    ListPhone([ListPhone.conversation(1, '+15551230001', 'See you at 7', name: 'Maya Chen')]).install();
    state = AppState();
  });
  tearDown(Circles.instance.clear);

  final circles = [for (var i = 1; i <= 14; i++) _circle(i)];
  final home = find.byKey(const ValueKey('rail-home'), skipOffstage: false);
  Finder face(Circle c) => find.byKey(ValueKey('rail-circle-${c.seed}'), skipOffstage: false);

  testWidgets('desktop scrollbars use rounded, inset thumbs in the current theme', (tester) async {
    final sheet = await loadSheet(tester);
    for (final theme in ['light', 'dark']) {
      await pumpScreen(tester, sheet, ListView(children: const [SizedBox(height: 2000)]), state,
          platform: 'desktop', theme: theme);
      final thumb = find.byType(RawScrollbar);
      final bar = tester.widget<RawScrollbar>(thumb);
      expect(bar.radius!.x, greaterThanOrEqualTo(bar.thickness! / 2));
      expect(bar.crossAxisMargin, greaterThan(0));
      expect(bar.thumbColor, tester.element(thumb).tokens.color('app-ink-3').withValues(alpha: 0.52));
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  for (final direction in TextDirection.values) {
    for (final tools in [false, true]) {
      testWidgets('Home scrolls away with the circles (${direction.name}, pinned tools: $tools)', (tester) async {
        final sheet = await loadSheet(tester);
        await pumpScreen(
          tester,
          sheet,
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Builder(
                builder: (context) => SizedBox(
                  width: NavRail.width(context.tokens),
                  child: NavRail(
                    circles: circles,
                    openCircle: null,
                    home: const NavItem(id: 'messages', icon: uplinkLogoIcon, logo: true, label: 'Home', count: 1),
                    items: [
                      if (tools) const NavItem(id: 'files', icon: uplinkLogoIcon, label: 'Files'),
                    ],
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
          size: const Size(1000, 420),
          platform: 'desktop',
          direction: direction,
        );
        expect(home, findsOneWidget);
        final rail = find.byType(NavRail);
        expect(find.descendant(of: rail, matching: find.byType(RawScrollbar)), findsNothing);
        // Check the whole badge, including its border, against the scrolling clip.
        final count = find.descendant(of: home, matching: find.text('1'));
        final badge = find.ancestor(of: count, matching: find.byType(Container)).first;
        final viewport = find.byKey(const PageStorageKey('rail-circles'));
        expect(tester.getRect(badge).top, greaterThanOrEqualTo(tester.getRect(viewport).top));
        // Home at the rail's head and in its middle, the first circle under it.
        expect(tester.getCenter(home).dx, moreOrLessEquals(tester.getCenter(rail).dx, epsilon: 0.5));
        expect(tester.getCenter(home).dy, lessThan(tester.getCenter(face(circles.first)).dy));
        final homeAt = tester.getCenter(home).dy, firstAt = tester.getCenter(face(circles.first)).dy;
        final list = tester.state<ScrollableState>(find.descendant(of: viewport, matching: find.byType(Scrollable)).first);
        list.position.jumpTo(16);
        await tester.pump();
        // Both up by the same: Home is in the list, not over it.
        expect(tester.getCenter(home).dy, moreOrLessEquals(homeAt - 16, epsilon: 0.01));
        expect(tester.getCenter(face(circles.first)).dy, moreOrLessEquals(firstAt - 16, epsilon: 0.01));
        // Scrolled far enough, it is gone off the top, as the circles are.
        list.position.jumpTo(list.position.maxScrollExtent);
        await tester.pump();
        expect(list.position.maxScrollExtent, greaterThan(200));
        expect(home.hitTestable(), findsNothing);
        expect(find.byKey(const ValueKey('rail-files')).hitTestable(), tools ? findsOneWidget : findsNothing);
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }
  }
}
