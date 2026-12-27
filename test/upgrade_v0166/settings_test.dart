import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/inbox/helper_start.dart';
import 'package:ghost_messaging/inbox/synced_sign_in.dart';
import 'package:uplink_core/uplink_core.dart' as core;

/// Only the store's private staging file is affected. The device running
/// the tests can have any amount of free space.
final class _Full extends IOOverrides {
  _Full(this.prefix);
  final String prefix;
  int writes = 0;

  @override
  File createFile(String path) {
    final file = super.createFile(path);
    return path.startsWith(prefix) && path.endsWith('.tmp') ? _ShortWrite(file, this) : file;
  }
}

class _ShortWrite extends Fake implements File {
  _ShortWrite(this.file, this.disk);
  final File file;
  final _Full disk;

  @override
  Future<File> create({bool recursive = false, bool exclusive = false}) => file.create(recursive: recursive, exclusive: exclusive);
  @override
  Future<File> writeAsBytes(List<int> bytes, {FileMode mode = FileMode.write, bool flush = false}) async {
    disk.writes++;
    await file.writeAsBytes(bytes.sublist(0, bytes.length ~/ 2), mode: mode, flush: flush);
    throw FileSystemException('write', file.path, const OSError('No space left on device', 28));
  }

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) => file.delete(recursive: recursive);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Map<String, String> choices, secrets;
  File file(String name) => File('${dir.path}/$name');
  Map<String, String> read(String name) => (jsonDecode(file(name).readAsStringSync()) as Map).cast<String, String>();
  DeskStore open() => DeskStore(dir, keychain: false);

  setUp(() {
    final original = Directory('test/upgrade_v0166/recording/settings');
    dir = Directory.systemTemp.createTempSync('uplink-choices-0166');
    for (final f in original.listSync().whereType<File>()) {
      f.copySync(file(f.uri.pathSegments.last).path);
    }
    choices = read('choices.json');
    secrets = read('secrets.json');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'secretRead') return secrets[(call.arguments as Map)['name']];
      if (call.method == 'secretKeep') fail('Replaced a recorded helper key');
      return null;
    });
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> checkSession() async {
    final key = await HelperSeal.keyFor('slack', dir.path);
    expect(key, isNotNull);
    const name = 'sessions.json';
    final session = core.helperSignIn(network: core.LinkedService.slack, file: file(name).readAsBytesSync(), name: name, key: key);
    final signIn = SyncedSignIn.read(jsonDecode(session!))!;
    expect(signIn.each.map((s) => s.cookies), [
      for (final n in ['one', 'two']) {'d': 'test-cookie', 'token': 'test-$n'},
    ]);
    expect(signIn.each.map((s) => s.agent), ['Browser/1', 'Browser/1']);
  }

  test('restart with both generations of settings files and the released sessions', () async {
    final store = open();
    expect(await store.prefs(), choices);
    await checkSession();
    expect(await open().prefs(), choices);
    await store.flushPrefs();
    expect(file('prefs.marks.json').existsSync(), isFalse);
    expect(await open().prefs(), choices);
    await checkSession();
  });

  test('an interrupted first checkpoint resumes before and after each rename or removal', () async {
    final original = file('prefs.json').readAsBytesSync();
    final marks = file('prefs.marks.json').readAsBytesSync();
    final activity = file('prefs.activity.json').readAsBytesSync();
    final store = open();
    expect(await store.prefs(), choices);
    await store.flushPrefs();
    final folded = file('prefs.json').readAsBytesSync();
    expect(folded, isNot(original));
    for (var step = 0; step <= 5; step++) {
      file('prefs.json').writeAsBytesSync(step < 3 ? original : folded);
      if (step < 4) file('prefs.activity.json').writeAsBytesSync(activity);
      if (step < 5) file('prefs.marks.json').writeAsBytesSync(marks);
      // Same process id and a fresh store after a restart. An abandoned
      // temporary is never committed, even if all of it made it to disk.
      final temp = file('prefs.json.$pid.0.tmp');
      if (step < 3) temp.writeAsBytesSync(folded.take([0, folded.length ~/ 2, folded.length][step]).toList());
      final again = open();
      expect(await again.prefs(), choices, reason: 'step $step');
      await again.flushPrefs();
      expect(file('prefs.json').readAsBytesSync(), isNot(original), reason: 'step $step');
      expect(await open().prefs(), choices, reason: 'step $step');
      if (temp.existsSync()) temp.deleteSync();
      for (final name in ['prefs.marks.json', 'prefs.activity.json']) {
        if (file(name).existsSync()) file(name).deleteSync();
      }
    }
  });

  test('a short write at each settings file preserves the previous choices', () async {
    for (final name in ['prefs.marks.json', 'prefs.activity.json', 'prefs.json']) {
      final before = file(name).readAsBytesSync();
      final store = open();
      expect(await store.prefs(), choices);
      final changed = {
        ...choices,
        switch (name) {
          'prefs.marks.json' => 'voice_read',
          'prefs.activity.json' => 'summary_42',
          _ => 'theme',
        }: '3',
      };
      final disk = _Full('${file(name).path}.');
      await expectLater(
        IOOverrides.runWithIOOverrides(() => store.savePrefs(changed), disk),
        throwsA(isA<FileSystemException>().having((e) => e.osError?.errorCode, 'errno', 28)),
      );
      expect(disk.writes, 1);
      expect(file(name).readAsBytesSync(), before);
      expect(await open().prefs(), choices);
      await checkSession();
    }
    final retry = open();
    expect(await retry.prefs(), choices);
    await retry.flushPrefs();
    expect(file('prefs.activity.json').existsSync(), isFalse);
    expect(await open().prefs(), choices);
  });

  test('a damaged staging file and an unfinished helper write leave the last complete files readable', () async {
    file('prefs.json.$pid.0.tmp').writeAsStringSync('{"theme":');
    file('sessions.json.new').writeAsBytesSync([1, 2, 3]);
    for (var i = 0; i < 2; i++) {
      expect(await open().prefs(), choices);
      await checkSession();
    }
    // Put the unreadable snapshot aside without applying or consuming its overlays.
    final saved = file('prefs.json').readAsBytesSync();
    final marks = file('prefs.marks.json').readAsBytesSync();
    final activity = file('prefs.activity.json').readAsBytesSync();
    file('prefs.json').writeAsStringSync('{');
    expect(await open().prefs(), isEmpty);
    expect(file('prefs.json').existsSync(), isFalse);
    final aside = dir.listSync().whereType<File>().singleWhere((f) => f.path.startsWith(file('prefs.json.unreadable-').path));
    expect(aside.readAsStringSync(), '{');
    expect(file('prefs.marks.json').readAsBytesSync(), marks);
    expect(file('prefs.activity.json').readAsBytesSync(), activity);
    await checkSession();
    file('prefs.json').writeAsBytesSync(saved);
    expect(await open().prefs(), choices);
  });
}
