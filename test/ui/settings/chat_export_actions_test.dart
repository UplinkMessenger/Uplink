// Exporting a conversation (lib/ui/settings/export_ui.dart) as Markdown, JSON or an archive. A file that cannot be read is named
// in the export and does not stop the rest.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/settings/export_ui.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../support/chat_saves.dart';
import '../../support/list_harness.dart';

final _agenda = SpaceFile(
  id: 'file-1',
  name: 'agenda.txt',
  size: 6,
  mime: 'text/plain',
  sha: '',
  key: Uint8List(32),
  prefix: Uint8List(8),
  by: 'alice',
  byName: 'Alice',
  at: 11,
);

class _Room extends Fake implements HangoutRoom {
  @override
  String get me => 'tester';
  @override
  VoiceChannel get channel => const VoiceChannel(seed: 'sample', name: 'Study group');
  @override
  List<HangoutMessage> messages = <HangoutMessage>[
    HangoutMessage(id: 'msg-1', from: 'alice', name: 'Alice', text: 'Review this', at: 11, files: [_agenda]),
  ];
}

class _LocalFiles extends Fake implements FilesStore {
  _LocalFiles(this.file);
  final File file;
  final reads = <(VoiceChannel, SpaceFile)>[];
  @override
  Future<String> fetch(VoiceChannel c, SpaceFile f) async {
    reads.add((c, f));
    return file.path;
  }
}

void main() {
  late ChatSaves saves;
  late List<Map<String, Object?>> messages;
  var denied = false;
  final parts = <int>[];
  final requests = <Map>[];
  int part = 90;
  setUp(() {
    saves = ChatSaves()..install();
    requests.clear();
    parts.clear();
    denied = false;
    part += 10;
    messages = [
      {
        'id': 2,
        'kind': 'mms',
        'address': '@lena',
        'date': 1500,
        'body': 'Here is the agenda',
        'edited': true,
        'parts': [
          {'id': part, 'type': 'text/plain', 'name': 'agenda.txt'},
          {'id': part + 1, 'type': 'image/jpeg;other'},
        ],
      },
      {'id': 1, 'kind': 'sms', 'outgoing': true, 'date': 1000, 'body': 'Any news?'},
      {'id': 3, 'kind': 'sms', 'date': 2000, 'body': 'Unexported notice', 'notice': 'key'},
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async {
        if (call.method == 'messages') {
          requests.add(call.arguments as Map);
          if (denied) throw PlatformException(code: 'Access refused');
          return messages;
        }
        if (call.method == 'part') {
          final id = call.arguments['id'] as int;
          parts.add(id);
          if (id == part) return Uint8List.fromList('Agenda'.codeUnits);
        }
        return null;
      },
    );
  });
  Future<void> open(WidgetTester t, {_Room? room}) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      Builder(
        builder: (context) => Center(
          child: GestureDetector(
            onTap: () => room == null
                ? exportTexts(context, 24, 'Notes', [const Person(address: '@lena', name: 'Lena')])
                : exportSpace(context, room),
            child: const Text('Start export'),
          ),
        ),
      ),
      AppState(),
      size: const Size(1000, 1000),
      platform: 'desktop',
    );
    await t.tap(find.text('Start export'));
    await settle(t);
    if (room == null) {
      expect(requests, [
        {'thread': 24, 'limit': exportMost},
      ]);
    }
    expect(parts, isEmpty);
  }

  testWidgets('a device without file export explains the limitation before loading any attachments', (t) async {
    NativeClient.overrideForTest = NativeClient.iphone;
    addTearDown(() => NativeClient.overrideForTest = null);
    await open(t);
    expect(find.text("This device can't save files yet"), findsOneWidget);
    expect(find.text('Markdown'), findsNothing);
    expect(parts, isEmpty);
    await t.pump(const Duration(seconds: 6));
  });

  Future<void> select(WidgetTester t, String choice) async {
    await t.tap(find.text(choice));
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  for (final rejected in [true, false]) {
    testWidgets('Export explains ${rejected ? "denied access" : "no visible messages"} before choosing a format', (
      t,
    ) async {
      denied = rejected;
      messages.removeWhere((m) => m['notice'] == null);
      await open(t);
      expect(
        find.textContaining(rejected ? "The messages couldn't be read" : "There's nothing to export yet"),
        findsOneWidget,
      );
      expect(find.text('Markdown'), findsNothing);
      expect(saves.files, isEmpty);
      await close(t);
    });
  }
  testWidgets('Plain JSON orders the visible messages, describes files and never requests their bytes', (t) async {
    await open(t);
    await select(t, 'JSON');
    await waitForSave(t, find.textContaining(': 2 messages'));
    expect(parts, isEmpty);
    final saved = saves.files.single;
    expect(saved.path, endsWith('.json'));
    final chat = jsonDecode(saved.readAsStringSync()) as Map;
    expect(chat['title'], 'Notes');
    final rows = chat['messages'] as List;
    expect(rows, hasLength(2));
    expect(rows.first['who'], 'You');
    expect(rows.first['text'], 'Any news?');
    expect(rows.last['who'], 'Lena');
    expect(rows.last['edited'], isTrue);
    expect(rows.last['files'], [
      {'name': 'agenda.txt'},
      {'name': 'image/jpeg;other'},
    ]);
    await close(t);
  });
  for (final format in ['Markdown', 'JSON']) {
    testWidgets('$format archive keeps unreadable parts named without discarding available files', (t) async {
      await open(t);
      await select(t, '$format, with pictures and files');
      await waitForSave(t, find.textContaining("1 couldn't be read"));
      expect(parts, [part, part + 1]);
      final archive = ZipDecoder().decodeBytes(saves.files.single.readAsBytesSync());
      expect(archive.files, hasLength(2));
      expect(utf8.decode(archive.findFile('files/agenda.txt')!.content), 'Agenda');
      final ending = format == 'Markdown' ? '.md' : '.json';
      final body = utf8.decode(archive.files.singleWhere((e) => e.name.endsWith(ending)).content);
      expect(body, contains('Here is the agenda'));
      expect(body, contains('files/agenda.txt'));
      expect(body, contains('image/jpeg;other'));
      expect(body, isNot(contains('Unexported notice')));
      await close(t);
    });
  }
  testWidgets('Failure to save is reported after the Markdown is prepared', (t) async {
    saves.reject = true;
    await open(t);
    await select(t, 'Markdown');
    await waitForSave(t, find.textContaining("Couldn't export"));
    expect(saves.files, isEmpty);
    await close(t);
  });
  testWidgets('A space export packs the files on the chosen messages even if the live room list shifts', (t) async {
    final room = _Room();
    final previous = FilesStore.instance;
    final files = _LocalFiles(File('${saves.root.path}/agenda.txt')..writeAsStringSync('Agenda'));
    FilesStore.instance = files;
    addTearDown(() => FilesStore.instance = previous);
    await open(t, room: room);
    expect(files.reads, isEmpty);
    room.messages = [
      ...room.messages,
      const HangoutMessage(id: 'new', from: 'bob', name: 'Bob', text: 'Later arrival', at: 15),
    ];
    await select(t, 'JSON, with pictures and files');
    await waitForSave(t, find.textContaining(': 1 message'));
    expect(files.reads, [(room.channel, _agenda)]);
    final archive = ZipDecoder().decodeBytes(saves.files.single.readAsBytesSync());
    expect(utf8.decode(archive.findFile('files/agenda.txt')!.content), 'Agenda');
    final chat = jsonDecode(utf8.decode(archive.files.singleWhere((e) => e.name.endsWith('.json')).content)) as Map;
    expect(chat['where'], 'a space');
    expect(chat['title'], 'Study group');
    final row = (chat['messages'] as List).single;
    expect(row['text'], 'Review this');
    expect(row['files'], [
      {'name': 'agenda.txt', 'path': 'files/agenda.txt'},
    ]);
    await close(t);
  });
}
