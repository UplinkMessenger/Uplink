import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/paste_images.dart';

/// A picture pasted on a computer goes to the message field the cursor is in, and to none that can take no more (Matt,
/// 2026-11-20: "pasting a screenshot into the compose bar isn't adding attachements"; lib/ui/paste_images.dart).
void main() {
  testWidgets('menu and keyboard share the clipboard and ignore an image arriving after focus moves', (tester) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    final images = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    final pending = Completer<String>();
    var reads = 0;
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_desktop/system'), (call) async {
      if (call.method != 'pasteImage') return null;
      return switch (++reads) {
        1 => '/tmp/menu.png',
        2 => null,
        _ => await pending.future,
      };
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async =>
        call.method == 'Clipboard.getData' ? {'text': 'words'} : null);
    await tester.pumpWidget(WidgetsApp(
      color: const Color(0xFF000000),
      builder: (_, _) => PasteImages(
        focusNode: focus,
        onImage: images.add,
        child: EditableText(
          focusNode: focus,
          controller: controller,
          style: const TextStyle(fontSize: 14),
          cursorColor: const Color(0xFF000000),
          backgroundCursorColor: const Color(0xFF888888),
        ),
      ),
    ));
    final field = find.byType(EditableText);
    await tester.showKeyboard(field);
    await PasteImages.paste(tester.state<EditableTextState>(field));
    expect(images, ['/tmp/menu.png']);
    expect(controller.text, isEmpty);

    Future<void> paste() async {
      final modifier = Platform.isMacOS ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
    }

    await paste();
    expect(controller.text, 'words');
    await paste();
    expect(reads, 3);
    focus.unfocus();
    await tester.pump();
    pending.complete('/tmp/late.png');
    await tester.pump();
    expect(images, ['/tmp/menu.png']);
  });

  testWidgets('a pasted picture goes to the field with the cursor, not to a full one, nor to none', (tester) async {
    final a = FocusNode(), b = FocusNode();
    final toA = <String>[], toB = <String>[];
    var bFull = false;
    late StateSetter set;
    Widget field(FocusNode f, TextEditingController c) => EditableText(controller: c, focusNode: f, style: const TextStyle(fontSize: 14), cursorColor: const Color(0xFF000000), backgroundCursorColor: const Color(0xFF888888));
    final ca = TextEditingController(), cb = TextEditingController();
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: const MediaQueryData(),
        child: StatefulBuilder(builder: (context, s) {
          set = s;
          return Column(children: [
            PasteImages(focusNode: a, onImage: toA.add, child: field(a, ca)),
            PasteImages(focusNode: b, enabled: !bFull, onImage: toB.add, child: field(b, cb)),
          ]);
        }),
      ),
    ));
    expect(PasteImages.pastedForTest('/tmp/none.png'), isFalse, reason: 'no field has the cursor');
    a.requestFocus();
    await tester.pump();
    expect(PasteImages.pastedForTest('/tmp/one.png'), isTrue);
    b.requestFocus();
    await tester.pump();
    PasteImages.pastedForTest('/tmp/two.png');
    expect(toA, ['/tmp/one.png']);
    expect(toB, ['/tmp/two.png']);
    set(() => bFull = true);
    await tester.pump();
    expect(PasteImages.pastedForTest('/tmp/three.png'), isFalse, reason: 'the field with the cursor holds all it may');
    expect(toB, ['/tmp/two.png']);
  });
}
