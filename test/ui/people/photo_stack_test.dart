// Several pictures sent together, shown as a stack to swipe through (lib/ui/people/photo_stack.dart), in circles, networks and
// texts. Small previews stand in for the pictures behind; an original is loaded only once its picture is at the front.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/files_model.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/people/photo_stack.dart';
import 'package:ghost_messaging/ui/chat/picture_overlay.dart';
import 'package:ghost_messaging/ui/spaces/space_chat_files.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/list_harness.dart';

void main() {
  final now = DateTime(2026, 12, 18);
  Finder arrow(String label) => find.byWidgetPredicate((w) => w is IconTap && w.label == label);
  Finder tile(int i) => find.byKey(ValueKey('photo-$i'));
  ChatPhoto photo(int i, {int width = 1920, int height = 720, VoidCallback? open}) => ChatPhoto(
    name: 'Picture $i.webp',
    width: width,
    height: height,
    build: (size, fit) => GestureDetector(
      key: ValueKey('photo-$i'),
      onTap: open,
      behavior: HitTestBehavior.opaque,
      child: SizedBox.fromSize(size: size),
    ),
  );
  setUp(() => ListPhone([]).install());

  testWidgets('a single photo fits the pane and shows its full aspect ratio, without album controls', (tester) async {
    final sheet = await loadSheet(tester);
    await pumpScreen(
      tester,
      sheet,
      Center(child: PhotoStack(photos: [photo(1)])),
      AppState(),
      size: const Size(1320, 900),
    );
    final size = tester.getSize(tile(1));
    expect(size.width, inInclusiveRange(660, 736));
    expect(size.aspectRatio, closeTo(1920 / 720, .01));
    expect(find.text('1920 × 720'), findsOneWidget);
    expect(find.text('All'), findsNothing);
    await pumpScreen(
      tester,
      sheet,
      Center(
        child: SizedBox(width: 248, child: PhotoStack(photos: [photo(2, width: 400, height: 800)])),
      ),
      AppState(),
    );
    expect(tester.getSize(tile(2)).width, lessThan(248));
    expect(tester.getSize(tile(2)).height, lessThanOrEqualTo(892 * .48));
    expect(tester.getSize(tile(2)).aspectRatio, closeTo(.5, .01));
  });

  testWidgets('All uses supplied previews before loading the selected original', (tester) async {
    final sheet = await loadSheet(tester);
    final preview = MemoryImage(File('assets/stickers/mischief/14.png').readAsBytesSync());
    final photos = [photo(1), ChatPhoto(preview: preview, build: photo(2).build)];
    await pumpScreen(tester, sheet, Center(child: PhotoStack(photos: photos)), AppState());
    await tester.tap(find.text('All'));
    await settle(tester);
    expect(find.image(preview), findsOneWidget);
    expect(tile(2), findsNothing);
    await tester.tap(find.text('2'));
    await settle(tester);
    expect(tile(2), findsOneWidget);
    expect(find.text('2 / 2'), findsOneWidget);
  });

  testWidgets('swipe, arrows, wraparound and All select a picture without opening it or shifting the chat', (tester) async {
    final sheet = await loadSheet(tester);
    int? opened;
    final photos = [photo(1), photo(2, width: 480, height: 720), photo(3, open: () => opened = 3)];
    await pumpScreen(tester, sheet, Center(child: PhotoStack(photos: photos)), AppState());
    final height = tester.getSize(find.byType(PhotoStack)).height;
    expect(find.text('1 / 3'), findsOneWidget);
    expect(tile(2), findsNothing);
    await tester.drag(tile(1), const Offset(-150, 0));
    await settle(tester);
    expect(find.text('2 / 3'), findsOneWidget);
    expect(tester.getSize(find.byType(PhotoStack)).height, height);
    await tester.tap(arrow('Previous image'));
    await settle(tester);
    expect(tile(1), findsOneWidget);
    await tester.tap(find.text('All'));
    await settle(tester);
    for (final i in [1, 2, 3]) {
      expect(tile(i), findsOneWidget);
    }
    await tester.tapAt(tester.getCenter(tile(3)));
    await settle(tester);
    expect(opened, isNull);
    expect(find.text('3 / 3'), findsOneWidget);
    await tester.tap(tile(3));
    expect(opened, 3);
    await tester.tap(arrow('Next image'));
    await settle(tester);
    expect(tile(1), findsOneWidget);
  });

  for (final direction in TextDirection.values) {
    testWidgets('a portrait reveals the next preview without opening either original ($direction)', (tester) async {
      final sheet = await loadSheet(tester);
      final preview = MemoryImage(File('assets/stickers/mischief/14.png').readAsBytesSync());
      var opened = false;
      final photos = [
        photo(1, width: 600, height: 900),
        ChatPhoto(name: 'Ridge.jpg', width: 1600, height: 900, preview: preview, build: photo(2, open: () => opened = true).build),
        photo(3),
      ];
      final rtl = direction == TextDirection.rtl;
      for (final width in [330.0, 520.0]) {
        await pumpScreen(tester, sheet, Center(child: PhotoStack(key: ValueKey(width), maxWidth: width, photos: photos)),
            AppState(), size: const Size(1200, 720), direction: direction);
        final stack = tester.getRect(find.byType(PhotoStack));
        final front = tester.getRect(tile(1));
        expect(front.width / front.height, closeTo(2 / 3, .01));
        expect(rtl ? stack.right - front.right : front.left - stack.left, lessThan(8));
        expect(stack.width - front.width, greaterThan(stack.width * .35));
        expect(tile(2), findsNothing);
        final point = Offset(rtl ? stack.left + 48 : stack.right - 48, front.center.dy);
        await tester.tapAt(point);
        await settle(tester);
        expect(opened, isFalse);
        expect(tile(2), findsOneWidget);
        expect(tester.getSize(tile(2)).width, greaterThan(front.width));
        expect(tester.getRect(find.byType(PhotoStack)), stack);
        await tester.drag(tile(2), Offset(rtl ? -100 : 100, 0));
        await settle(tester);
        expect(tester.getRect(tile(1)), front);
        await tester.dragFrom(point, Offset(rtl ? 100 : -100, 0));
        await settle(tester);
        expect(tile(2), findsOneWidget);
        expect(opened, isFalse);
      }
    });
  }

  testWidgets('absent thumbnails leave only a narrow edge behind the portrait', (tester) async {
    final photos = [photo(1, width: 400, height: 800), photo(2)];
    await pumpScreen(tester, await loadSheet(tester), Center(child: PhotoStack(photos: photos)), AppState());
    final front = tester.getRect(tile(1));
    final back = find.byKey(const ValueKey('photo-preview-1'));
    expect(tester.getRect(back).right - front.right, lessThan(30));
    expect(tile(2), findsNothing);
    await tester.tap(arrow('Next image'));
    await settle(tester);
    expect(tile(2), findsOneWidget);
  });

  testWidgets('a narrow RTL pane reverses swipe direction and survives an album shrinking', (tester) async {
    final sheet = await loadSheet(tester);
    Future<void> show(int count) => pumpScreen(
      tester,
      sheet,
      Center(
        child: SizedBox(width: 185, child: PhotoStack(photos: [for (var i = 1; i <= count; i++) photo(i)])),
      ),
      AppState(),
      direction: TextDirection.rtl,
    );
    await show(2);
    await tester.drag(tile(1), const Offset(94, 0));
    await settle(tester);
    expect(tile(2), findsOneWidget);
    await show(1);
    expect(tile(1), findsOneWidget);
    expect(find.text('All'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('space photos stack together while a document and a playable video stay available', (tester) async {
    final sheet = await loadSheet(tester);
    SpaceFile file(String name) => SpaceFile(
      id: name,
      name: name,
      size: autoFetchMost + 1,
      mime: '',
      sha: '',
      key: Uint8List(32),
      prefix: Uint8List(8),
      by: 'maya',
      byName: 'Maya',
      at: 0,
      width: 1600,
      height: 900,
    );
    final message = HangoutMessage(
      id: 'a',
      from: 'maya',
      name: 'Maya',
      text: '',
      at: 0,
      files: [file('a.jpg'), file('note.pdf'), file('b.jpg'), file('clip.mp4')],
    );
    await pumpScreen(
      tester,
      sheet,
      SingleChildScrollView(
        child: Align(
          alignment: Alignment.topLeft,
          child: SpaceChatFiles(
            channel: const VoiceChannel(seed: 'aa', name: 'General', kind: SpaceKind.text),
            message: message,
            maxWidth: 730,
            ground: const Color(0xFF222222),
            ink: const Color(0xFFFFFFFF),
          ),
        ),
      ),
      AppState(),
      size: const Size(1280, 1000),
    );
    expect(find.text('note.pdf'), findsOneWidget);
    expect(find.byKey(const ValueKey('space-chat-play')), findsOneWidget);
    expect(find.text('1 / 2'), findsOneWidget);
    expect(tester.getSize(find.byType(PhotoStack)).width, greaterThan(650));
    await tester.tap(arrow('Next image'));
    await settle(tester);
    expect(find.bySemanticsLabel(RegExp('^Picture b.jpg')), findsOneWidget);
  });

  testWidgets('phone messages group pictures without swallowing stickers or their caption', (tester) async {
    final sheet = await loadSheet(tester);
    const number = '+15551230001';
    final phone = ListPhone([ListPhone.conversation(91, number, 'A trip')]);
    phone.messages[91] = [
      {
        'id': 38,
        'kind': 'mms',
        'address': number,
        'body': 'A trip',
        'date': now.millisecondsSinceEpoch,
        'outgoing': false,
        'state': 'received',
        'read': true,
        'parts': [
          {'id': 913, 'type': 'image/png', 'name': 'first.png'},
          {'id': 914, 'type': 'image/png', 'name': 'ghost-sticker-14.png'},
          {'id': 915, 'type': 'image/png', 'name': 'last.png'},
        ],
      },
    ];
    phone.install();
    final bytes = File('assets/stickers/mischief/14.png').readAsBytesSync();
    for (final id in [913, 914, 915]) {
      Sms.instance.holdPart(id, Future.value(bytes));
    }
    await pumpScreen(
      tester,
      sheet,
      const ThreadScreen(
        thread: 91,
        people: [Person(address: number, name: 'Maya')],
      ),
      AppState(),
    );
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is LinkedText && w.text == 'A trip'), findsOneWidget);
    await tester.tap(arrow('Next image'));
    await settle(tester);
    expect(find.text('last.png'), findsOneWidget);
    final selected = find.descendant(of: find.byType(PhotoStack), matching: find.byKey(const ValueKey(915)));
    await tester.tap(selected);
    await settle(tester);
    expect(find.byKey(const ValueKey('picture-overlay')), findsOneWidget);
    expect(tester.widget<PictureOverlay>(find.byType(PictureOverlay)).name, 'last.png');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.text('2 / 2'), findsOneWidget);
  });

  testWidgets('a connected channel loads the selected photo and uses the wide chat column', (tester) async {
    final sheet = await loadSheet(tester);
    final network = FakeNetwork(
      'telegram',
      'Telegram',
      [InboxChat(network: 'telegram', id: '10', title: 'Wallpapers', group: true, date: now, snippet: 'Album')],
      {
        '10': [
          InboxMessage(
            id: 'm1',
            date: now,
            mine: false,
            text: 'Album',
            sender: 'Maya',
            media: const [
              InboxMedia(kind: 'photo', fileId: 81, width: 1600, height: 900, name: 'a.png'),
              InboxMedia(kind: 'photo', fileId: 82, width: 900, height: 1600, name: 'b.png'),
            ],
          ),
        ],
      },
    );
    Inbox.instance = Inbox.of([network]);
    addTearDown(() => Inbox.instance = null);
    await pumpScreen(
      tester,
      sheet,
      InboxChatScreen(network: network, chatId: '10'),
      AppState(),
      size: const Size(1250, 920),
      platform: 'desktop',
    );
    expect(tester.getSize(find.byType(PhotoStack)).width, greaterThan(600));
    expect(network.wanted, contains(81));
    expect(network.wanted, isNot(contains(82)));
    await tester.tap(arrow('Next image'));
    await settle(tester);
    expect(network.wanted, contains(82));
    expect(find.text('b.png'), findsOneWidget);
  });
}
