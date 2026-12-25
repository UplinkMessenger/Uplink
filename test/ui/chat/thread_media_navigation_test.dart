// Opening a picture or sticker in a text conversation at full size (lib/ui/chat/picture_overlay.dart).
// Saving it writes the original bytes, once.
import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/chat/picture_overlay.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';

import '../../support/chat_saves.dart';
import '../../support/list_harness.dart';

class _Photos implements SmsCalls, PhoneSide {
  _Photos(this.bytes, this.phone);
  final Uint8List bytes;
  final SmsCalls phone;
  final ids = <int>[];
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'part') {
      ids.add(arguments['id'] as int);
      return bytes as T?;
    }
    return phone.invokeMethod<T>(method, arguments);
  }
}

void main() {
  final bytes = File('assets/stickers/mischief/01.png').readAsBytesSync();
  late ChatSaves saves;
  late ListPhone phone;
  late _Photos parts;
  setUp(() {
    saves = ChatSaves()..install();
    phone = ListPhone([])..install();
    final original = Sms.calls;
    Sms.calls = parts = _Photos(bytes, original);
    addTearDown(() => Sms.calls = original);
  });
  final drawn = find.byWidgetPredicate((w) => w is RawImage && w.image != null && w.image!.width > 80);
  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  }

  testWidgets('Saving an inline picture after resizing the pane writes the original bytes only once', (t) async {
    const id = 88801;
    final width = ValueNotifier<double>(300);
    addTearDown(width.dispose);
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: ValueListenableBuilder<double>(
          valueListenable: width,
          builder: (context, w, _) => threadPictureForTest(id: id, maxWidth: w),
        ),
      ),
      AppState(),
      platform: 'desktop',
      size: const Size(1000, 800),
    );
    await waitForSave(t, drawn);
    final first = t.getSize(drawn).width;
    width.value = 140;
    await settle(t);
    await waitForSave(t, drawn);
    expect(t.getSize(drawn).width, lessThan(first));
    await t.tap(drawn, buttons: kSecondaryButton);
    await settle(t);
    await t.tap(find.text('Save image'));
    await settle(t);
    await waitForSave(t, find.textContaining('Saved to'));
    expect(saves.files.single.readAsBytesSync(), bytes);
    expect(parts.ids, [id]);
    await close(t);
  });
  testWidgets('A received MMS sticker previews the original and retains its local message', (t) async {
    const address = '+15550000102';
    phone.conversations.add(ListPhone.conversation(7, address, 'Sticker', name: 'Reese'));
    phone.messages[7] = [
      {
        'thread': 7,
        'id': 19,
        'kind': 'mms',
        'body': '',
        'address': address,
        'date': DateTime.now().millisecondsSinceEpoch,
        'read': true,
        'parts': [
          {'id': 88802, 'type': 'image/png', 'name': 'ghost-sticker-01.png'},
        ],
      },
    ];
    await pumpScreen(
      t,
      await loadSheet(t),
      const ThreadScreen(
        thread: 7,
        people: [Person(address: address, name: 'Reese')],
      ),
      AppState(),
      size: const Size(530, 990),
    );
    await waitForSave(t, drawn);
    await t.tap(drawn, buttons: kSecondaryButton);
    await settle(t);
    await t.tap(find.text('Open'));
    await settle(t);
    final preview = t.widget<PictureOverlay>(find.byType(PictureOverlay));
    expect(preview.bytes, bytes);
    expect(preview.name, 'Sticker.png');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(find.byType(PictureOverlay), findsNothing);
    expect(phone.messages[7]!.single['id'], 19);
    expect(parts.ids, [88802]);
    await close(t);
  });
}
