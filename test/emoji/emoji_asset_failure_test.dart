// Typing an emoji shortcode still works as plain text when the bundled emoji catalog can't be read. It has a file of
// its own because the catalog is read once and then kept.

import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/chat/emoji_suggestions.dart';

void main() {
  testWidgets('A missing emoji catalog leaves shortcodes editable as plain text', (t) async {
    final requests = <String>[];
    t.binding.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', (request) async {
      requests.add(utf8.decode(request!.buffer.asUint8List(request.offsetInBytes, request.lengthInBytes)));
      return null;
    });
    final controller = TextEditingController();
    final suggestions = EmojiShortcodeSuggester(controller);
    addTearDown(() {
      suggestions.dispose();
      controller.dispose();
    });
    for (final value in ['Lunch :piz', 'Lunch :pizza:', 'Lunch :pizza: at noon']) {
      controller.value = TextEditingValue(text: value, selection: TextSelection.collapsed(offset: value.length));
      await t.pump();
      expect(controller.text, value);
      expect(controller.selection.baseOffset, value.length);
      expect(suggestions.open, isFalse);
      expect(t.takeException(), isNull);
    }
    expect(requests, ['assets/emoji/emoji.tsv']);
  });
}
