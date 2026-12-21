import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/file_platform.dart';
import 'package:ghost_messaging/files/received_file.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/media_menu.dart';
import 'package:ghost_messaging/ui/picture_overlay.dart';
import 'package:ghost_messaging/ui/text_attachment.dart';

import 'support/chat_saves.dart';
import 'support/list_harness.dart';

void main() {
  late ChatSaves saves;
  final bytes = File('assets/stickers/mischief/01.png').readAsBytesSync();
  final marked = <String>[];
  setUp(() {
    saves = ChatSaves()..install();
    marked.clear();
    markedForTest = marked.add;
    addTearDown(() => markedForTest = null);
  });
  Future<void> open(WidgetTester t, WidgetBuilder builder) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(child: Builder(builder: builder)),
      AppState(),
      size: const Size(1000, 800),
      platform: 'desktop',
    );
  }

  Future<void> secondary(WidgetTester t, Finder target) async {
    await t.tap(target, buttons: kSecondaryButton);
    await settle(t);
  }

  Future<void> select(WidgetTester t, String choice) async {
    await t.tap(find.text(choice).last);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  const overlay = ValueKey('picture-overlay');
  testWidgets('A failed sticker preview reports missing data without opening a broken overlay', (t) async {
    await open(
      t,
      (context) => stickerTarget(
        context,
        name: 'missing.png',
        bytes: () async => throw StateError('No bytes'),
        child: const Text('Sticker'),
      ),
    );
    await secondary(t, find.text('Sticker'));
    await select(t, 'Open');
    expect(find.text('Preview unavailable'), findsOneWidget);
    expect(find.byKey(overlay), findsNothing);
    await close(t);
  });
  testWidgets('A refused picture save can be retried from the same overlay', (t) async {
    await open(
      t,
      (context) => GestureDetector(
        onTap: () => showPictureOverlay(context, bytes: bytes),
        child: const Text('View'),
      ),
    );
    await select(t, 'View');
    saves.reject = true;
    await secondary(t, find.byKey(overlay));
    await select(t, 'Save image');
    await waitForSave(t, find.text("Couldn't save the picture"));
    expect(saves.files, isEmpty);
    saves.reject = false;
    await secondary(t, find.byKey(overlay));
    await select(t, 'Save image');
    await waitForSave(t, find.textContaining("Saved to"));
    expect(saves.files.single.readAsBytesSync(), bytes);
    await close(t);
  });
  testWidgets('A refused text attachment save reports the problem without losing the cached copy', (t) async {
    const attachment = Attachment(id: 122, type: 'text/plain', name: 'Minutes.txt');
    await open(
      t,
      (_) => TextAttachmentPill(
        attachment: attachment,
        ground: const Color(0xffeeeeee),
        ink: const Color(0xff222222),
        folder: saves.root,
        read: (_) async => Uint8List.fromList('meeting'.codeUnits),
      ),
    );
    saves.reject = true;
    await select(t, 'Minutes.txt');
    await select(t, 'Save');
    await waitForSave(t, find.text("Couldn't save the file"));
    expect(marked, hasLength(1));
    expect(File(marked.single).readAsStringSync(), 'meeting');
    expect(saves.files, isEmpty);
    await close(t);
  });
  for (final fromFile in [false, true]) {
    testWidgets(
      'The picture menu saves the full ${fromFile ? "file" : "image bytes"} and opens More only after closing',
      (t) async {
        final original = File('${saves.root.path}/original.png')..writeAsBytesSync(bytes);
        var more = 0;
        await open(
          t,
          (context) => GestureDetector(
            onTap: () => showPictureOverlay(
              context,
              path: fromFile ? original.path : null,
              bytes: fromFile ? null : bytes,
              title: fromFile ? 'Trip.png' : 'A day outside',
              more: () => more++,
            ),
            child: const Text('View'),
          ),
        );
        await select(t, 'View');
        final picture = t.widget<PictureOverlay>(find.byType(PictureOverlay));
        expect(picture.usagePage, contains('picture'));
        await secondary(t, find.byKey(overlay));
        if (FilePlatform.canCopyPicture) {
          await select(t, 'Copy image');
          await waitForSave(t, find.text('Picture copied'));
          expect(saves.copied.single, bytes);
          await secondary(t, find.byKey(overlay));
        }
        await select(t, 'Save image');
        await waitForSave(t, find.textContaining('Saved to'));
        final saved = saves.files.single;
        expect(saved.path, endsWith(fromFile ? 'Trip.png' : 'Picture.png'));
        expect(saved.readAsBytesSync(), bytes);
        await secondary(t, find.byKey(overlay));
        await select(t, 'More');
        expect(more, 1);
        expect(find.byKey(overlay), findsNothing);
        await close(t);
      },
    );
  }
  for (final thumb in [false, true]) {
    testWidgets('Unavailable pictures retain a working Close command (thumbnail $thumb)', (t) async {
      await open(
        t,
        (context) => GestureDetector(
          onTap: () =>
              showPictureOverlay(context, path: '${saves.root.path}/missing.png', thumb: thumb ? Uint8List(0) : null),
          child: const Text('View'),
        ),
      );
      await select(t, 'View');
      await waitForSave(t, find.text("Can't show this picture here"));
      await secondary(t, find.byKey(overlay));
      await select(t, 'Close');
      expect(find.byKey(overlay), findsNothing);
      await close(t);
    });
  }
  testWidgets('The sticker menu reads on demand and saves the original image under the sticker name', (t) async {
    var reads = 0;
    await open(
      t,
      (context) => stickerTarget(
        context,
        name: 'Sticker.png',
        bytes: () async {
          reads++;
          return bytes;
        },
        child: const Text('Sticker'),
      ),
    );
    await secondary(t, find.text('Sticker'));
    expect(reads, 0);
    if (FilePlatform.canCopyPicture) {
      await select(t, 'Copy image');
      await waitForSave(t, find.text('Picture copied'));
      expect(saves.copied.single, bytes);
      await secondary(t, find.text('Sticker'));
    }
    await select(t, 'Save image');
    await waitForSave(t, find.textContaining('Saved to'));
    expect(saves.files.single.path, endsWith('Sticker.png'));
    expect(saves.files.single.readAsBytesSync(), bytes);
    expect(reads, FilePlatform.canCopyPicture ? 2 : 1);
    await close(t);
  });
  testWidgets('A received document is marked before it is saved and errors leave it unsaved', (t) async {
    final file = File('${saves.root.path}/notes.txt')..writeAsStringSync('Workshop notes');
    var missing = true;
    await open(
      t,
      (context) => GestureDetector(
        onTap: () => mediaMenu(
          context,
          name: 'notes.txt',
          received: true,
          resolve: () async {
            if (missing) throw StateError('Download failed');
            return file.path;
          },
        ),
        child: const Text('Actions'),
      ),
    );
    await select(t, 'Actions');
    await select(t, 'Save file');
    expect(find.text('Could not read this file'), findsOneWidget);
    expect(saves.files, isEmpty);
    missing = false;
    await select(t, 'Actions');
    await select(t, 'Save file');
    await waitForSave(t, find.textContaining('Saved to'));
    expect(saves.files.single.readAsStringSync(), 'Workshop notes');
    expect(marked, [file.path]);
    await close(t);
  });
  for (final source in ['content:original', 'content:gone', 'content:refused', 'local', 'document']) {
    testWidgets('Draft preview handles $source and never removes the attachment without a request', (t) async {
      final path = switch (source) {
        'local' => (File('${saves.root.path}/draft.png')..writeAsBytesSync(bytes)).path,
        'document' => '${saves.root.path}/setup.exe',
        _ => source,
      };
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ghost_messaging/sms'),
        (call) async {
          if (call.method == 'photo') {
            expect(call.arguments['uri'], path);
            if (source == 'content:refused') throw PlatformException(code: 'Denied');
            if (source == 'content:original') return bytes;
          }
          return null;
        },
      );
      var removed = 0;
      await open(t, (context) => draftAttachment(context, path, () => removed++, const Text('Draft')));
      await secondary(t, find.text('Draft'));
      await select(t, 'Preview');
      expect(removed, 0);
      if (source == 'content:gone' || source == 'content:refused') {
        expect(find.text('Preview unavailable'), findsOneWidget);
      } else if (source == 'document') {
        expect(find.textContaining('can run a program'), findsOneWidget);
        await t.tapAt(const Offset(4, 4));
        await settle(t);
      } else {
        final picture = t.widget<PictureOverlay>(find.byType(PictureOverlay));
        if (source == 'local') {
          expect(picture.path, path);
        } else {
          expect(picture.bytes, bytes);
        }
        await t.tap(find.byKey(overlay));
        await settle(t);
      }
      await secondary(t, find.text('Draft'));
      await select(t, 'Remove attachment');
      expect(removed, 1);
      await close(t);
    });
  }
  testWidgets('An unavailable text attachment can be retried and reuses the marked local file', (t) async {
    var reads = 0;
    const attachment = Attachment(id: 642, type: 'application/pdf', name: 'Agenda.pdf');
    final data = Uint8List.fromList('Agenda'.codeUnits);
    await open(
      t,
      (_) => TextAttachmentPill(
        attachment: attachment,
        ground: const Color(0xffeeeeee),
        ink: const Color(0xff222222),
        folder: saves.root,
        read: (id) async {
          expect(id, 642);
          reads++;
          return reads == 1 ? Uint8List(0) : data;
        },
      ),
    );
    await select(t, 'Agenda.pdf');
    await select(t, 'Save');
    await waitForSave(t, find.textContaining('could not be read from the phone'));
    expect(saves.files, isEmpty);
    await select(t, 'Agenda.pdf');
    await select(t, 'Save');
    await waitForSave(t, find.textContaining('Saved to'));
    expect(saves.files.single.readAsBytesSync(), data);
    expect(marked, hasLength(1));
    final cached = await t.runAsync(
      () => textAttachmentFile(
        attachment,
        folder: saves.root,
        read: (_) async {
          reads++;
          return null;
        },
      ),
    );
    expect(cached, marked.single);
    expect(reads, 2);
    await close(t);
  });
}
