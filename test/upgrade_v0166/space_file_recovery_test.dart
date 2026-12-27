import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/net/kept_files.dart' show keptBase;
import 'package:ghost_messaging/voice/hangout_store.dart';
import 'package:uplink_core/uplink_core.dart' show Turns;

final class _ReadFailure extends IOOverrides {
  _ReadFailure(this.blocked);
  final String blocked;
  @override
  File createFile(String path) => path == blocked ? _Unavailable(path) : super.createFile(path);
}

class _Unavailable extends Fake implements File {
  _Unavailable(this.path);
  @override
  final String path;
  @override
  Future<Uint8List> readAsBytes() async => throw FileSystemException('Temporarily unavailable', path);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const space = 'abcdef0123456789abcdef0123456789';
  late Directory root;
  late AppHangoutStore store;
  File file(String kind) => File('${root.path}/spaces/$space.$kind');
  String row(String id, int at) => jsonEncode({'id': id, 'x': id, 'at': at, 'n': 'Ada', 'f': 'aa'});

  setUp(() async {
    root = Directory.systemTemp.createTempSync('uplink-space-recovery-');
    Directory('${root.path}/spaces').createSync();
    final before = keptBase;
    keptBase = root.path;
    store = AppHangoutStore(AppState());
    addTearDown(() async {
      await store.seat.end();
      keptBase = before;
      root.deleteSync(recursive: true);
    });
    // A conversation is already in this device's database. The files may
    // contain additional messages that have not reached it yet.
    await store.seat.spaces.roomTakeOld(
      space: space,
      file: utf8.encode(' [${row('new', 3)}] '),
      tail: null,
      choices: const [],
    );
    file('json').writeAsStringSync('[${row('first', 1)}]');
    file('tail').writeAsStringSync('${row('second', 2)}\n');
  });

  for (final kind in ['json', 'tail']) {
    test('space keeps both files after its $kind read fails and merges them on retry', () async {
      final whole = file('json').readAsBytesSync(), tail = file('tail').readAsBytesSync();
      await IOOverrides.runWithIOOverrides(() => store.takeOld(space), _ReadFailure(file(kind).path));
      await store.giveOld(space);
      expect(file('json').readAsBytesSync(), whole);
      expect(file('tail').readAsBytesSync(), tail);

      expect((await store.last(space)).map((row) => row.text), ['first', 'second', 'new']);
      await store.giveOld(space);
      expect((jsonDecode(file('json').readAsStringSync()) as List).map((row) => row['x']), ['first', 'second', 'new']);
      expect(file('tail').existsSync(), isFalse);
    });
  }

  test('legacy space appends recover a cut row without losing the next lot', () async {
    final on = jsonEncode({'on': file('json').lengthSync()});
    file('tail').writeAsStringSync('\n$on\n${row('second', 2)}\n{"id":"cut\n$on\n${row('last', 4)}\n');
    await store.takeOld(space);
    const expected = ['first', 'second', 'new', 'last'];
    expect((await store.last(space)).map((row) => row.text), expected);
    await store.giveOld(space);
    expect((jsonDecode(file('json').readAsStringSync()) as List).map((row) => row['x']), expected);
    expect(file('tail').existsSync(), isFalse);
  });

  test('a damaged space snapshot cannot retire its tail', () async {
    file('json').writeAsStringSync('[');
    final tail = file('tail').readAsBytesSync();
    await store.takeOld(space);
    await store.giveOld(space);
    expect(file('json').readAsStringSync(), '[');
    expect(file('tail').readAsBytesSync(), tail);
  });

  test('a space tail left without its snapshot is preserved', () async {
    file('json').deleteSync();
    final tail = file('tail').readAsBytesSync();
    await store.takeOld(space);
    await store.giveOld(space);
    expect(file('json').existsSync(), isFalse);
    expect(file('tail').readAsBytesSync(), tail);
  });
}
