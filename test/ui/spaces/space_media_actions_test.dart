// Files, pictures, videos and stickers in a space's chat (lib/ui/spaces/space_chat_files.dart): previews, downloads and
// retries. A download that comes back late must not replace a newer file of the same name.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/chat/stickers.dart';
import 'package:ghost_messaging/ui/chat/chat_text_file.dart';
import 'package:ghost_messaging/files/ui/file_badge.dart';
import 'package:ghost_messaging/files/ui/file_preview.dart';
import 'package:ghost_messaging/ui/people/photo_stack.dart';
import 'package:ghost_messaging/ui/spaces/space_chat_files.dart';
import 'package:ghost_messaging/files/chat_uploads.dart' show OutgoingFile;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

class _Store extends Fake with ChangeNotifier implements FilesStore {
  @override
  bool browser = false;
  final pending = <String, Completer<String>>{};
  final local = <String, String>{};

  @override
  String? cached(SpaceFile f) => local[f.id];

  @override
  Transfer? downloading(SpaceFile f) => null;

  @override
  Future<String> fetch(VoiceChannel c, SpaceFile f) => pending.putIfAbsent(f.id, Completer<String>.new).future;
}

void main() {
  final channel = VoiceChannel.make('Files');
  const ground = Color(0xffeaeaea), ink = Color(0xff151515);
  const image = 'assets/art/ghost-mark.png';
  late _Store store;
  setUp(() => store = _Store());
  tearDown(() => store.dispose());

  SpaceFile file(String name, {bool thumbnail = false, int size = 256}) => SpaceFile(
    id: NetCrypto.hex(NetCrypto.randomBytes(16)),
    name: name,
    size: size,
    mime: '',
    sha: '',
    key: NetCrypto.randomBytes(32),
    prefix: NetCrypto.randomBytes(8),
    by: 'a',
    byName: 'Maya',
    at: 0,
    thumb: thumbnail ? File(image).readAsBytesSync() : null,
  );

  HangoutMessage message(List<SpaceFile> files) => HangoutMessage(id: 'one', from: 'a', name: 'Maya', text: '', files: files, at: 0);
  Widget received(List<SpaceFile> files) =>
      SpaceChatFiles(channel: channel, message: message(files), maxWidth: 320, ground: ground, ink: ink, store: store);

  Future<void> show(WidgetTester tester, Widget child) async {
    final h = await SpaceHarness.load(tester);
    await pumpScreen(tester, h.sheet, Center(child: child), AppState(), size: const Size(800, 1140));
  }

  Future<void> secondary(WidgetTester tester, Finder target) async {
    await tester.tap(target, buttons: kSecondaryButton);
    await settle(tester);
  }

  String heldText(String text) {
    final sink = HeldFiles.sink()..add(utf8.encode(text));
    final path = sink.finish('text/plain');
    addTearDown(() => HeldFiles.release(path));
    return path;
  }

  testWidgets('a late space download cannot replace a newer attachment with the same filename', (tester) async {
    store.browser = true;
    final first = file('plan.txt'), second = file('plan.txt');
    final selected = ValueNotifier(first);
    addTearDown(selected.dispose);
    await show(tester, ValueListenableBuilder<SpaceFile>(valueListenable: selected, builder: (_, f, _) => received([f])));
    expect(store.pending.keys, [first.id]);
    selected.value = second;
    await settle(tester);
    expect(store.pending.keys, [first.id, second.id]);
    store.pending[second.id]!.complete(heldText('New departure · 5 PM'));
    await settle(tester);
    store.pending[first.id]!.complete(heldText('Old departure · 4 PM'));
    await settle(tester);
    expect(find.text('Old departure · 4 PM'), findsNothing);
    expect(find.text('New departure · 5 PM'), findsOneWidget);
    final card = tester.widget<ChatTextFile>(find.byType(ChatTextFile));
    expect(card.kind, ChatTextKind.text);
    expect(card.received, isTrue);
    expect(card.held, isTrue);
    expect(card.size, second.size);
    expect(tester.getSize(find.byType(ChatTextFile)).width, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);
  });

  testWidgets('opening an unknown-size text file downloads only that file and leaves the PDF as a chip', (tester) async {
    store.browser = true;
    final note = file('route.txt', size: 0), pdf = file('directions.pdf');
    await show(tester, received([pdf, note]));
    expect(find.byType(ChatTextFile), findsOneWidget);
    expect(find.byType(FileBadge), findsOneWidget);
    expect(find.text(pdf.name), findsOneWidget);
    expect(store.pending, isEmpty);
    await tester.tap(find.text(note.name));
    await settle(tester);
    expect(store.pending.keys, [note.id]);
    store.pending[note.id]!.complete(heldText('Take the east path'));
    await settle(tester);
    expect(find.text('Take the east path'), findsOneWidget);
    expect(find.byType(FilePreviewScreen), findsNothing);
    Navigator.of(tester.element(find.text('Take the east path'))).pop();
    await settle(tester);
    expect(find.text(pdf.name), findsOneWidget);
    expect(store.pending.keys, [note.id]);
  });

  testWidgets('a sent CSV uses its local copy and the attachment menu copies only the filename', (tester) async {
    store.browser = true;
    final table = file('routes.csv', size: 400000);
    const words = 'Name,Platform\nLocal,3';
    store.local[table.id] = heldText(words);
    await show(
      tester,
      SpaceChatFiles(
        channel: channel,
        message: message([table]),
        maxWidth: 240,
        ground: ground,
        ink: ink,
        mine: true,
        store: store,
      ),
    );
    final card = tester.widget<ChatTextFile>(find.byType(ChatTextFile));
    expect(card.received, isFalse);
    expect(card.kind, ChatTextKind.code);
    expect(find.text(words), findsOneWidget);
    final copied = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add(call.arguments['text'] as String);
      return null;
    });
    await secondary(tester, find.text(table.name));
    await tester.tap(find.text('Copy file name'));
    await settle(tester);
    expect(copied, [table.name]);
    expect(store.pending, isEmpty);
    expect(find.text(words), findsOneWidget);
  });

  testWidgets('the voice flag takes precedence over a misleading text filename', (tester) async {
    final clip = file('caption.txt');
    await show(
      tester,
      SpaceChatFiles(
        channel: channel,
        message: HangoutMessage(id: 'clip', from: 'a', name: 'Maya', text: '', at: 0, files: [clip], voice: true),
        maxWidth: 320,
        ground: ground,
        ink: ink,
        store: store,
      ),
    );
    expect(find.byType(ChatTextFile), findsNothing);
    expect(find.text('Voice message'), findsOneWidget);
    await secondary(tester, find.text('Voice message'));
    expect(find.text('Play'), findsOneWidget);
    expect(store.pending, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('updating a picture ignores late data and only auto-fetches within the size limit', (tester) async {
    final previous = file('previous.png'),
        current = file('selected.png', thumbnail: true),
        large = file('large.png', size: autoFetchMost + 1, thumbnail: true);
    final selected = ValueNotifier(previous);
    addTearDown(selected.dispose);
    await show(tester, ValueListenableBuilder<SpaceFile>(valueListenable: selected, builder: (_, file, _) => received([file])));
    selected.value = current;
    await settle(tester);
    expect(store.pending.keys, [previous.id, current.id]);
    store.pending[current.id]!.complete(image);
    await settle(tester);
    Iterable<String> paths() => tester
        .widgetList<Image>(find.byType(Image))
        .map((i) => i.image)
        .whereType<ResizeImage>()
        .map((r) => r.imageProvider)
        .whereType<FileImage>()
        .map((f) => f.file.path);
    expect(paths(), [image]);
    store.pending[previous.id]!.complete('assets/art/profile-panorama.webp');
    await settle(tester);
    expect(paths(), [image]);
    selected.value = large;
    await settle(tester);
    expect(paths(), isEmpty);
    expect(store.pending.keys, isNot(contains(large.id)));
    final tile = find.bySemanticsLabel(RegExp('^Picture large.png'));
    await secondary(tester, tile);
    await tester.tap(find.text('Open'));
    await settle(tester);
    expect(store.pending.keys, contains(large.id));
    store.local[large.id] = image;
    store.pending[large.id]!.complete(image);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('picture-overlay-more')));
    await settle(tester);
    final page = tester.widget<FilePreviewScreen>(find.byType(FilePreviewScreen));
    expect(page.file, large);
    expect(page.chat, isTrue);
  });

  testWidgets('a failed automatic download preserves the thumbnail and lets a tap fetch it again', (tester) async {
    final photo = file('photo.png', thumbnail: true);
    await show(tester, received([photo]));
    store.pending.remove(photo.id)!.completeError(StateError('No connection'));
    await settle(tester);
    expect(tester.widgetList<Image>(find.byType(Image)).any((w) => w.image is MemoryImage), isTrue);
    await tester.tap(find.bySemanticsLabel(RegExp('^Picture photo.png')));
    await settle(tester);
    expect(store.pending, contains(photo.id));
    store.pending[photo.id]!.complete(image);
    await settle(tester);
    expect(find.byKey(const ValueKey('picture-overlay-close')), findsOneWidget);
  });

  testWidgets('a file chip opens a chat preview from both its menu and ordinary tap', (tester) async {
    final pdf = file('guide.pdf');
    store.local[pdf.id] = image;
    await show(tester, received([pdf]));
    await secondary(tester, find.text(pdf.name));
    await tester.tap(find.text('Open'));
    await settle(tester);
    final preview = find.byType(FilePreviewScreen);
    expect(tester.widget<FilePreviewScreen>(preview).file, pdf);
    expect(tester.widget<FilePreviewScreen>(preview).chat, isTrue);
    Navigator.of(tester.element(preview)).pop();
    await settle(tester);
    await tester.tap(find.text(pdf.name));
    await settle(tester);
    expect(tester.widget<FilePreviewScreen>(preview).store, store);
    expect(store.pending, isEmpty);
  });

  testWidgets('a video poster opens the download page when streaming is unavailable', (tester) async {
    store.browser = true;
    final video = file('walk.mp4', thumbnail: true);
    await show(tester, received([video]));
    await tester.tap(find.byKey(const ValueKey('space-chat-play')));
    await settle(tester);
    final page = tester.widget<FilePreviewScreen>(find.byType(FilePreviewScreen));
    expect(page.file, video);
    expect(page.chat, isTrue);
    expect(store.pending, contains(video.id));
  });

  testWidgets('browser thumbnails show the device limitation instead of downloading', (tester) async {
    final photo = file('item.png', thumbnail: true), video = file('item.mp4', thumbnail: true);
    await show(tester, SpaceFilesNotHere(message: message([photo, video]), maxWidth: 280, ground: ground, ink: ink));
    expect(find.byType(Image), findsNWidgets(2));
    await tester.tap(find.bySemanticsLabel('item.png. Opens on a phone or a computer'));
    await settle(tester);
    expect(find.text(SpaceFilesNotHere.words), findsOneWidget);
    expect(find.byType(FilePreviewScreen), findsNothing);
  });

  testWidgets('failed outgoing photos and videos expose retry and discard from the caption menu', (tester) async {
    var retries = 0, drops = 0;
    final photo = OutgoingFile(path: image, name: 'pic.png', size: 50, mime: 'image/png')..error = 'Failed';
    final video = OutgoingFile(path: 'clip.mp4', name: 'clip.mp4', size: 70, mime: 'video/mp4');
    final message = OutgoingMessage(id: 'draft', text: 'Samples', files: [photo, video], at: 0);
    await show(tester, SpaceOutgoing(message: message, maxWidth: 320, ground: ground, ink: ink, onRetry: () => retries++, onDiscard: () => drops++));
    expect(find.byType(PhotoStack), findsOneWidget);
    expect(find.byType(FileBadge), findsOneWidget);
    expect(find.textContaining('Not sent: Failed'), findsOneWidget);
    await secondary(tester, find.text('Samples'));
    await tester.tap(find.text('Try again').last);
    await settle(tester);
    expect(retries, 1);
    expect(drops, 0);
    await secondary(tester, find.text('Samples'));
    await tester.tap(find.text('Don’t send'));
    await settle(tester);
    expect(drops, 1);
  });

  testWidgets('a picked picture shows its local preview and can be removed before sending', (tester) async {
    final photo = (path: image, owned: false);
    String? removed;
    await show(tester, SpacePickedStrip(files: [photo], onRemove: (p) => removed = p.path));
    expect(find.byType(Image), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Take off ghost-mark.png'));
    expect(removed, image);
  });

  testWidgets('the sticker context menu opens the bundled image in full', (tester) async {
    final assets = await tester.runAsync(() => stickerAssets);
    expect(assets, contains('uplink-01'));
    await show(tester, const SpaceSticker(name: 'uplink-01', side: 120));
    await tester.runAsync(() async => Future<void>.value());
    await settle(tester);
    await secondary(tester, find.byType(SpaceSticker));
    await tester.tap(find.text('Open'));
    await settle(tester);
    expect(find.byKey(const ValueKey('picture-overlay-close')), findsOneWidget);
  });

  testWidgets('a file removed from disk falls back to the incoming thumbnail or outgoing badge', (tester) async {
    final photo = file('gone.png', thumbnail: true);
    store.local[photo.id] = 'assets/gone-incoming.png';
    final outgoing = OutgoingMessage(
      id: 'out',
      text: '',
      at: 0,
      files: [OutgoingFile(path: 'assets/gone-outgoing.png', name: 'gone.png', mime: 'image/png', size: 4)],
    );
    await show(
      tester,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          received([photo]),
          SpaceOutgoing(message: outgoing, maxWidth: 320, ground: ground, ink: ink, onRetry: () {}, onDiscard: () {}),
        ],
      ),
    );
    // Image.file resolves file-system failures outside the binding's fake clock.
    final badge = find.descendant(of: find.byType(SpaceOutgoing), matching: find.byType(FileBadge));
    for (var i = 0; i < 50 && badge.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(badge, findsOneWidget);
    expect(
      tester
          .widgetList<Image>(find.descendant(of: find.byType(SpaceChatFiles), matching: find.byType(Image)))
          .where((w) => w.image is MemoryImage)
          .map((w) => (w.image as MemoryImage).bytes),
      contains(photo.thumb),
    );
    expect(store.pending, isEmpty);
  });
}
