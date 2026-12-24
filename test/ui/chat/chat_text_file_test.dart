// Text, Markdown and code files shown inside a chat (lib/ui/chat/chat_text_file.dart): which files count, reading a long one
// a part at a time, and the preview. test/ui/chat/chat_text_file_actions_test.dart covers failures and the reader.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/ui/chat/chat_text_file.dart';
import 'package:ghost_messaging/ui/common/common.dart' show GhostPage, IconTap;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/spaces/space_chat_files.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:uplink_notes/uplink_notes.dart' show MarkdownView;

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart' show SpaceHarness;

String _hold(String content) {
  final sink = HeldFiles.sink()..add(utf8.encode(content));
  final url = sink.finish('text/markdown');
  addTearDown(() => HeldFiles.release(url));
  return url;
}

class _Files extends Fake implements FilesStore {
  _Files(this.url);
  final String url;
  int reads = 0;

  @override
  bool get browser => true;

  @override
  String? cached(SpaceFile f) => null;

  @override
  Future<String> fetch(VoiceChannel c, SpaceFile f) async {
    reads++;
    return url;
  }
}

class _Network extends Fake implements InboxNetwork {
  int reads = 0;

  @override
  Future<String?> fileOf(int id) async {
    reads++;
    return null;
  }
}

void main() {
  test('recognises Markdown, text and code without taking over other file actions', () {
    expect(ChatTextKind.of('README.MD'), ChatTextKind.markdown);
    expect(ChatTextKind.of('doc', 'text/markdown; charset=UTF-8'), ChatTextKind.markdown);
    expect(ChatTextKind.of('notes.txt'), ChatTextKind.text);
    expect(ChatTextKind.of('data.json'), ChatTextKind.code);
    expect(ChatTextKind.of('script.html'), ChatTextKind.code);
    expect(ChatTextKind.of('contact.vcf', 'text/vcard'), isNull);
    expect(ChatTextKind.of('event', 'text/calendar'), isNull);
    expect(ChatTextKind.of('book.pdf'), isNull);
  });

  test('bounded reads reconstruct every byte of a long UTF-8 line from disk or browser storage', () async {
    final dir = await Directory.systemTemp.createTemp('uplink-text-test');
    addTearDown(() => dir.delete(recursive: true));
    const source = 'Hello 🦊 there! é 🍇.\n\nOne more line.\n';
    final disk = await File('${dir.path}/notes.md').writeAsString(source);
    for (final path in [disk.path, _hold(source)]) {
      int? next = 0;
      var text = '';
      while (next != null) {
        final page = await readChatText(path, start: next, limit: 7, held: path != disk.path);
        text += page.text;
        next = page.next;
      }
      expect(text, source);
    }
    await expectLater(readChatText(_hold('x\x00y'), start: 0, limit: 32, held: true), throwsFormatException);
  });

  testWidgets('a chat attachment shows formatted Markdown, expands on tap and has its own download', (tester) async {
    final sheet = await loadSheet(tester);
    final source = '# Title\n\n**Strong**\n\n${'another line\n' * 20}Last line';
    final files = _Files(_hold(source));
    final file = SpaceFile(
      id: 'attachment',
      name: 'notes.md',
      size: source.length,
      mime: 'text/markdown',
      sha: '',
      key: Uint8List(32),
      prefix: Uint8List(8),
      by: 'maya',
      byName: 'Maya',
      at: 0,
    );
    final message = HangoutMessage(id: 'msg', from: 'maya', name: 'Maya', text: '', at: 0, files: [file]);
    await pumpScreen(
      tester,
      sheet,
      Center(
        child: SpaceChatFiles(
          channel: VoiceChannel.make('Lounge', owner: NetCrypto.hex(NetKeys.generate().public)),
          message: message,
          maxWidth: 242,
          ground: const Color(0xFFFFFFFF),
          ink: const Color(0xFF000000),
          store: files,
        ),
      ),
      AppState(),
    );
    final view = find.byType(MarkdownView);
    final preview = tester.widget<MarkdownView>(view);
    expect(preview.peek, isTrue);
    expect(preview.markdown, startsWith('# Title\n\n**Strong**'));
    expect(preview.markdown, isNot(contains('Last line')));
    final download = find.byWidgetPredicate((w) => w is IconTap && w.label == 'Download');
    expect(download, findsOneWidget);
    if (Platform.isMacOS) {
      String? saved;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ghost_desktop/system'),
        (call) async {
          if (call.method == 'saveFile') saved = call.arguments['name'];
          return null;
        },
      );
      await tester.tap(download);
      await settle(tester);
      expect(saved, 'notes.md');
      expect(tester.widget<MarkdownView>(view).peek, isTrue);
    }
    await tester.tapAt(tester.getCenter(view));
    await settle(tester);
    final full = tester.widget<MarkdownView>(view);
    expect(full.peek, isFalse);
    expect(full.markdown, source);
    expect(download, findsOneWidget);
    expect(files.reads, 1);
  });

  testWidgets('Markdown, text and source previews fit the chat width in light and dark themes', (tester) async {
    final harness = await SpaceHarness.load(tester);
    final samples = {
      'trip.md':
          '## Weekend in Maine\n\nMeet at **the dock** at 9 am.\n\n- Pack a lunch\n- Bring binoculars\n- Check the tide chart\n- Charge the camera',
      'gear.txt': 'Two kayaks, four paddles\nDry bags and life jackets\nSpare batteries',
      'weather.json': '{\n  "temperature": 68,\n  "forecast": "Clear"\n}',
    };
    final page = GhostPage(
      title: 'Attachments',
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          for (final entry in samples.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: ChatTextFile(
                name: entry.key,
                kind: ChatTextKind.of(entry.key)!,
                held: true,
                size: entry.value.length,
                local: _hold(entry.value),
                resolve: () async => null,
              ),
            ),
        ],
      ),
    );
    for (final dark in [false, true]) {
      await harness.shoot(tester, page, 'chat-text', dir: '../build/chat-previews', dark: dark);
      expect(find.byType(MarkdownView), findsOneWidget);
      for (final sample in samples.values.skip(1)) {
        expect(tester.widget<Text>(find.text(sample)).maxLines, 5);
      }
      expect(tester.takeException(), isNull);
    }
    await tester.tap(find.text('weather.json'));
    await settle(tester);
    expect(tester.widget<Text>(find.text(samples['weather.json']!)).maxLines, isNull);
  });

  testWidgets('large or unknown network files wait for a click and stay available after a failed fetch', (
    tester,
  ) async {
    final sheet = await loadSheet(tester);
    final network = _Network();
    await pumpScreen(
      tester,
      sheet,
      Center(
        child: Column(
          children: [
            for (final size in [0, 1024 * 1024])
              InboxMediaView(
                network: network,
                ink: const Color(0xFF000000),
                media: InboxMedia(kind: 'file', fileId: size, name: 'note$size', mime: 'text/markdown', size: size),
              ),
          ],
        ),
      ),
      AppState(),
    );
    expect(find.byType(ChatTextFile), findsNWidgets(2));
    expect(network.reads, 0);
    for (var i = 1; i <= 2; i++) {
      await tester.tap(find.text('note0'));
      await settle(tester);
      expect(network.reads, i);
    }
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
  });
}
