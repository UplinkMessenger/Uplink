import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/net/kept_files.dart' show keptBase;
import 'package:ghost_messaging/voice/hangout.dart';

import '../support/space_store.dart';

/// A space as an earlier version of the app keeps it: a file with what was said, what came since at the end of another
/// beside it, and the rest with the app's choices.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const space = 'abcdef0123456789abcdef0123456789';
  late Directory folder;
  File file(String kind) => File('${folder.path}/spaces/$space.$kind');

  setUp(() {
    folder = Directory.systemTemp.createTempSync('uplink-spaces');
    Directory('${folder.path}/spaces').createSync();
    keptBase = folder.path;
  });
  tearDown(() {
    keptBase = null;
    folder.deleteSync(recursive: true);
  });

  HangoutMessage said(int i) =>
      HangoutMessage(id: 'id$i', from: 'aa', name: 'Ann', text: 'message $i', at: DateTime.now().millisecondsSinceEpoch - 100000 + i);
  Future<List<String>> last(HangoutStore store) async => [for (final it in await store.last(space)) it.text];
  List<Object?> words(String json) => [for (final it in jsonDecode(json) as List) (it as Map)['x']];

  test('what it kept in files is taken in, and all there is given back to it', () async {
    file('json').writeAsStringSync(jsonEncode([said(1).toStored(), said(2).toStored()]));
    file('tail').writeAsStringSync('${jsonEncode(said(3).toStored())}\n');
    final app = AppState(), store = AppHangoutStore(app);
    expect(await last(store), ['message 1', 'message 2', 'message 3']);
    // It went on for a while, and wrote more.
    file('tail').writeAsStringSync('${jsonEncode(said(4).toStored())}\n', mode: FileMode.append);
    expect(await last(store), ['message 1', 'message 2', 'message 3', 'message 4']);
    await store.giveOld(space);
    expect(words(file('json').readAsStringSync()), ['message 1', 'message 2', 'message 3', 'message 4']);
    expect(file('tail').existsSync(), isFalse);
    expect(app.withPrefix('hangout_${space}_m'), isEmpty, reason: 'they are in the file');
    expect(await last(AppHangoutStore(AppState())), ['message 1', 'message 2', 'message 3', 'message 4'], reason: 'on another start');
  });

  test('what it kept with the choices is taken in, and stays there while nothing else was said', () async {
    final app = AppState(), store = AppHangoutStore(app)..keepMessages(space, [said(1), said(2)]);
    expect(await last(store), ['message 1', 'message 2']);
    await store.giveOld(space);
    expect(words(app.choice('hangout_${space}_m', '')), ['message 1', 'message 2']);
    expect(file('json').existsSync(), isFalse);
  });

  test('a file that can\'t be read keeps nobody from the space', () async {
    file('json').writeAsStringSync('nothing of the sort');
    expect(await last(AppHangoutStore(AppState())), isEmpty);
  });
}
