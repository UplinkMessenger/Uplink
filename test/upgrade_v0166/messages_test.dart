import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/scheduled.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/groups.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/standalone/store_files.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import 'disk.dart';

// Simulate a short write at the final atomic replacement, after both
// the new database and the fallback history have been written.
class _NoSpace extends StandaloneFiles {
  _NoSpace(super.dir) : super(keychain: false);
  var writes = 0;
  @override
  Future<void> writeState(String text) => writeStateBytes(utf8.encode(text));
  @override
  Future<void> writeStateBytes(Uint8List record) async {
    writes++;
    await File('$stateFile.new').writeAsBytes(record.sublist(0, record.length ~/ 2), flush: true);
    throw FileSystemException('No space left on device', stateFile, const OSError('No space left on device', 28));
  }
}

// Android owns the group and its messages. Use the exact bytes passed to
// its save method, and its current native record reader and writer.
class _Groups extends Fake implements GroupsPort {
  _Groups(this.seat, this.me, this.file);
  @override
  final AppCore seat;
  @override
  final String me;
  final File file;
  @override
  Future<String?> owed() async => (await Sms.instance.prefs())[core.phoneGroupOwedName()];
  @override
  Future<void> keepOwed(String value) => Sms.instance.setPref(core.phoneGroupOwedName(), value);
  @override
  Future<List<Group>> groups() async {
    final record = core.phoneGroupDraft(await file.readAsString(), me)!;
    return [
      Group.from({
        'id': record.id,
        'v': record.v,
        'thread': 44,
        'name': record.name,
        'gone': record.gone,
        'members': [
          for (final m in record.members) {'id': m.id, 'key': m.key, 'address': m.address, 'me': m.me, 'admin': m.admin},
        ],
      }),
    ];
  }
}

void copyFolder(Directory from, Directory to) {
  to.createSync(recursive: true);
  for (final item in from.listSync(followLinks: false)) {
    final name = item.path.split(Platform.pathSeparator).last;
    final path = '${to.path}/$name';
    if (item is File) {
      item.copySync(path);
    } else if (item is Directory) {
      copyFolder(item, Directory(path));
    } else {
      throw StateError('Unexpected recording entry');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final recording = Directory('test/upgrade_v0166/recording/messages');
  late Directory root, profile;
  late Map expected;
  final attempts = <String>[];
  final mounted = Platform.environment['UPLINK_0166_DISK'];
  final point = Platform.environment['UPLINK_0166_POINT'];
  File file(String name) => File('${profile.path}/$name');

  void selectProfile() {
    profile = Directory('${root.path}/maya');
    expected = jsonDecode(File('${root.path}/observed.json').readAsStringSync()) as Map;
    expect(expected['threads'], hasLength(3));
    expect(expected['contacts'], hasLength(3));
    expect(expected['scheduled'], hasLength(3));
    expect(expected['owed'], hasLength(1));
  }

  setUp(() {
    for (final channel in ['ghost_desktop/system', 'ghost_messaging/sms']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(channel), (_) async => null);
    }
    final calls = Sms.calls, standalone = Sms.standalone, sender = Scheduled.sender;
    if (mounted != null) {
      expect(Platform.isMacOS, isTrue);
      expect(File('$mounted/.upgrade-test').readAsStringSync(), 'v0.16.6');
    } else {
      root = Directory('test/upgrade_v0166').createTempSync('uplink-maya-').absolute;
    }
    addTearDown(() {
      Sms.calls = calls;
      Sms.standalone = standalone;
      Scheduled.sender = sender;
      if (mounted == null) root.deleteSync(recursive: true);
    });
    attempts.clear();
    Scheduled.sender = (m) async {
      attempts.add(m.id);
      return false;
    };
    Sms.standalone = true;
    if (mounted == null) {
      copyFolder(recording, root);
    } else {
      return;
    }
    selectProfile();
  });

  Future<void> close(StandaloneCalls calls) async {
    await calls.chats.close();
    calls.close();
    if (identical(UsernameChats.app, calls.chats)) UsernameChats.app = null;
    await pumpEventQueue(times: 3);
    await calls.chats.seat.end();
  }

  Future<void> check(StandaloneCalls calls) async {
    final chats = calls.chats, seat = chats.seat;
    expect(await calls.invokeMethod<Map>('netIdentity'), expected['identity']);
    final contacts = jsonDecode((await calls.invokeMethod<String>('buddiesKept'))!) as List;
    expect([for (final row in contacts) Buddy.fromJson(row)!.toJson()], expected['contacts']);
    expect(chats.friends.buddyAt('@ben')!.name, 'Ben Díaz');
    expect(chats.friends.buddyAt('@jo'), isNull);
    final got = [
      for (final t in chats.all)
        {
          'id': t.id,
          'address': t.address,
          'pinned': t.pinned,
          'muted': t.muted,
          'archived': t.archived,
          'unread': t.unread,
          'readAt': t.readAt,
          'draft': t.draft,
          'messages': await chats.messages(t.id, 0),
        },
    ];
    expect(got, unorderedEquals(expected['threads'] as List));
    expect(chats.withAddress('@ben')!.unread, isTrue);
    expect(chats.withAddress('@cat')!.last!.state, core.ChatState.failed);
    expect(chats.withAddress('@jo')!.draft, 'Hello Jo');
    expect({
      for (final t in chats.all)
        if (t.readAt > 0) t.address: t.readAt,
    }, expected['marks']);
    final handed = await seat.running.chatsHistory(most: 300);
    expect([
      for (final t in handed)
        {
          'a': t.address,
          'r': [
            for (final row in t.rows) [row.body, row.at, row.out ? 1 : 0, row.mid, row.kept],
          ],
        },
    ], unorderedEquals(expected['history'] as List));

    final prefs = await Sms.instance.prefs();
    final record = jsonDecode(File('${root.path}/profile.json').readAsStringSync()) as Map;
    String digest(String value) => sha256.convert(utf8.encode(value)).toString();
    for (final e in (record['choices'] as Map).entries) {
      expect(digest(prefs[e.key]!), e.value, reason: e.key);
    }
    for (final e in (record['secrets'] as Map).entries) {
      final value = await calls.invokeMethod<String>('secretRead', {'name': e.key});
      expect(digest(value!), e.value, reason: e.key);
    }
    expect(jsonDecode(prefs[Scheduled.storeKey]!), expected['scheduled']);
    expect(jsonDecode(prefs[core.phoneGroupOwedName()]!), expected['owed']);
    final groupFile = File('${root.path}/group.json');
    final groups = Groups(_Groups(seat, expected['identity']['id'] as String, groupFile));
    try {
      await groups.start().timeout(const Duration(seconds: 5));
      final group = groups.all.single;
      expect(group.amAdmin, isTrue);
      expect(group.others.map((m) => m.address), ['@ben', '@cat']);
      expect(jsonDecode(core.phoneGroupSave((await groups.records()).single)), expected['group']);
      final row = jsonDecode(File('${root.path}/group-row.json').readAsStringSync());
      expect(row, {'id': group.id, 'body': expected['owed'].single['t']});
      expect(expected['owed'].single['to'], group.members.last.id);
    } finally {
      await groups.shutdown();
    }
    final app = AppState();
    await app.load();
    seat.keepLater(app);
    final plans = await seat.running.scheduled().first;
    expect(attempts, isEmpty);
    expect(plans.length, 3);
    for (final (i, m) in plans.indexed) {
      final before = expected['scheduled'][i];
      expect(
        [m.id, m.kind, m.target, m.who, m.at, m.text, m.stuck, m.problem],
        [before['id'], before['k'], before['t'], before['w'], before['at'], before['x'], before['n'] == 3, before['p']],
      );
    }
  }

  Future<void> twice() async {
    for (var i = 0; i < 2; i++) {
      final calls = StandaloneCalls(profile, keychain: false);
      Sms.calls = calls;
      try {
        await calls.load();
        await calls.flushed();
        await check(calls);
        await calls.flushed();
      } finally {
        await close(calls);
      }
      expect(jsonDecode(file('standalone.json').readAsStringSync())['history'], 1);
      expect(file('standalone.json.history').lengthSync(), greaterThan(0));
      expect(file('secret-chats.key').lengthSync(), greaterThan(0));
    }
  }

  if (mounted != null) {
    test('the disk image profile opens after interruption', () async {
      if (point == 'retry') {
        final cases = Directory('$mounted/cases');
        for (final copy in cases.listSync(followLinks: false).whereType<Directory>()) {
          root = Directory('${copy.path}/messages');
          selectProfile();
          await twice();
          File('${copy.path}/verified').writeAsStringSync(File('${root.path}/requested').readAsStringSync());
        }
        return;
      }
      root = Directory('$mounted/cases/$point/messages');
      selectProfile();
      expect(File('${root.path}/requested').readAsStringSync(), point);
      final cut = DiskCut(root, point!);
      final before = file('standalone.json').readAsBytesSync();
      await IOOverrides.runWithIOOverrides(() async {
        final calls = StandaloneCalls(profile, keychain: false);
        Sms.calls = calls;
        if (point == 'full-header') {
          await calls.load();
          await expectLater(calls.flushed(), throwsA(isA<FileSystemException>().having((e) => e.osError?.errorCode, 'errno', 28)));
          expect(file('standalone.json').readAsBytesSync(), before);
          await close(calls);
          return;
        }
        await calls.load();
        await calls.flushed();
        cut.reached('finished');
        fail('Worker did not reach $point');
      }, cut);
    }, timeout: const Timeout(Duration(minutes: 4)));
    return;
  }

  test('Maya opens her 0.16.6 conversations and plans twice', twice);

  test('every replacement boundary can resume the same 0.16.6 import', () async {
    final original = Directory('${root.path}/original');
    copyFolder(profile, original);
    final calls = StandaloneCalls(profile, keychain: false);
    Sms.calls = calls;
    try {
      await calls.load();
      await calls.flushed();
    } finally {
      await close(calls);
    }
    final combined = File('${original.path}/standalone.json').readAsBytesSync();
    final database = file('secret-chats.key').readAsBytesSync();
    final history = file('standalone.json.history').readAsBytesSync();
    final header = file('standalone.json').readAsBytesSync();
    const db = 'secret-chats.key', side = 'standalone.json.history', staging = 'standalone.json.new';
    // A file is left before or after each rename. The released combined
    // record remains authoritative until the replacement header is in place.
    final cuts = <Map<String, List<int>>>[
      {'$side.new': combined},
      {side: combined},
      {side: combined, db: database},
      {side: combined, db: database, '$side.new': history.sublist(0, history.length ~/ 2)},
      {side: combined, db: database, '$side.new': history},
      {side: history, db: database},
      {side: history, db: database, staging: header.sublist(0, header.length ~/ 2)},
      {side: history, db: database, staging: header},
      {side: history, db: database, 'standalone.json': header},
    ];
    for (final (index, left) in cuts.indexed) {
      profile = Directory('${root.path}/cut-$index');
      copyFolder(original, profile);
      for (final e in left.entries) {
        file(e.key).writeAsBytesSync(e.value, flush: true);
      }
      await twice();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  if (const String.fromEnvironment('UPLINK_0166_STAGE') == 'send') {
    test('the released reader gets a current message in its fallback history', () async {
      final calls = StandaloneCalls(profile, keychain: false);
      Sms.calls = calls;
      try {
        await calls.load();
        await calls.flushed();
        final kept = await calls.chats.seat.running.chatIn(address: '@ben', body: 'See you by the lake 🛶', at: 1761000000040, fresh: false, mid: 'from-today');
        expect(kept.added, isTrue);
        await calls.chats.keepOldForm(after: Duration.zero);
        await calls.flushed();
      } finally {
        await close(calls);
      }
      final sent = Directory('build/upgrade_v0166/messages')..createSync(recursive: true);
      final maya = Directory('${sent.path}/maya')..createSync(recursive: true);
      for (final name in ['standalone.json', 'standalone.json.history', 'identity.key']) {
        file(name).copySync('${maya.path}/$name');
      }
      File('${root.path}/observed.json').copySync('${sent.path}/observed.json');
    });
  }

  test('a partial history and a blocked history write leave the original usable', () async {
    final old = file('standalone.json').readAsBytesSync();
    final stop = Directory(file('standalone.json.history.new').path)..createSync();
    final calls = StandaloneCalls(profile, keychain: false);
    try {
      await expectLater(calls.load(), throwsA(isA<core.CoreRefusal>()));
    } finally {
      await close(calls);
      stop.deleteSync();
    }
    expect(file('standalone.json').readAsBytesSync(), old);
    file('standalone.json.history.new').writeAsBytesSync(old.sublist(0, old.length ~/ 2));
    await twice();
  });

  test('a full disk at the final replacement leaves the released record intact', () async {
    final before = file('standalone.json').readAsBytesSync();
    final full = _NoSpace(profile);
    final calls = StandaloneCalls.on(full);
    try {
      await calls.load();
      await expectLater(calls.flushed(), throwsA(isA<FileSystemException>().having((e) => e.osError?.errorCode, 'errno', 28)));
      expect(full.writes, greaterThan(0));
      expect(file('standalone.json').readAsBytesSync(), before);
      expect(file('standalone.json.new').lengthSync(), greaterThan(0));
      expect(file('standalone.json.history').lengthSync(), greaterThan(0));
    } finally {
      await close(calls);
    }
    await twice();
  });

  test('one damaged chat database recovers from the saved history', () async {
    await twice();
    file('secret-chats.key').writeAsStringSync('broken' * 700, flush: true);
    await twice();
    expect(profile.listSync().where((f) => f.path.contains('secret-chats.key.unreadable-')), isNotEmpty);
  });

  test('a second device imports the released history and ignores a replay', () async {
    final other = Directory('${root.path}/other');
    final calls = StandaloneCalls(other, keychain: false);
    Sms.calls = calls;
    try {
      await calls.load();
      await calls.invokeMethod<void>('buddiesKeep', {'json': jsonEncode(expected['contacts']), 'quiet': true});
      final running = calls.chats.seat.running;
      for (final entry in expected['history'] as List) {
        final address = entry['a'] as String;
        final rows = <core.PastRow>[
          for (final r in entry['r'] as List) (body: r[0] as String, at: r[1] as int, out: r[2] == 1, mid: r[3] as String, kept: r[4] as int),
        ];
        final read = expected['marks'][address] as int?;
        expect(await running.chatKeepHistory(address: address, rows: rows, readAt: read), rows.length);
        expect(await running.chatKeepHistory(address: address, rows: rows, readAt: read), 0);
      }
      await calls.flushed();
    } finally {
      await close(calls);
    }
    final again = StandaloneCalls(other, keychain: false);
    try {
      await again.load();
      final actual = await again.chats.seat.running.chatsHistory(most: 300);
      expect(
        [
          for (final t in actual)
            [
              t.address,
              for (final r in t.rows) [r.body, r.at, r.out ? 1 : 0, r.mid],
            ],
        ],
        unorderedEquals([
          for (final t in expected['history'] as List) [t['a'], for (final row in t['r'] as List) (row as List).take(4).toList()],
        ]),
      );
      for (final chat in again.chats.all) {
        expect(chat.readAt, expected['marks'][chat.address] ?? 0);
      }
    } finally {
      await close(again);
    }
  });
}
