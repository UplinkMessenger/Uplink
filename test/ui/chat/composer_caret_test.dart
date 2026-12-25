// The caret and the tools of the message box (lib/ui/chat/composer_box.dart) stay where they are from the first letter on,
// checked frame by frame.
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/chat/composer_box.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';

class _Chat extends StatefulWidget {
  const _Chat({required this.controller, required this.focus});
  final TextEditingController controller;
  final FocusNode focus;

  @override
  State<_Chat> createState() => _ChatState();
}

class _ChatState extends State<_Chat> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final has = widget.controller.text.isNotEmpty;
    final buttons = composerButtons(t, hasSomething: has, onAttach: () {}, onSticker: () {}, onRecord: () {}, onSend: has ? () {} : null, emoji: true, onEmoji: () {});
    return Align(
      alignment: Alignment.bottomCenter,
      child: ComposerBox(
        typing: has,
        plus: buttons.plus,
        ends: buttons.ends,
        below: buttons.below,
        field: ComposerField(controller: widget.controller, focusNode: widget.focus, hint: 'Message', onSubmitted: () {}),
      ),
    );
  }
}

/// GMFB-147 (Matt, Mac 0.13.40): "When typing in the chatbar the cursor shifts to the left then animates back to the
/// right spot instead it should just remain in place when typing".
void main() {
  testWidgets('the first character enables Send without moving or replacing the tools', (tester) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await pumpScreen(tester, await loadSheet(tester), _Chat(controller: controller, focus: focus), AppState());
    Finder tool(String name) => find.byKey(ValueKey('composer-$name'));
    final tools = ['plus', 'stickers', 'mic', 'send'];
    final positions = [for (final name in tools) tester.getCenter(tool(name))];
    expect(tester.widget<IconTap>(tool('send')).onPressed, isNull);
    expect(positions[1].dx, lessThan(positions[2].dx));
    expect(positions[2].dx, lessThan(positions[3].dx));
    await tester.enterText(find.byType(EditableText), 'Hi');
    for (final delay in [0, 80, 250]) {
      await tester.pump(Duration(milliseconds: delay));
      expect([for (final name in tools) tester.getCenter(tool(name))], positions);
      expect(tester.widget<IconTap>(tool('send')).onPressed, isNotNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a narrow pane keeps stickers available under Add while typing', (tester) async {
    final controller = TextEditingController(text: 'Draft');
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await pumpScreen(tester, await loadSheet(tester), Center(child: SizedBox(width: 240, child: _Chat(controller: controller, focus: focus))), AppState());
    expect(find.byKey(const ValueKey('composer-stickers')), findsNothing);
    expect(find.byKey(const ValueKey('composer-mic')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('composer-plus')));
    await settle(tester);
    expect(find.text('Stickers'), findsOneWidget);
    expect(find.text('Add an attachment'), findsOneWidget);
    await tester.tap(find.text('Stickers'));
    await settle(tester);
    expect(controller.text, 'Draft');
    await tester.pumpWidget(const SizedBox());
  });

  for (final direction in TextDirection.values) {
    testWidgets('the hint and draft start clear of the attachment button on the first frame in ${direction.name}', (tester) async {
      final sheet = await loadSheet(tester);
      final controller = TextEditingController();
      final focus = FocusNode();
      final visible = ValueNotifier(false);
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      addTearDown(visible.dispose);
      // Mount the composer after the screen settles so we see its very first layout.
      await pumpScreen(tester, sheet, ValueListenableBuilder<bool>(
        valueListenable: visible,
        builder: (_, show, _) => show ? _Chat(controller: controller, focus: focus) : const SizedBox(),
      ), AppState(), direction: direction);
      visible.value = true;
      await tester.pump();
      final plus = tester.getRect(find.byKey(const ValueKey('composer-plus')));
      final rtl = direction == TextDirection.rtl;
      double leading(Finder finder) {
        final rect = tester.getRect(finder);
        return rtl ? rect.right : rect.left;
      }
      final start = leading(find.text('Message'));
      expect(rtl ? plus.left - start : start - plus.right, greaterThan(0));
      for (final text in ['', 'Hi', '']) {
        controller.text = text;
        await tester.pump();
        for (var i = 0; i < 12; i++) {
          expect(leading(find.byType(EditableText)), closeTo(start, .01));
          if (text.isEmpty) expect(leading(find.text('Message')), closeTo(start, .01));
          await tester.pump(const Duration(milliseconds: 25));
        }
      }
    });
  }

  testWidgets('the caret stays where the last letter typed put it, every frame', (tester) async {
    final sheet = await loadSheet(tester);
    final c = TextEditingController();
    final focus = FocusNode();
    await pumpScreen(tester, sheet, _Chat(controller: c, focus: focus), AppState());
    focus.requestFocus();
    await tester.pump(const Duration(milliseconds: 400));
    RenderEditable editable() => tester.allRenderObjects.whereType<RenderEditable>().first;
    double caretX() {
      final r = editable();
      final rect = r.getLocalRectForCaret(TextPosition(offset: c.text.length));
      return r.localToGlobal(rect.topLeft).dx;
    }
    double fieldLeft() => tester.getTopLeft(find.byType(EditableText)).dx;
    final emptyLeft = fieldLeft();
    for (final word in ['H', 'He', 'Hel', 'Hell', 'Hello']) {
      tester.testTextInput.updateEditingValue(TextEditingValue(text: word, selection: TextSelection.collapsed(offset: word.length)));
      await tester.pump();
      final settled = <double>[];
      final fields = <double>[];
      for (var i = 0; i < 14; i++) {
        settled.add(caretX());
        fields.add(fieldLeft());
        await tester.pump(const Duration(milliseconds: 25));
      }
      final end = caretX();
      expect(fields.every((x) => (x - emptyLeft).abs() < 0.5), isTrue, reason: 'field left edge while typing "$word": $fields (empty: $emptyLeft)');
      expect(settled.every((x) => (x - end).abs() < 0.5), isTrue, reason: 'caret x while typing "$word": $settled, settles at $end');
    }
    focus.dispose();
  }, variant: TargetPlatformVariant.all());
}
