// Shared sidebar primitives (lib/ui/common/sidebar.dart) and settings pane rows
// isolate each row's hover layer from sibling rows and section headings.
import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/motion/motion.dart';
import 'package:glacier/glacier.dart';

import '../../support/hover.dart';
import '../../support/list_harness.dart';

class _PaintCounter extends SingleChildRenderObjectWidget {
  const _PaintCounter({required this.onPaint, required super.child});
  final VoidCallback onPaint;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPaintCounter(onPaint);

  @override
  void updateRenderObject(BuildContext context, _RenderPaintCounter renderObject) => renderObject.onPaint = onPaint;
}

class _RenderPaintCounter extends RenderProxyBox {
  _RenderPaintCounter(this.onPaint);
  VoidCallback onPaint;

  @override
  void paint(PaintingContext context, Offset offset) {
    onPaint();
    super.paint(context, offset);
  }
}

void main() {
  testWidgets('SidebarList isolates row hover from SidebarSectionHeading', (tester) async {
    ListPhone(const []).install();
    var headingPaints = 0;
    Widget row(String id, String label, {bool selected = false}) => GlacierPressable(
      key: ValueKey('row-$id'),
      onPressed: () {},
      builder: (_, _) => TravelMark(
        on: selected,
        color: const Color(0xFF2A2B30),
        radius: 7,
        child: SizedBox(height: 40, child: Align(alignment: Alignment.centerLeft, child: Text(label))),
      ),
    );

    await pumpScreen(
      tester,
      await loadSheet(tester),
      SidebarList(
        padding: const EdgeInsets.all(9),
        children: [
          row('a', 'Alpha'),
          _PaintCounter(onPaint: () => headingPaints++, child: const SidebarSectionHeading('Section', caps: true)),
          row('b', 'Beta', selected: true),
          row('c', 'Gamma'),
        ],
      ),
      AppState()..setTheme('dark'),
      platform: 'desktop',
      theme: 'dark',
      size: const Size(320, 500),
    );
    await settle(tester);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(10, 480));
    addTearDown(mouse.removePointer);
    await tester.pump();

    headingPaints = 0;
    for (final id in ['a', 'b', 'c', 'a']) {
      final target = find.byKey(ValueKey('row-$id'));
      await mouse.moveTo(tester.getCenter(target));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(hoverGround(target), isNotNull);
    }
    await mouse.moveTo(const Offset(10, 480));
    await settle(tester);
    expect(headingPaints, 0, reason: 'hovering rows in SidebarList must not repaint headings');
  });

  testWidgets('SidebarSectionHeading handles fold, trailing action and context menu', (tester) async {
    ListPhone(const []).install();
    var folded = false, added = 0, menus = 0;
    late StateSetter rebuild;
    await pumpScreen(
      tester,
      await loadSheet(tester),
      StatefulBuilder(
        builder: (_, setState) {
          rebuild = setState;
          return SidebarList(
            children: [
              SidebarSectionHeading(
                'Channels',
                key: const ValueKey('heading-channels'),
                folded: folded,
                onFold: () => rebuild(() => folded = !folded),
                hideFoldAtRest: true,
                trailing: IconTap(key: const ValueKey('heading-add'), icon: Lucide.plus, label: 'Add', size: 16, onPressed: () => added++),
                onMenu: () => menus++,
              ),
            ],
          );
        },
      ),
      AppState()..setTheme('dark'),
      platform: 'desktop',
      theme: 'dark',
      size: const Size(320, 200),
    );
    await settle(tester);

    expect(find.text('CHANNELS'), findsOneWidget);
    await tester.tap(find.text('CHANNELS'));
    await settle(tester);
    expect(folded, isTrue);

    await tester.tap(find.byKey(const ValueKey('heading-add')));
    await settle(tester);
    expect(added, 1);

    await tester.tap(find.text('CHANNELS'), buttons: kSecondaryMouseButton);
    await settle(tester);
    expect(menus, 1);
  });

  testWidgets('hovering SettingRow inside PaneSection does not repaint its heading', (tester) async {
    ListPhone(const []).install();
    var sectionPaints = 0;
    await pumpScreen(
      tester,
      await loadSheet(tester),
      SettingsPaneScope(
        finder: SettingsFinder(),
        child: ListView(
          children: [
            _PaintCounter(
              onPaint: () => sectionPaints++,
              child: PaneBody(
                children: [
                  PaneSection(
                    title: 'Account',
                    children: [
                      SettingRow(key: const ValueKey('row-1'), icon: const AppIcon(Lucide.lock), label: 'Password', onPress: () {}),
                      SettingRow(key: const ValueKey('row-2'), icon: const AppIcon(Lucide.eye), label: 'Recovery', onPress: () {}),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      AppState()..setTheme('dark'),
      platform: 'desktop',
      theme: 'dark',
      size: const Size(620, 400),
    );
    await settle(tester);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(10, 380));
    addTearDown(mouse.removePointer);
    await tester.pump();

    sectionPaints = 0;
    for (final key in ['row-1', 'row-2', 'row-1']) {
      final row = find.byKey(ValueKey(key));
      await mouse.moveTo(tester.getCenter(row));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(hoverGround(row), isNotNull);
    }
    await mouse.moveTo(const Offset(10, 380));
    await settle(tester);
    expect(sectionPaints, 0, reason: 'hovering a SettingRow must not repaint PaneSection or its PaneCaps heading');
  });
}
