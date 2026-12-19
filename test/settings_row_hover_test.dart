import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/art/lucide.g.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:glacier/glacier.dart';

import 'support/list_harness.dart';

void main() {
  for (final direction in TextDirection.values) {
    testWidgets('Account hover clears the leading icon and chevron without shifting the row ($direction)', (tester) async {
      ListPhone([]).install();
      var presses = 0;
      const key = ValueKey('change-password');
      final screen = SettingsPaneScope(
        finder: SettingsFinder(),
        child: Center(
          child: SizedBox(
            width: 512,
            child: PaneSection(title: 'Account', children: [
              const SettingRow(icon: AppIcon(Lucide.shieldCheck), label: 'Address'),
              SettingRow(key: key, icon: const AppIcon(Lucide.lock), label: 'Change password', onPress: () => presses++),
              const SettingRow(icon: AppIcon(Lucide.eye), label: 'Show recovery words'),
            ]),
          ),
        ),
      );
      await pumpScreen(tester, await loadSheet(tester), screen, AppState()..setTheme('dark'),
          platform: 'desktop', theme: 'dark', direction: direction, size: const Size(620, 300));
      final row = find.byKey(key);
      final icons = find.descendant(of: row, matching: find.byType(AppIcon));
      final label = find.text('Change password');
      final before = [icons.first, label, icons.last].map(tester.getRect).toList();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final fill = tester.element(row).tokens.color('app-paper-2');
      final surface = find.descendant(of: row, matching: find.byWidgetPredicate(
        (w) => w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == fill,
      ));
      expect(surface, findsNothing);
      await mouse.moveTo(tester.getCenter(label));
      await tester.pump();
      final rect = tester.getRect(surface);
      final target = tester.getRect(row);
      expect(rect, const EdgeInsets.symmetric(vertical: 2).deflateRect(target));
      expect([icons.first, label, icons.last].map(tester.getRect), before);
      for (final item in before) {
        expect(item.left - rect.left, greaterThanOrEqualTo(10));
        expect(rect.right - item.right, greaterThanOrEqualTo(10));
      }
      await tester.tap(icons.last);
      await tester.pump();
      expect(presses, 1);
      for (final edge in [rect.centerLeft + const Offset(1, 0), rect.centerRight - const Offset(1, 0)]) {
        await mouse.moveTo(edge);
        await tester.pump();
        expect(tester.getRect(surface), rect);
        await tester.tapAt(edge);
        await tester.pump();
      }
      expect(presses, 3);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(surface, findsNothing);
    });
  }
}
