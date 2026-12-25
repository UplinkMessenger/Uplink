// The parts every Settings page is built from (lib/kit/settings_kit.dart): copy buttons, shortcut rows, status lights,
// empty pages, and search scrolling to the row it found.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';

import '../support/list_harness.dart';
import '../support/settings_actions.dart';

void main() {
  setUp(() => ListPhone([]).install());
  testWidgets('copy feedback restarts with the latest text and cancels its timer on disposal', (tester) async {
    final copied = Copied('one');
    final writes = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') writes.add((call.arguments as Map)['text'] as String);
      return null;
    });
    copied.copy();
    await tester.pump(const Duration(seconds: 1));
    expect(copied.value, isTrue);
    copied
      ..text = 'two'
      ..copy();
    await tester.pump(const Duration(seconds: 1));
    expect(copied.value, isTrue);
    await tester.pump(const Duration(milliseconds: 500));
    expect(copied.value, isFalse);
    expect(writes, ['one', 'two']);
    copied
      ..copy()
      ..dispose();
  });
  for (final wide in [true, false]) {
    testWidgets('settings shortcuts preserve custom icons, search text and actions (wide: $wide)', (tester) async {
      final calls = <String>[];
      const icon = Text('A');
      final actions = SettingsActions([
        SettingRow(icon: icon, label: 'Accounts', hint: const Text('Linked'), onPress: () => calls.add('Accounts')),
        SettingRow(label: 'Alerts', onPress: () => calls.add('Alerts')),
      ]);
      await drawSettings(tester, actions, size: Size(wide ? 640 : 305, 500), desktop: true);
      expect(actions.findable, [('Accounts', 'Linked'), ('Alerts', '')]);
      expect(find.byWidget(icon), findsOneWidget);
      final accounts = find.text('Accounts'), alerts = find.text('Alerts');
      expect(tester.getCenter(alerts).dy, wide ? tester.getCenter(accounts).dy : greaterThan(tester.getCenter(accounts).dy));
      await press(tester, accounts);
      await press(tester, alerts);
      expect(calls, ['Accounts', 'Alerts']);
    });
  }
  testWidgets('a status stops pulsing when the operation ends and the hero opens once', (tester) async {
    final pulse = ValueNotifier(true);
    addTearDown(pulse.dispose);
    var presses = 0;
    await drawSettings(
      tester,
      ValueListenableBuilder<bool>(
        valueListenable: pulse,
        builder: (_, active, child) => PaneHero(
          title: 'Sync',
          status: PaneHeroStatus(active ? 'Working' : 'Done', pulse: active),
          onPress: () => presses++,
        ),
      ),
      app: AppState()..set('theme', 'light'),
    );
    final hero = find.text('Sync');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(hero));
    await tester.pump();
    await mouse.down(tester.getCenter(hero));
    await tester.pump(const Duration(milliseconds: 150));
    await mouse.up();
    await mouse.removePointer();
    pulse.value = false;
    await settle(tester);
    expect(find.text('Done'), findsOneWidget);
    expect(presses, 1);
    expect(tester.binding.transientCallbackCount, 0);
  });
  testWidgets('a disabled word ignores presses and empty panes offer their action', (tester) async {
    var created = false;
    final pick = Pick(label: 'Use blue', checked: true, onPress: () {});
    const row = SettingRow(label: 'Folder');
    const go = GoWord('Connections');
    expect((pick.usageLabel, row.usageLabel, go.usageLabel), ('Use blue', 'Folder', 'Connections'));
    await drawSettings(
      tester,
      SettingsPaneScope(
        finder: SettingsFinder(),
        child: Column(
          children: [
            const SettingsWord(onPressed: null, child: Text('Waiting')),
            SettingsEmpty(title: 'No folders', action: SettingsEmptyAction('Add folder', () => created = true)),
          ],
        ),
      ),
    );
    await press(tester, find.text('Waiting'));
    expect(created, isFalse);
    await press(tester, find.text('Add folder'));
    expect(created, isTrue);
    await drawSettings(tester, const SettingsEmpty(title: 'Nothing selected'));
    expect(find.byType(SettingsRise), findsNothing);
  });
  for (final tall in [true, false]) {
    testWidgets('search reveals a ${tall ? "tall section at its top" : "small row at its center"}', (tester) async {
      final finder = SettingsFinder();
      final state = AppState()..set('theme', tall ? 'dark' : 'light');
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await drawSettings(
        tester,
        SettingsPaneScope(
          finder: finder,
          child: SingleChildScrollView(
            controller: controller,
            child: Column(
              children: [
                const SizedBox(height: 850),
                SettingsFindableMark(
                  name: 'Updates',
                  child: SizedBox(key: const ValueKey('section'), height: tall ? 640 : 40, width: 260),
                ),
                const SizedBox(height: 900),
              ],
            ),
          ),
        ),
        app: state,
        size: const Size(400, 600),
      );
      expect(controller.offset, 0);
      revealSetting(finder.find('updates')!);
      if (tall) expect(controller.offset, greaterThan(0));
      await settle(tester);
      final target = keyed('section');
      if (tall) {
        expect(tester.getTopLeft(target).dy, inInclusiveRange(4, 64));
      } else {
        expect(tester.getCenter(target).dy, closeTo(300, 1));
      }
    });
  }
}
