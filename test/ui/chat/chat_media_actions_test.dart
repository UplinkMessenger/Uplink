// Opening and saving a chat's pictures, stickers and files, from the full-screen view (lib/ui/chat/picture_overlay.dart) and
// the menus (lib/ui/chat/media_menu.dart). A refused save says so and can be tried again.
import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/file_platform.dart';
import 'package:ghost_messaging/files/received_file.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/chat/chat_text_file.dart';
import 'package:ghost_messaging/ui/chat/media_menu.dart';
import 'package:ghost_messaging/ui/chat/picture_overlay.dart';
import 'package:ghost_messaging/ui/chat/received_file_ui.dart';
import 'package:ghost_messaging/ui/chat/text_attachment.dart';
import 'package:uplink_notes/uplink_notes.dart' show MarkdownView;

import '../../support/chat_saves.dart';
import '../../support/list_harness.dart';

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
  testWidgets('A refused PDF attachment save reports the problem without losing the cached copy', (t) async {
    const attachment = Attachment(id: 122, type: 'application/pdf', name: 'Minutes.pdf');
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
    expect(find.byType(ChatTextFile), findsNothing);
    expect(marked, isEmpty);
    saves.reject = true;
    await select(t, 'Minutes.pdf');
    await select(t, 'Save');
    await waitForSave(t, find.text("Couldn't save the file"));
    expect(marked, hasLength(1));
    expect(File(marked.single).readAsStringSync(), 'meeting');
    expect(saves.files, isEmpty);
    await close(t);
  });

  testWidgets('A plain text attachment previews from the phone and its file menu saves the same copy', (t) async {
    const part = Attachment(id: 123, type: 'text/plain; charset=utf-8', name: '../../Minutes');
    const words = 'Meet at the north gate\nBring a map';
    final reads = <int>[];
    await open(
      t,
      (_) => TextAttachmentPill(
        attachment: part,
        ground: const Color(0xffeeeeee),
        ink: const Color(0xff222222),
        folder: saves.root,
        read: (id) async {
          reads.add(id);
          return Uint8List.fromList(words.codeUnits);
        },
      ),
    );
    await waitForSave(t, find.text(words));
    final card = t.widget<ChatTextFile>(find.byKey(const ValueKey('text-file-123')));
    expect(card.kind, ChatTextKind.text);
    expect(card.onDevice, isTrue);
    expect(card.name, 'Minutes.txt');
    expect(find.textContaining('../'), findsNothing);
    expect(reads, [part.id]);
    expect(saves.files, isEmpty);
    await secondary(t, find.text('Minutes.txt'));
    await select(t, 'Save');
    await waitForSave(t, find.textContaining('Saved to'));
    expect(saves.files.single.uri.pathSegments.last, 'Minutes.txt');
    expect(saves.files.single.readAsStringSync(), words);
    expect(marked, hasLength(1));
    expect(reads, [part.id]);
    await close(t);
  });

  testWidgets('An unnamed Markdown part opens all of the original text from its shortened preview', (t) async {
    final source = '# Schedule\n\n${'Session\n' * 20}Closing remarks';
    var reads = 0;
    await open(
      t,
      (_) => TextAttachmentPill(
        attachment: const Attachment(id: 124, type: 'text/x-markdown; charset=utf-8'),
        ground: const Color(0xffeeeeee),
        ink: const Color(0xff222222),
        folder: saves.root,
        read: (id) async {
          reads++;
          return Uint8List.fromList(source.codeUnits);
        },
      ),
    );
    final view = find.byType(MarkdownView);
    await waitForSave(t, view);
    final preview = t.widget<MarkdownView>(view);
    expect(preview.peek, isTrue);
    expect(preview.markdown, isNot(contains('Closing remarks')));
    await select(t, 'Markdown.md');
    final full = find.byWidgetPredicate((w) => w is MarkdownView && !w.peek);
    await waitForSave(t, full);
    expect(t.widget<MarkdownView>(full).markdown, source);
    expect(reads, 1);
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

  testWidgets('Reveal uses the selected local path without launching the file or resolving a download', (t) async {
    final local = File('${saves.root.path}/clip #2, summer.mp4')..writeAsBytesSync([1, 2, 3]);
    final previous = FilePlatform.run;
    final programs = <(String, List<String>)>[];
    FilePlatform.run = (program, args) async {
      programs.add((program, args));
      return 0;
    };
    addTearDown(() => FilePlatform.run = previous);
    var reads = 0;
    await open(
      t,
      (context) => GestureDetector(
        onTap: () => mediaMenu(
          context,
          name: 'clip.mp4',
          local: local.path,
          resolve: () async {
            reads++;
            return null;
          },
        ),
        child: const Text('Actions'),
      ),
    );
    await select(t, 'Actions');
    await select(t, 'Reveal in folder');
    expect(reads, 0);
    final (program, args) = FilePlatform.revealing(
      local.path,
      windows: Platform.isWindows,
      linux: Platform.isLinux,
    ).first;
    expect(programs.single.$1, program);
    expect(programs.single.$2, args);
    expect(local.readAsBytesSync(), [1, 2, 3]);
    await close(t);
  });

  testWidgets('An evicted attachment reports unavailable and never reaches the save dialog', (t) async {
    var requests = 0;
    await open(
      t,
      (context) => GestureDetector(
        onTap: () => mediaMenu(
          context,
          name: 'notes.txt',
          received: true,
          resolve: () async {
            requests++;
            return null;
          },
        ),
        child: const Text('Actions'),
      ),
    );
    await select(t, 'Actions');
    expect(requests, 0);
    await select(t, 'Save file');
    expect(requests, 1);
    expect(find.text('File unavailable'), findsOneWidget);
    expect(marked, isEmpty);
    expect(saves.files, isEmpty);
    await close(t);
  });

  testWidgets('Downloading from the program warning keeps the received file closed', (t) async {
    final source = File('${saves.root.path}/attachment.exe')..writeAsStringSync('Offline sample');
    final original = FilePlatform.run;
    final launches = <String>[];
    FilePlatform.run = (program, args) async {
      launches.add(program);
      return 0;
    };
    addTearDown(() => FilePlatform.run = original);
    await open(
      t,
      (context) => GestureDetector(
        onTap: () => openReceivedFile(context, source.path, '../sample.exe'),
        child: const Text('Received'),
      ),
    );
    await select(t, 'Received');
    await waitForSave(t, find.textContaining('can run a program'));
    await settle(t);
    expect(marked, [source.path]);
    await select(t, FilePlatform.canShare ? 'Save' : 'Download');
    await waitForSave(t, find.textContaining('Saved to'));
    expect(saves.files.single.path, endsWith('sample.exe'));
    expect(saves.files.single.readAsStringSync(), 'Offline sample');
    expect(launches, isEmpty);
    await close(t);
  });

  test('A browser exports picture and attachment bytes in memory and rejects remote picture sources', () async {
    final previous = Sms.browser;
    Sms.browser = true;
    addTearDown(() => Sms.browser = previous);
    final address = await pictureFile(bytes);
    final image = Uri.parse(address).data!;
    expect(image.mimeType, 'application/octet-stream');
    expect(image.contentAsBytes(), bytes);
    expect((localPictureSource(address)! as NetworkImage).url, address);
    const blob = 'blob:https://app.example.test/in-memory';
    expect((localPictureSource(blob)! as NetworkImage).url, blob);
    expect(localPictureSource('https://app.example.test/external.png'), isNull);
    expect(localPictureSource('/tmp/external.png'), isNull);

    const attachment = Attachment(id: 97, type: 'application/pdf', name: 'Agenda.pdf');
    final agenda = Uint8List.fromList([0, 1, 254, 255]);
    final file = await textAttachmentFile(attachment, read: (id) async {
      expect(id, 97);
      return agenda;
    });
    expect(Uri.parse(file!).data!.contentAsBytes(), agenda);
    expect(await textAttachmentFile(attachment, read: (_) async => Uint8List(0)), isNull);
    expect(await textAttachmentFile(attachment, read: (_) async => null), isNull);
    expect(saves.root.listSync(recursive: true).whereType<File>(), isEmpty);
    expect(marked, isEmpty);
  });
}
