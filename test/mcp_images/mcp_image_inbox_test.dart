// Pictures and stickers made by an image plugin, in the composer of another network's chat. They wait as a draft that
// is deleted when the chat changes and never sent from another account.

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/assistant/mcp_image_panel.dart';
import 'package:http/testing.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../support/list_harness.dart';
import '../support/mcp_images.dart';

class _Temp extends PathProviderPlatform {
  _Temp(this.dir);
  final Directory dir;
  @override
  Future<String> getTemporaryPath() async => dir.path;
}

class _Network extends FakeNetwork {
  _Network()
    : super('telegram', 'Telegram', [InboxChat(network: 'telegram', id: '42', title: 'Notes', date: DateTime(2026, 12, 14))], {});
  String identity = 'one';
  @override
  String get account => identity;
  final uploads = <(String, bool)>[];
  @override
  Future<void> sendFiles(String chatId, List<String> paths, {String caption = '', bool voice = false, bool sticker = false}) async {
    expect(File(paths.single).existsSync(), isTrue);
    uploads.add((chatId, sticker));
  }
}

void main() {
  testWidgets('image plugin drops the previous draft when the destination changes', (t) async {
    ListPhone([]).install();
    final dir = pictureDirectory();
    final room = _Network();
    addTearDown(room.dispose);
    final app = chatWithImagePlugin();
    final sheet = await loadSheet(t);
    Future<void> show(String id) => pumpScreen(
      t,
      sheet,
      Align(
        alignment: Alignment.bottomCenter,
        child: InboxComposer(network: room, chatId: id, title: 'Notes'),
      ),
      app,
    );
    await show('42');
    await t.tap(find.byKey(const ValueKey('composer-plus')));
    await settle(t);
    await t.tap(find.text('Create with Art Room'));
    await finishImage(t, McpImageKind.image);
    expect(dir.listSync(), hasLength(1));
    await show('43');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(dir.listSync(), isEmpty);
    expect(room.uploads, isEmpty);
  });

  testWidgets('a generated sticker remains a draft and cannot follow an account change', (t) async {
    ListPhone([]).install();
    final room = _Network();
    final temp = Directory.systemTemp.createTempSync('mcp-image-draft-test');
    final original = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Temp(temp);
    Inbox.instance = Inbox.of([room]);
    addTearDown(() {
      Inbox.instance = null;
      room.dispose();
      PathProviderPlatform.instance = original;
      temp.deleteSync(recursive: true);
    });
    final app = chatWithImagePlugin();
    await pumpScreen(
      t,
      await loadSheet(t),
      Align(
        alignment: Alignment.bottomCenter,
        child: InboxComposer(network: room, chatId: '42', title: 'Notes'),
      ),
      app,
    );
    await t.tap(find.byKey(const ValueKey('composer-stickers')));
    await settle(t);
    await t.tap(find.text('Create with Art Room'));
    await finishImage(t, McpImageKind.sticker, cancel: true);
    await t.tap(find.byKey(const ValueKey('composer-plus')));
    await settle(t);
    await t.tap(find.text('Create with Art Room'));
    await settle(t);
    final preview = t.element(find.byType(McpImagePanel));
    await t.runAsync(() async {
      Navigator.of(preview).pop(McpImageMedia(McpImageKind.sticker, MockClient.pngResponse().bodyBytes));
    });
    // File creation and writing use the real filesystem outside the frame clock.
    for (var i = 0; i < 50; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 30));
      final files = temp.listSync();
      if (files.isNotEmpty && find.byKey(ValueKey(files.single.path)).evaluate().isNotEmpty) break;
    }
    await settle(t);
    expect(room.uploads, isEmpty);
    final file = temp.listSync().single;
    expect(file.path, contains('ghost-sticker-mcp-sticker-'));
    expect(find.byKey(ValueKey(file.path)), findsOneWidget);
    final send = find.byKey(const ValueKey('composer-send'));
    room.identity = 'two';
    await t.tap(send);
    await settle(t);
    expect(room.uploads, isEmpty);
    expect(file.existsSync(), isTrue);
    room.identity = 'one';
    await t.tap(send);
    await settle(t);
    expect(room.uploads, [('42', true)]);
    await t.runAsync(() async {
      for (var i = 0; i < 50 && file.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(file.existsSync(), isFalse);
    expect(t.takeException(), isNull);
  });
}
