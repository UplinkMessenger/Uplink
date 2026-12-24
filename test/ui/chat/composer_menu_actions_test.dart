// The right-click and formatting menus round the message box (lib/ui/chat/composer_box.dart), worked by keyboard: the
// arrows, Enter, closing without a choice, and the way back from a link's menu to its message's.
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/analytics/analytics.dart' show UsagePage;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/chat/composer_box.dart';

import '../../support/list_harness.dart';

void main() {
  Future<void> show(WidgetTester t, Widget page, {bool desktop = false}) async {
    ListPhone(const []).install();
    await pumpScreen(
      t,
      await loadSheet(t),
      page,
      AppState(),
      platform: desktop ? 'desktop' : 'mobile',
      size: const Size(850, 750),
    );
  }

  Future<void> showEditor(WidgetTester t, Widget menu) async {
    await show(t, const Text('Message'));
    final entry = OverlayEntry(builder: (_) => menu);
    Overlay.of(t.element(find.text('Message'))).insert(entry);
    await settle(t);
  }

  Future<void> key(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyEvent(key);
    await settle(t);
  }

  testWidgets('The formatting submenu supports both arrows, Enter and closing without a selection', (t) async {
    var command = '';
    var closed = 0;
    await showEditor(
      t,
      StatefulBuilder(
        builder: (context, rebuild) {
          if (closed > 0) return const Text('Closed');
          return editingMenu(
            const Offset(60, 120),
            [Choice('Cut', Lucide.scissors, () => command = 'cut')],
            () => rebuild(() => closed++),
            [Choice('Bold', Lucide.type, () => command = 'bold')],
          );
        },
      ),
    );
    await key(t, LogicalKeyboardKey.arrowUp);
    await key(t, LogicalKeyboardKey.arrowRight);
    expect(find.text('Bold'), findsOneWidget);
    await key(t, LogicalKeyboardKey.arrowLeft);
    expect(find.text('Cut'), findsOneWidget);
    await key(t, LogicalKeyboardKey.arrowUp);
    await key(t, LogicalKeyboardKey.enter);
    expect(find.text('Bold'), findsOneWidget);
    expect(closed, 0);
    await key(t, LogicalKeyboardKey.arrowDown);
    await key(t, LogicalKeyboardKey.numpadEnter);
    expect(command, 'bold');
    expect(closed, 1);
    expect(find.text('Closed'), findsOneWidget);
  });
  testWidgets('Enter without an editor menu selection closes without executing the first command', (t) async {
    var closed = false;
    await showEditor(
      t,
      StatefulBuilder(
        builder: (context, rebuild) => closed
            ? const Text('Closed')
            : editingMenu(
                const Offset(80, 100),
                [Choice('Paste', Lucide.file, () => fail('unexpected paste'))],
                () => rebuild(() => closed = true),
                const [],
              ),
      ),
    );
    await key(t, LogicalKeyboardKey.enter);
    expect(find.text('Closed'), findsOneWidget);
  });

  testWidgets('An embedded link can return to the enclosing message menu without a pointer anchor', (t) async {
    var parentMenus = 0;
    await show(
      t,
      MessageMenuScope(
        open: () => parentMenus++,
        child: Builder(
          builder: (context) => GestureDetector(
            onTap: () => linkMenu(context, 'https://example.invalid', open: () => fail('unexpected external link')),
            child: const Center(child: Text('Website')),
          ),
        ),
      ),
    );
    await t.tap(find.text('Website'));
    await settle(t);
    final sheet = find.byWidgetPredicate((w) => w is UsagePage && (w as UsagePage).usagePage == 'menu');
    expect(sheet, findsOneWidget);
    await t.tap(find.text('Message actions'));
    await settle(t);
    expect(parentMenus, 1);
    expect(find.text('Copy link address'), findsNothing);
  });

  testWidgets('A draft context menu returns to the original message using keyboard focus', (t) async {
    var jumps = 0;
    await show(
      t,
      Center(
        child: Builder(
          builder: (context) => draftBar(
            context,
            jump: () => jumps++,
            cancel: () => fail('unexpected draft cancellation'),
            child: const Text('Draft'),
          ),
        ),
      ),
      desktop: true,
    );
    await t.tap(find.text('Draft'), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await settle(t);
    expect(find.text('Jump to original'), findsOneWidget);
    await key(t, LogicalKeyboardKey.arrowDown);
    await key(t, LogicalKeyboardKey.arrowUp);
    await key(t, LogicalKeyboardKey.enter);
    expect(jumps, 1);
    expect(find.text('Cancel reply'), findsNothing);
  });

  testWidgets('Jump to latest is only offered away from the bottom of a reversed message list', (t) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    expect(jumpToLatest(scroll), isNull);
    await show(
      t,
      ListView.builder(
        controller: scroll,
        reverse: true,
        itemExtent: 60,
        itemCount: 100,
        itemBuilder: (_, i) => Text('Message $i'),
      ),
    );
    expect(jumpToLatest(scroll), isNull);
    await t.drag(find.byType(ListView), const Offset(0, 260));
    await settle(t);
    final jump = jumpToLatest(scroll);
    expect(jump?.label, 'Jump to latest');
    jump!.onPress();
    await settle(t);
    expect(scroll.offset, 0);
    expect(jumpToLatest(scroll), isNull);
    expect(find.text('Message 0'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    jump.onPress();
    expect(t.takeException(), isNull);
  });
}
