// Exercises both the desktop VM and the browser renderer. In Chrome the
// renderer itself selects the browser client, with no host override.
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/chat/notes_to_self.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/chat/composer_box.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';

void main() {
  // Browser tests have no file-backed asset bundle.
  final sheet = TokenSheet.parse('''
    :root {
      --glacier-space-1: 4px; --glacier-space-2: 8px; --glacier-space-3: 12px;
      --glacier-radius-md: 8px; --glacier-radius-lg: 12px; --glacier-hairline: 1px;
      --glacier-font-size-xs: 12px; --glacier-font-size-sm: 14px; --glacier-font-size-md: 16px;
      --glacier-font-weight-regular: 400; --glacier-font-weight-medium: 500;
      --glacier-font-sans: Ahem; --glacier-focus-ring: #666;
      --app-ink: #111; --app-ink-2: #333; --app-ink-3: #555;
      --app-rule: #aaa; --app-paper: #fff; --app-paper-2: #fff; --app-paper-3: #ddd;
      --glacier-radius-scale: 1; --glacier-density-scale: 1; --app-graphite-edge: #999;
      --app-control-rule: #aaa; --app-graphite-compose: #eee; --app-graphite-selection: #def;
      --app-control-bg: #fff; --app-bubble-mine: #46f; --app-on-bubble-mine: #fff;
      --app-bubble-theirs: #ddd; --app-on-bubble-theirs: #111; --app-accent: #4466ff; --app-on-accent: #fff; --app-ink-4: #606060;
      --app-gutter: 12px; --app-gutter-start: 12px; --app-gutter-end: 12px;
      --app-safe-top: 0px; --app-safe-bottom: 0px; --app-safe-left: 0px; --app-safe-right: 0px;
      --glacier-font-weight-semibold: 600; --glacier-font-weight-bold: 700;
      --glacier-font-size-lg: 18px; --glacier-font-size-xl: 22px; --glacier-font-size-2xl: 24px;
      --glacier-font-size-2xs: 10px; --glacier-font-mono: Ahem;
      --glacier-radius-sm: 4px; --glacier-radius-xl: 16px; --glacier-radius-2xl: 22px;
      --glacier-radius-full: 999px; --glacier-radius-xs: 2px;
      --glacier-space-0: 0px; --glacier-space-4: 16px; --glacier-space-5: 20px; --glacier-space-6: 24px;
      --glacier-space-7: 28px; --glacier-space-8: 32px; --glacier-space-10: 40px;
      --glacier-border: #bbb; --glacier-border-strong: #999; --glacier-border-subtle: #ddd;
      --glacier-bg: #fff; --glacier-surface: #fff; --glacier-text: #111;
      --glacier-text-muted: #666; --glacier-text-subtle: #888; --glacier-text-disabled: #aaa;
      --glacier-surface-raised: #fff; --glacier-surface-sunken: #eee;
      --glacier-shadow-1: none; --glacier-shadow-2: none; --glacier-shadow-3: none;
      --glacier-duration-fast: 100ms; --glacier-duration-normal: 150ms;
      --glacier-hover: #eee; --glacier-active: #ddd; --glacier-control-radius: 8px;
      --glacier-accent-solid: #46f; --glacier-accent-soft: #def; --glacier-accent-contrast: #fff;
      --glacier-danger-solid: #b22; --glacier-success-solid: #282; --glacier-focus-ring-width: 2px;
    }
  ''');

  setUp(() {
    final old = NativeClient.overrideForTest;
    final browser = Sms.browser, standalone = Sms.standalone;
    addTearDown(() {
      NativeClient.overrideForTest = old;
      Sms.browser = browser;
      Sms.standalone = standalone;
    });
    if (!kIsWeb) NativeClient.overrideForTest = NativeClient.browser;
    expect(NativeClient.current, NativeClient.browser);
    Sms.browser = true;
    Sms.standalone = true;
    ListPhone([]).install();
  });

  for (final thread in [false, true]) {
    final name = thread ? 'Notes' : 'the shared composer';
    testWidgets('Browser screen readers can focus, activate and type in $name with one field label', (tester) async {
      final controller = TextEditingController();
      final focus = FocusNode();
      addTearDown(focus.dispose);
      addTearDown(controller.dispose);
      final screen = thread
          ? const ThreadScreen(
              thread: 7,
              people: [Person(address: notesAddress, name: 'Notes')],
            )
          : Center(
              child: ComposerField(controller: controller, focusNode: focus, hint: 'Message', onSubmitted: () {}),
            );
      await pumpScreen(
        tester,
        kIsWeb ? sheet : await loadSheet(tester),
        screen,
        classicListState(),
        platform: 'desktop',
        size: const Size(920, 800),
      );
      final editable = find.byType(EditableText);
      final input = tester.widget<EditableText>(editable);
      final label = find.bySemanticsLabel('Message');
      for (final action in [SemanticsAction.focus, SemanticsAction.tap]) {
        input.focusNode.unfocus();
        await tester.pump();
        expect(input.focusNode.hasFocus, isFalse);
        expect(label, findsOneWidget);
        final node = tester.getSemantics(label);
        final data = node.getSemanticsData();
        expect(data.flagsCollection.isEnabled.toBoolOrNull(), isTrue);
        expect(data.flagsCollection.isTextField, isTrue);
        expect(data.hasAction(action), isTrue);
        node.owner!.performAction(node.id, action);
        await tester.pump();
        expect(input.focusNode.hasFocus, isTrue);
        expect(tester.testTextInput.hasAnyClients, isTrue);
      }
      tester.testTextInput.enterText('Review the agenda');
      await tester.pump();
      expect(input.controller.text, 'Review the agenda');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
    });
  }
}
