// Hovering never moves or resizes anything: icon buttons in every built-in palette, and people, settings rows and
// switches in both reading directions. test/ui/common/hover_ground_test.dart has the shared hover itself.

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/ui/circles/members_drawer.dart';
import 'package:ghost_messaging/ui/circles/new_circle.dart';
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/dialup/bevel.dart' show isBevelChrome;
import 'package:ghost_messaging/ui/look/ripple_avatar.dart';
import 'package:glacier/glacier.dart';

import '../../support/hover.dart';
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

Finder _inside(Finder parent, Type type) => find.descendant(of: parent, matching: find.byType(type));

BoxDecoration _decoration(WidgetTester tester, Finder finder) => tester.widget<DecoratedBox>(finder).decoration as BoxDecoration;

Future<TestGesture> _mouse(WidgetTester tester) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: Offset.zero);
  addTearDown(mouse.removePointer);
  return mouse;
}

void main() {
  testWidgets('every built-in palette gives icon actions a visible, centered hover', (tester) async {
    final sheet = await loadSheet(tester);
    final mouse = await _mouse(tester);
    for (final look in Look.values) {
      for (final theme in [if (look.light) 'light', if (look.dark) 'dark']) {
        final app = AppState()
          ..setLook(look)
          ..setTheme(theme);
        await pumpScreen(
          tester,
          sheet,
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconTap(icon: Lucide.plus, label: 'Add', onPressed: () {}),
                IconTap(icon: Lucide.send, label: 'Send', filled: true, onPressed: () {}),
              ],
            ),
          ),
          app,
          theme: theme,
          platform: 'desktop',
        );
        for (final i in [0, 1]) {
          final tool = find.byType(IconTap).at(i);
          final ground = _inside(tool, DecoratedBox).first;
          final target = tester.getRect(tool);
          final spot = tester.getRect(ground).topCenter + const Offset(0, 4), before = await drawnAt(tester, spot);
          await mouse.moveTo(target.center);
          await settle(tester);
          final bevel = isBevelChrome(tester.element(tool).tokens);
          if (!bevel) expect(await drawnAt(tester, spot), isNot(before), reason: '${look.name} $theme');
          expect(hoverGrounds(), bevel ? isEmpty : [tester.getRect(ground)], reason: '${look.name} $theme');
          expect(tester.getCenter(ground), target.center);
          expect(tester.getRect(ground).intersect(target), tester.getRect(ground));
          await mouse.moveTo(Offset.zero);
          await settle(tester);
          expect(await drawnAt(tester, spot), before);
          expect(hoverGrounds(), isEmpty);
        }
      }
    }
  });

  for (final direction in TextDirection.values) {
    testWidgets('moving across tools and people keeps targets and text still ($direction)', (tester) async {
      final harness = await SpaceHarness.load(tester);
      final dark = direction == TextDirection.ltr;
      final app = AppState()
        ..setLook(dark ? Look.orbit : Look.porcelain)
        ..setMotion(dark ? 'playful' : 'off');
      var taps = 0;
      const name = 'Taylor with a very long display name';
      const status = 'Working on a release with the team';
      final screen = Builder(
        builder: (context) {
          final t = context.tokens;
          return ColoredBox(
            color: t.color('app-paper'),
            child: Center(
              child: SizedBox(
                width: 265,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        IconTap(icon: Lucide.plus, label: 'Add', onPressed: () => taps++),
                        IconTap(icon: Lucide.settings, label: 'Settings', size: 16, box: 28, onPressed: () {}),
                        const IconTap(icon: Lucide.x, label: 'Disabled', onPressed: null),
                      ],
                    ),
                    CircleMemberRow(
                      person: const CirclePerson(id: 'a', name: name, here: true, status: status),
                      background: t.color('app-paper'),
                      onPress: () {},
                    ),
                    ColoredBox(
                      color: t.color('app-paper-2'),
                      child: GlacierPressable(
                        key: const ValueKey('friend'),
                        onPressed: () => taps++,
                        builder: (context, state) => insetRow(
                          t,
                          state,
                          vertical: t.space(2),
                          child: Row(
                            children: [
                              const RippleAvatar(name: 'Sam Lee', level: 0, size: 40),
                              SizedBox(width: t.space(3)),
                              const Expanded(child: Text('Sam Lee')),
                            ],
                          ),
                        ),
                      ),
                    ),
                    SettingsPaneScope(
                      finder: SettingsFinder(),
                      child: PaneSection(
                        title: 'Account',
                        children: [
                          SettingRow(icon: const AppIcon(Lucide.lock), label: 'Change password', onPress: () {}),
                          const SettingRow(icon: AppIcon(Lucide.eye), label: 'Visibility', control: GlacierSwitch(checked: true)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
      await pumpScreen(
        tester,
        harness.sheet,
        screen,
        app,
        platform: dark ? 'desktop' : 'mobile',
        theme: dark ? 'dark' : 'light',
        direction: direction,
        size: const Size(320, 380),
      );
      final mouse = await _mouse(tester);
      Future<void> point(Offset point, String shot) async {
        await mouse.moveTo(point);
        await settle(tester);
        if (autoUpdateGoldenFiles) {
          await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/hover-$shot-${direction.name}.png'));
        }
      }

      final tools = find.byType(IconTap);
      for (final (index, targetSize, surfaceSize) in [(0, 44.0, 32.0), (1, 28.0, 28.0), (2, 44.0, 32.0)]) {
        final tool = tools.at(index);
        final surface = _inside(tool, DecoratedBox).first;
        final glyph = _inside(tool, AppIcon);
        final target = tester.getRect(tool);
        final before = tester.getRect(glyph);
        expect(target.size, Size.square(targetSize));
        expect(_decoration(tester, surface).color, isNull);
        final edge = target.centerLeft + const Offset(1, 0);
        await point(edge, 'tool-$index');
        expect(tester.getRect(tool), target);
        expect(tester.getRect(glyph), before);
        expect(tester.getRect(surface), Rect.fromCenter(center: target.center, width: surfaceSize, height: surfaceSize));
        expect(before.center, target.center);
        expect(hoverGrounds(), index == 2 ? isEmpty : [tester.getRect(surface)]);
        if (index != 1) await tester.tapAt(edge);
        await point(Offset.zero, 'rest');
        expect(hoverGrounds(), isEmpty);
      }
      expect(taps, 1);

      final member = find.byType(CircleMemberRow);
      final friend = find.byKey(const ValueKey('friend'));
      final items = [member, find.text(name), find.text(status), friend, find.text('Sam Lee')];
      final before = items.map(tester.getRect).toList();
      final dot = find.byKey(const ValueKey('circle-member-dot-a'));
      Color rim() => ((_decoration(tester, _inside(dot, DecoratedBox)).border!) as Border).top.color;
      final ground = tester.element(member).tokens.color('app-paper');
      expect(rim(), ground);
      await point(tester.getCenter(find.text(name)), 'member');
      expect(items.map(tester.getRect), before);
      final memberFill = _inside(member, DecoratedBox).first;
      expect(rim(), ground, reason: 'the wash is over the dot as well');
      expect(hoverGrounds(), [tester.getRect(memberFill)]);
      expect(tester.getRect(memberFill), const EdgeInsets.symmetric(vertical: 1).deflateRect(tester.getRect(member)));
      final arrow = find.descendant(
        of: member,
        matching: find.byWidgetPredicate(
          (w) => w is AppIcon && w.icon == (direction == TextDirection.ltr ? Lucide.chevronRight : Lucide.chevronLeft),
        ),
      );
      expect(arrow, findsOneWidget);
      expect(tester.getRect(arrow).overlaps(tester.getRect(find.text(name))), isFalse);

      final target = tester.getRect(friend);
      final background = _inside(friend, DecoratedBox).first;
      final surface = tester.getRect(background);
      expect(surface, const EdgeInsets.symmetric(horizontal: 6, vertical: 2).deflateRect(target));
      expect(_decoration(tester, background).color, isNull);
      final avatar = tester.getRect(_inside(friend, RippleAvatar));
      final gutter = tester.element(friend).tokens.space(4);
      expect(direction == TextDirection.ltr ? avatar.left - surface.left : surface.right - avatar.right, closeTo(gutter - 6, .01));
      for (final at in [avatar.center, tester.getCenter(find.text('Sam Lee')), surface.centerRight - const Offset(1, 0)]) {
        await point(at, 'friend');
        expect(arrow, findsNothing);
        expect(rim(), ground);
        expect(hoverGrounds(), [surface]);
        expect(items.map(tester.getRect), before);
      }
      await tester.tapAt(surface.centerRight - const Offset(1, 0));
      expect(taps, 2);
      await point(tester.getCenter(find.text('Change password')), 'settings');
      expect(hoverGround(friend), isNull);
      expect(hoverGrounds(), hasLength(1));
    });
  }

  testWidgets('only the innermost action lights up and adjacent rows keep a gap', (tester) async {
    final sheet = await loadSheet(tester);
    final taps = <String>[];
    Widget row(String name) => GlacierPressable(
      key: ValueKey(name),
      onPressed: () => taps.add(name),
      builder: (context, state) => insetRow(
        context.tokens,
        state,
        vertical: 8,
        child: Row(
          children: [
            Expanded(child: Text(name)),
            IconTap(icon: Lucide.plus, label: 'Add', onPressed: () => taps.add('Add')),
          ],
        ),
      ),
    );
    await pumpScreen(
      tester,
      sheet,
      Center(
        child: SizedBox(
          width: 240,
          child: Column(mainAxisSize: MainAxisSize.min, children: [row('One'), row('Two')]),
        ),
      ),
      AppState(),
      platform: 'desktop',
    );
    final mouse = await _mouse(tester);
    final first = find.byKey(const ValueKey('One'));
    final second = find.byKey(const ValueKey('Two'));
    final a = _inside(first, DecoratedBox).first;
    final b = _inside(second, DecoratedBox).first;
    final add = _inside(_inside(first, IconTap), DecoratedBox).first;
    expect(tester.getRect(b).top - tester.getRect(a).bottom, 4);
    expect(tester.getRect(first).bottom, tester.getRect(second).top);
    final before = [a, add, b].map(tester.getRect).toList();
    Future<void> check(Finder over, Finder active) async {
      await mouse.moveTo(tester.getCenter(over));
      await settle(tester);
      expect([a, add, b].map(tester.getRect), before);
      expect(hoverGrounds(), [tester.getRect(active)]);
    }

    await check(first, a);
    await check(add, add);
    await tester.tap(add, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await check(first, a);
    await tester.tap(first, kind: PointerDeviceKind.mouse);
    await check(second, b);
    expect(taps, ['Add', 'One']);
  });

  testWidgets('switches and segments keep their bounds and selection under the mouse', (tester) async {
    final sheet = await loadSheet(tester);
    await pumpScreen(
      tester,
      sheet,
      const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlacierSwitch(checked: false, label: Text('Visible')),
            GlacierSegmentedControl(
              options: [
                GlacierSegmentedOption(value: 'a', label: Text('First')),
                GlacierSegmentedOption(value: 'b', label: Text('Second')),
                GlacierSegmentedOption(value: 'c', label: Text('Third'), disabled: true),
              ],
            ),
          ],
        ),
      ),
      AppState(),
      platform: 'desktop',
    );
    final mouse = await _mouse(tester);
    final toggle = find.byType(GlacierSwitch);
    final track = _inside(toggle, DecoratedBox).first;
    final bounds = tester.getRect(track);
    await mouse.moveTo(tester.getCenter(find.text('Visible')));
    await settle(tester);
    expect(hoverGrounds(), [bounds], reason: 'pointed at by its words, it shows on the switch');
    expect(tester.getRect(track), bounds);
    final segments = _inside(find.byType(GlacierSegmentedControl), GlacierPressable);
    for (final i in [1, 2, 0]) {
      final segment = segments.at(i);
      final box = _inside(segment, DecoratedBox).first;
      final rect = tester.getRect(segment);
      await mouse.moveTo(rect.center);
      await settle(tester);
      expect(tester.getRect(box), rect);
      expect(hoverGrounds(), i == 2 ? isEmpty : [rect]);
    }
  });
}
