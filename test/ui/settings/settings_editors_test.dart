// The one-field editors in Settings: keys and tokens, the LoRa board, a keyboard shortcut, a circle's welcome and the
// time picker. Nothing is kept until it is confirmed, and secrets stay hidden as they are typed.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/app/keys.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/ui/assistant/claude_settings.dart';
import 'package:ghost_messaging/ui/assistant/claude_ui.dart';
import 'package:ghost_messaging/ui/inbox/notion_settings.dart';
import 'package:ghost_messaging/ui/network/network.dart';
import 'package:ghost_messaging/ui/settings/settings_shortcuts.dart';
import 'package:ghost_messaging/ui/circles/circle_welcome.dart';
import 'package:ghost_messaging/ui/chat/schedule_ui.dart';
import '../../support/list_harness.dart';

Future<void> _show(WidgetTester tester, Widget child) async {
  ListPhone(const []).install();
  await pumpScreen(tester, await loadSheet(tester), child, AppState());
  await settle(tester);
}

Finder _key(String id) => find.byKey(ValueKey(id));

void main() {
  for (final (name, page, seed, secret) in <(String, Widget, String, bool)>[
    ('claude-desk-key', const ClaudeDeskKeyScreen(), '', true),
    ('claude-key', const ClaudeKeyScreen(seed: 'example-circle'), '', true),
    ('claude-board', const ClaudeBoardScreen(seed: 'example-circle'), '', false),
    ('notion-token', const NotionTokenScreen(seed: 'example-circle'), '', true),
    ('lora-board', LoraBoardBox(net: Net.instance), Net.instance.loraBoard, false),
  ]) {
    testWidgets('$name keeps the circle id out of the field and stages edits until confirmed', (tester) async {
      await _show(tester, page);
      final field = find.descendant(of: _key('$name-field'), matching: find.byType(EditableText));
      expect(tester.widget<EditableText>(field).obscureText, secret);
      expect(tester.widget<EditableText>(field).controller.text, seed);
      await tester.enterText(field, 'example-test-value');
      await tester.pump();
      expect(tester.widget<EditableText>(field).controller.text, 'example-test-value');
      expect(_key(name == 'lora-board' ? 'lora-board-use' : '$name-save'), findsOneWidget);
      if (name == 'lora-board') expect(Net.instance.loraBoard, seed);
    });
  }
  testWidgets('leaving a recording discards the chord and releases the global keyboard handler', (tester) async {
    final before = Keys.instance.of(KeyCommand.toggleMute);
    await _show(tester, const KeyRecorder(command: KeyCommand.toggleMute));
    expect(KeyRecorder.listening, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.f8);
    await tester.pump();
    expect(tester.widget<Text>(_key('recorded-keys')).data, 'F8');
    await tester.pumpWidget(const SizedBox());
    expect(KeyRecorder.listening, isFalse);
    expect(Keys.instance.of(KeyCommand.toggleMute), before);
  });
  testWidgets('the welcome editor trims whitespace without losing the member placeholder', (tester) async {
    String? saved;
    await _show(tester, CircleWelcomeWords(initial: 'Welcome', then: (s) => saved = s));
    await tester.enterText(_key('circle-welcome-field'), '   Hello, {name}!   ');
    expect(saved, isNull);
    await tester.tap(_key('circle-welcome-save'));
    await settle(tester);
    expect(saved, 'Hello, {name}!');
  });
  testWidgets('five minute scheduling steps cross midnight and return the selected instant', (tester) async {
    await _show(tester, const Text('Composer'));
    final day = DateTime.now();
    final start = DateTime(day.year, day.month, day.day + 1, 23, 55);
    final result = pickScheduleTime(tester.element(find.text('Composer')), from: start);
    await settle(tester);
    for (final step in ['more', 'less', 'more']) {
      await tester.tap(_key('schedule-minute-$step'));
      await settle(tester);
    }
    await tester.tap(_key('schedule-confirm'));
    await settle(tester);
    expect(await result, start.add(const Duration(minutes: 5)));
  });
}
