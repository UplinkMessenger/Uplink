import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:image/image.dart' as img;

import '../../support/list_harness.dart';

/// GMFB-73 (@kevin, Android 0.12.47: "When an image is present on mobile scrolling down seems to loop or jitter"). A
/// picture scrolled away and come back to was a grey square, then nothing while it was decoded, then its own shape:
/// three heights in a list held from its foot, so what was above it jumped. It keeps the room it was last drawn in.
class _Phone implements SmsCalls {
  _Phone(this.bytes, {this.share = false});
  final bool share;
  final Uint8List bytes;
  var asked = 0;

  /// While set, a picture's bytes wait for it: the phone still reading them.
  Completer<void>? hold;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method != 'part') return null;
    asked++;
    await hold?.future;
    // Read anew each time, as the phone's are: not the picture Flutter already has made of the same bytes.
    return (share ? bytes : Uint8List.fromList(bytes)) as T?;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a long picture history retains recent shapes and evicts the oldest', (tester) async {
    // Reuse the same pixels so decoding 400 thumbnails can share one image.
    final png = Uint8List.fromList(img.encodePng(img.Image(width: 40, height: 20)));
    final old = Sms.calls;
    final phone = _Phone(png, share: true);
    Sms.calls = phone;
    addTearDown(() => Sms.calls = old);
    final sheet = await loadSheet(tester);
    const first = 830000, latest = first + 400;
    Future<void> show(List<int> ids) => pumpScreen(tester, sheet, Center(child: Wrap(children: [
      for (final id in ids)
        KeyedSubtree(key: ValueKey(id), child: threadPictureForTest(id: id, maxWidth: 20)),
    ])), AppState(), size: const Size(800, 680));
    Size room(int id) => tester.getSize(find.descendant(of: find.byKey(ValueKey(id)), matching: find.byType(FutureBuilder<Uint8List?>)));
    Future<void> drawn() async {
      final waiting = find.byKey(const ValueKey('picture-waiting'));
      for (var i = 0; i < 40 && waiting.evaluate().isNotEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      expect(waiting, findsNothing);
    }

    await show([first]);
    await drawn();
    expect(room(first), const Size(20, 10));
    await show([for (var id = first + 1; id <= latest; id++) id]);
    await drawn();
    expect(room(latest), const Size(20, 10));
    await tester.pumpWidget(const SizedBox());
    // Reconnect to force cold reads. Evicting the bytes from the LRU alone
    // still lets the shared PNG be recovered through a weak reference.
    final reconnected = _Phone(png)..hold = Completer<void>();
    Sms.calls = reconnected;
    await show([first, latest]);
    expect(reconnected.asked, 2);
    expect(find.byKey(const ValueKey('picture-waiting')), findsNWidgets(2));
    expect(room(first), const Size(14, 14));
    expect(room(latest), const Size(20, 10));
    reconnected.hold!.complete();
    await drawn();
    expect(room(first), room(latest));
  });

  testWidgets('a picture read again keeps the room it was drawn in, from its first frame until it is drawn', (tester) async {
    // Twice as wide as tall: nothing like the square that stands for one not seen before.
    final png = Uint8List.fromList(img.encodePng(img.Image(width: 400, height: 200)));
    final old = Sms.calls;
    Sms.calls = _Phone(png);
    addTearDown(() => Sms.calls = old);
    final sheet = await loadSheet(tester);
    const width = 300.0, id = 730001;
    Future<void> show(Key key) => pumpScreen(tester, sheet, Align(alignment: Alignment.topLeft, child: KeyedSubtree(key: key, child: threadPictureForTest(id: id, maxWidth: width))), AppState());
    Size room(Key key) => tester.getSize(find.descendant(of: find.byKey(key), matching: find.byType(FutureBuilder<Uint8List?>)));
    Future<void> drawn() async {
      for (var i = 0; i < 20 && find.byKey(const ValueKey('picture-waiting')).evaluate().isNotEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
    }

    const first = ValueKey('first'), again = ValueKey('again');
    await show(first);
    expect(room(first), const Size(width * 0.7, width * 0.7), reason: 'never seen: a square stands for it');
    await drawn();
    expect(find.byKey(const ValueKey('picture-waiting')), findsNothing);
    final own = room(first);
    expect(own, const Size(width, width / 2), reason: 'its own shape once drawn');

    // Scrolled away, let go, and come back to: the widget is made again and its bytes are asked for again.
    await tester.pumpWidget(const SizedBox());
    // Invalidate both strong and weak byte caches without relying on GC.
    final phone = _Phone(png)..hold = Completer<void>();
    Sms.calls = phone;
    imageCache.clear();
    imageCache.clearLiveImages();
    await show(again);
    expect(find.byKey(const ValueKey('picture-waiting')), findsOneWidget, reason: 'its bytes not read yet');
    expect(room(again), own, reason: 'the room it had, while it is read');
    // Its bytes here and not yet a picture: still that room, never nothing.
    phone.hold!.complete();
    phone.hold = null;
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('picture-waiting')), findsOneWidget, reason: 'read, and not yet made into a picture');
    expect(room(again), own, reason: 'the room it had, while it is made');
    await drawn();
    expect(phone.asked, 1, reason: 'it was read from the phone again');
    expect(find.byKey(const ValueKey('picture-waiting')), findsNothing);
    expect(room(again), own);
    expect(tester.takeException(), isNull);
  });
}
