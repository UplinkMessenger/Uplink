// Emoji suggestions while typing (lib/ui/chat/emoji_suggestions.dart): the arrow keys, emoticons turned into emoji, and a
// composer that closes while the catalog is still loading.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/emoji/emoji.dart';
import 'package:ghost_messaging/ui/chat/emoji_suggestions.dart';

TextEditingValue _typed(String text) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: text.length),
);

void main() {
  testWidgets('Closing a composer during the emoji asset read leaves its old listeners alone', (t) async {
    final app = AppState();
    var closed = false;
    var readsAfterClose = 0;
    await t.runAsync(() async {
      final controller = TextEditingController();
      final suggestions = EmojiShortcodeSuggester(
        controller,
        app: () {
          if (closed) readsAfterClose++;
          return app;
        },
      );
      controller.value = _typed(':thu');
      suggestions.dispose();
      controller.dispose();
      closed = true;
      await EmojiData.load();
      await Future<void>.delayed(Duration.zero);
    });
    expect(readsAfterClose, 0);
    expect(t.takeException(), isNull);
  });

  testWidgets('Arrows change the selected suggestion, wrap and insert exactly the highlighted emoji', (t) async {
    await t.runAsync(EmojiData.load);
    final controller = TextEditingController();
    final app = AppState();
    final suggestions = EmojiShortcodeSuggester(controller, app: () => app);
    addTearDown(() {
      suggestions.dispose();
      controller.dispose();
    });
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Focus(
          onKeyEvent: (_, event) => suggestions.key(event) ?? KeyEventResult.ignored,
          autofocus: true,
          child: const SizedBox(),
        ),
      ),
    );
    await t.pump();
    controller.value = _typed('Thanks :thu');
    final matches = suggestions.found;
    expect(matches.length, greaterThan(1));
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(suggestions.chosen, matches.length - 1);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(suggestions.chosen, 0);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(suggestions.chosen, 1);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    expect(controller.text, 'Thanks ${matches[1].emoji}');
    expect(controller.selection.baseOffset, controller.text.length);
    expect(EmojiChoices(app).recent.first, matches[1].emoji);
    expect(suggestions.open, isFalse);
  });

  for (final enabled in [true, false]) {
    testWidgets('Emoticons honor the setting on both a typed space and send (enabled $enabled)', (t) async {
      await t.runAsync(EmojiData.load);
      final app = AppState()..setFlag(Emoticons.key, enabled);
      final controller = TextEditingController();
      final suggestions = EmojiShortcodeSuggester(controller, app: () => app);
      addTearDown(() {
        suggestions.dispose();
        controller.dispose();
      });
      controller.value = _typed('Great :D');
      controller.value = _typed('Great :D ');
      expect(controller.text, enabled ? 'Great 😃 ' : 'Great :D ');
      expect(controller.selection.extentOffset, controller.text.length);
      controller.value = _typed('Lunch :D');
      suggestions.finishFaces();
      expect(controller.text, enabled ? 'Lunch 😃' : 'Lunch :D');
      expect(controller.selection.extentOffset, controller.text.length);
      controller.value = _typed('Code `:D`');
      suggestions.finishFaces();
      expect(controller.text, 'Code `:D`');
    });
  }
}
