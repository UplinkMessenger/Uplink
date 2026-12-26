import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/review_sync.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/standalone/bookkeeping.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/standalone/store.dart';
import 'package:ghost_messaging/standalone/store_files.dart';

/// What a computer keeps beside its record (lib/standalone/bookkeeping.dart), in both of its stores: only the app's own
/// marks and lists, as durable as they were; a folder that opens however it was left, in this version and in the one
/// before; and the record itself, to the letter what it was.

const _room = '0123456789abcdef0123456789abcdef';

const _marks = [
  'voice_read', 'voice_seen', 'read_out', 'friends_in', 'since_last', 'since_by', 'since_asks', 'since_done',
  'fs_passed', 'relay_host_activity', 'analytics_queue', 'hub_room_at|wss://relay.test/hub|$_room',
  'hangout_${_room}_v', 'hangout_$_room:vs_v', 'hangout_$_room:r_v', 'hangout_$_room:rs_v', 'hangout_$_room:n_v',
  'hangout_$_room:cx_v', 'hangout_$_room:t_v',
];

const _lists = [
  'fs_seen', 'seen_env_20261221', 'seen_env_tail', 'seen_env_tail_fs', 'summary_42', 'map_summaries_a',
  'tldr_summaries_a', 'tldr_week_a', 'summary_outbox_a', 'summary_inbox_a',
];

const _others = [
  'theme', 'acct_address', 'circles', 'voice_channels', 'summary_mode',
  // Words not sent yet, and who may be let in where.
  'friends_out', 'copies_out', 'read_waiting', 'claude_dm', 'codex_dm', 'circles_joins', 'circles_last_join',
  // That everything is to be asked for anew; the days the lists of what was seen are of, and that a long one is to go
  // into the record; whose sealed packets are known.
  'since_again', 'since_reset', 'seen_env', 'seen_whole', 'fs_peers', 'fs_old',
  'circles_seen', 'hangout_${_room}_m', 'hangout_${_room}_r', 'hangout_${_room}_about', 'hangout_${_room}_pin',
  'hangout_$_room:d_v', 'hangout_$_room:u_v', 'hangout_$_room:o_v', 'hangout_$_room:s_v', 'hangout_$_room:i_v',
  'hangout_$_room:p_v', 'hangout_$_room:w_v',
];

/// The files the version before wipes from a computer of its own (lib/standalone/store_files.dart as it was).
final _wipedBefore = RegExp(r'^(standalone\.json(\.history(\.new)?|\.new|\.unreadable-[0-9]+)?|identity\.key(\.new)?|secret-names\.json|secret-[a-z0-9_]+\.key(\.new)?)(\.[0-9]+\.[0-9]+\.[0-9a-f]{16}\.tmp)?$');

/// Everything but the app's bookkeeping: what a version from before must find as it was left.
Map<String, String> _ofPerson(Map prefs) => {
  for (final MapEntry(:key, :value) in prefs.entries)
    if (!Bookkeeping.mark('$key') && !Bookkeeping.activity('$key')) '$key': '$value',
};

/// A browser's store, as far as this goes: the record alone, in memory, which can be told to fail.
class _Page implements StandaloneStore {
  final states = <String>[];
  bool full = false;

  @override
  Future<void> open() async {}
  @override
  Future<String?> readState() async => states.lastOrNull;
  @override
  Future<void> writeState(String text) async => full ? throw StateError('no room') : states.add(text);
  @override
  Future<String?> readIdentity() async => '1' * 64;
  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() {
    for (final c in ['ghost_desktop/system', 'ghost_messaging/sms']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(c), (_) async => null);
    }
    dir = Directory.systemTemp.createTempSync('bookkeeping-');
    DeskStore.written.clear();
    StandaloneFiles.written.clear();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  File file(String name) => File('${dir.path}/$name');
  List<String> names() => [for (final f in dir.listSync().whereType<File>()) f.uri.pathSegments.last]..sort();
  int mode(String name) => file(name).statSync().mode & 0x1ff;

  /// Everything in the folder, and the folder as [files] says.
  Map<String, List<int>> held() => {for (final name in names()) name: file(name).readAsBytesSync()};
  void put(Map<String, List<int>> files) {
    for (final name in names()) {
      file(name).deleteSync();
    }
    files.forEach((name, bytes) => file(name).writeAsBytesSync(bytes));
  }

  /// Each way a stop can leave the folder during the save that took it from [a] to [b], putting its files in place, or
  /// deleting them, in this [order]: a file cut short beside the one it is to replace, then one after another in place.
  Iterable<Map<String, List<int>>> stops(Map<String, List<int>> a, Map<String, List<int>> b, List<String> order) sync* {
    final now = Map.of(a);
    for (final name in order) {
      final next = b[name];
      if (next == null) {
        now.remove(name);
      } else {
        yield {...now, '$name.new': next.sublist(0, next.length ~/ 2)};
        now[name] = next;
      }
      yield Map.of(now);
    }
    expect(now, b, reason: 'every file the save touched');
  }

  /// What a file beside a record can be that is of no use: [base] is the record's own revision.
  List<List<int>> useless(String base) => [
    const [],
    utf8.encode('{"base":"$base","changes":{"voice_read":"{'),
    utf8.encode('{"base":"another","changes":{"voice_read":"x","fs_seen":"x"}}'),
    utf8.encode('[]'),
    utf8.encode('{"base":"$base"}'),
    utf8.encode('{"base":"$base","changes":{"theme":"x","friends_out":"x"}}'),
    const [0x7b, 0xff, 0xfe, 0x7d],
  ];

  group('which choices are bookkeeping', () {
    test('each is a mark, a list, or of the record alone', () {
      for (final key in _marks) {
        expect((Bookkeeping.mark(key), Bookkeeping.activity(key)), (true, false), reason: key);
      }
      for (final key in _lists) {
        expect((Bookkeeping.mark(key), Bookkeeping.activity(key)), (false, true), reason: key);
      }
      for (final key in _others) {
        expect((Bookkeeping.mark(key), Bookkeeping.activity(key)), (false, false), reason: key);
      }
    });

    test('a mark that says less than the record does goes into it', () {
      Map<String, Map<String, String>>? beside(String key, String was, String now) =>
          Bookkeeping.beside(base: {'theme': 'dark', key: was}, kept: {'theme': 'dark', key: was}, now: {'theme': 'dark', key: now});
      void kept(String key, String was, String now) => expect(beside(key, was, now), {'marks': {key: now}}, reason: '$key $was > $now');
      void whole(String key, String was, String now) => expect(beside(key, was, now), isNull, reason: '$key $was > $now');
      for (final key in ['since_last', 'hub_room_at|wss://relay.test/hub|$_room']) {
        kept(key, '', '50');
        kept(key, '50', '60');
        whole(key, '50', '49');
        whole(key, '50', '');
      }
      // The names of what is held, the newest last: more of them, and the oldest let go.
      kept('friends_in', '', 'aa');
      kept('friends_in', 'aa,bb,cc', 'aa,bb,cc,dd');
      kept('friends_in', 'aa,bb,cc', 'cc,dd,ee');
      // One that was not kept after all.
      whole('friends_in', 'aa,bb,cc', 'aa,cc');
      whole('friends_in', 'aa,bb,cc', 'aa,bb');
      whole('friends_in', 'aa,bb,cc', 'xx,yy');
      whole('friends_in', 'xaa,bb', 'aa,bb');
      whole('friends_in', 'aa', '');
      // Asked with the files as they were, so that a mark told and taken back is no longer in them.
      expect(Bookkeeping.beside(base: {'read_out': ''}, kept: {'read_out': 'x'}, now: {'read_out': ''}), {'marks': <String, String>{}});
      expect(Bookkeeping.beside(base: {'read_out': ''}, kept: {'read_out': 'x'}, now: {'read_out': 'x'}), isEmpty);
      expect(Bookkeeping.beside(base: {'theme': 'dark'}, kept: {'theme': 'dark', 'read_out': 'x'}, now: {'theme': 'dark'}), isNull, reason: 'a choice is gone');
    });
  });

  group('a computer paired with a phone', () {
    DeskStore desk() => DeskStore(dir, keychain: false);

    /// What the version before the marks' file reads here (lib/desktop/store.dart as it was): it does not start on a
    /// name it doesn't know in the lists' file.
    Map<String, String> before() {
      final prefs = (jsonDecode(file('prefs.json').readAsStringSync()) as Map).cast<String, String>();
      final revision = prefs.remove('__uplink_activity_base_v1');
      if (revision == null || !file('prefs.activity.json').existsSync()) return prefs;
      final patch = jsonDecode(file('prefs.activity.json').readAsStringSync()) as Map;
      final known = RegExp(r'^(fs_seen$|seen_env_|map_summaries_|tldr_summaries_|tldr_week_|summary_outbox_|summary_inbox_|summary_[0-9]+$)');
      expect((patch['changes'] as Map).keys, everyElement(matches(known)));
      return patch['base'] == revision ? {...prefs, ...(patch['changes'] as Map).cast<String, String>()} : prefs;
    }

    /// A store with [values] in its snapshot.
    Future<(DeskStore, Map<String, String>)> started([Map<String, String> more = const {}]) async {
      final store = desk(), values = {'theme': 'dark', 'cold': 'q' * 20000, 'voice_read': '{}', 'fs_seen': '[]', ...more};
      await store.savePrefs(values);
      DeskStore.written.clear();
      return (store, values);
    }

    /// Nothing can be written as [name] until what this gives is called, as on a full disk.
    void Function() full(String name) {
      final blocks = [for (var i = 0; i < 40; i++) Directory('${dir.path}/$name.$pid.$i.tmp')..createSync()];
      return () {
        for (final b in blocks) {
          b.deleteSync();
        }
      };
    }

    test('marks and lists are kept beside the snapshot, the marks first, as private as it is, and read back', () async {
      final (store, values) = await started();
      final snapshot = file('prefs.json').readAsStringSync();
      final was = Map.of(values), a = held();
      values.addAll({'voice_read': '{"a":1}', 'fs_seen': '["x"]', 'hub_room_at|r|a': '10'});
      await store.savePrefs(values);
      expect(DeskStore.written.keys, ['prefs.marks.json', 'prefs.activity.json']);
      expect(file('prefs.json').readAsStringSync(), snapshot);
      expect(await desk().prefs(), values);
      expect(mode('prefs.marks.json'), mode('prefs.json'));
      expect(dir.statSync().mode & 0x1ff, 0x1c0, reason: 'the folder is closed to every other account');

      // Stopped in the middle of that: as before it, or with the marks and not the lists.
      final marked = {...values, 'fs_seen': '[]'};
      final found = <Map<String, String>>[];
      for (final files in stops(a, held(), const ['prefs.marks.json', 'prefs.activity.json'])) {
        put(files);
        found.add(await desk().prefs());
      }
      expect(found, [was, marked, marked, values]);
    });

    test('the version before finds every setting, and what it keeps on that snapshot takes no mark away', () async {
      final (store, values) = await started({'friends_out': '[1]'});
      await store.savePrefs(values..addAll({'voice_read': '{"a":1}', 'fs_seen': '["x"]'}));
      expect(before(), {...values, 'voice_read': '{}'});
      // It keeps a list of its own beside the same snapshot.
      final patch = jsonDecode(file('prefs.activity.json').readAsStringSync()) as Map;
      patch['changes'] = {'fs_seen': '["x","y"]', 'summary_42': 'made there'};
      file('prefs.activity.json').writeAsStringSync(jsonEncode(patch));
      expect(await desk().prefs(), {...values, 'fs_seen': '["x","y"]', 'summary_42': 'made there'});
    });

    test('marks that can\'t be read, or go with another snapshot, are passed over', () async {
      final (store, values) = await started();
      await store.savePrefs(values..['voice_read'] = '{"a":1}');
      final revision = (jsonDecode(file('prefs.json').readAsStringSync()) as Map)['__uplink_activity_base_v1'] as String;
      for (final bytes in [...useless(revision), null]) {
        bytes == null ? file('prefs.marks.json').deleteSync() : file('prefs.marks.json').writeAsBytesSync(bytes);
        final again = desk();
        final found = await again.prefs();
        expect(found, {...values, 'voice_read': '{}'}, reason: '$bytes');
        found['read_out'] = '{"s:a":2}';
        await again.savePrefs(found);
        expect(await desk().prefs(), found);
      }
    });

    test('a setting goes into the snapshot with all that was beside it, and nothing of before is read again', () async {
      final (store, values) = await started();
      await store.savePrefs(values..addAll({'voice_read': '{"a":1}', 'fs_seen': '["x"]'}));
      final was = Map.of(values), a = held();
      await store.savePrefs(values..['theme'] = 'light');
      expect(names(), ['prefs.json']);
      expect(before(), values);
      final found = <Map<String, String>>[];
      for (final files in stops(a, held(), const ['prefs.json', 'prefs.activity.json', 'prefs.marks.json'])) {
        put(files);
        found.add(await desk().prefs());
      }
      expect(found, [was, values, values, values], reason: 'from the moment the snapshot is in place, no older mark or list counts');
    });

    test('quitting leaves the marks in the snapshot, as it always was', () async {
      final store = desk();
      final values = {'theme': 'dark', 'cold': 'q' * 20000, 'voice_read': '{}'};
      await store.savePrefs(values);
      await store.savePrefs(values..['voice_read'] = '{"a":1}');
      expect(names(), ['prefs.json', 'prefs.marks.json']);
      await store.flushPrefs();
      expect(names(), ['prefs.json']);
      expect(file('prefs.json').readAsStringSync(), jsonEncode(values));
      // Asked again, and with one more that waits.
      await store.flushPrefs();
      unawaited(store.savePrefs(values..['voice_read'] = '{"a":2}'));
      await store.flushPrefs();
      expect(file('prefs.json').readAsStringSync(), jsonEncode(values));
      // With a list, the snapshot says its revision, as it did, and the next start keeps its marks beside it at once.
      await store.savePrefs(values..['fs_seen'] = '[]');
      await store.savePrefs(values..['voice_read'] = '{"a":3}');
      await store.flushPrefs();
      expect(before(), values);
      final again = desk();
      DeskStore.written.clear();
      await again.savePrefs((await again.prefs())..['voice_read'] = '{"a":4}');
      expect(DeskStore.written.keys, ['prefs.marks.json']);
    });

    test('on a full disk what was kept stands, and the first save after keeps everything', () async {
      final (store, values) = await started();
      for (final (blocked, n) in [('prefs.marks.json', 1), ('prefs.activity.json', 2), ('prefs.json', 3)]) {
        final was = Map.of(values);
        final empty = full(blocked);
        values.addAll({'voice_read': '{"a":$n}', 'fs_seen': '["$n"]', if (n == 3) 'theme': 'light'});
        await expectLater(store.savePrefs(values), throwsA(isA<FileSystemException>()));
        expect(await desk().prefs(), n == 2 ? {...was, 'voice_read': '{"a":2}'} : was, reason: blocked);
        empty();
        await store.savePrefs(values);
        expect(await desk().prefs(), values, reason: blocked);
        expect(before(), values, reason: 'in the snapshot itself: $blocked');
      }
    });

    test('marks a quarter as long as the snapshot go into it', () async {
      final (store, values) = await started();
      await store.savePrefs(values..['voice_read'] = 'r' * 4000);
      expect(DeskStore.written.keys, ['prefs.marks.json']);
      await store.savePrefs(values..['voice_read'] = 'r' * 8000);
      expect(DeskStore.written.keys, ['prefs.marks.json', 'prefs.json']);
      expect(names(), ['prefs.json']);
      expect(await desk().prefs(), values);
    });

    test('whatever changes, in whatever order, both versions find it', () async {
      final random = Random(6);
      final (store, values) = await started();
      for (var i = 0; i < 25; i++) {
        final among = [_marks, _marks, _lists, _others][random.nextInt(4)];
        for (var k = 0; k <= random.nextInt(3); k++) {
          final key = among[random.nextInt(among.length)];
          random.nextInt(8) == 0 ? values.remove(key) : values[key] = '${random.nextInt(100)}';
        }
        await store.savePrefs(values);
        expect(await desk().prefs(), values, reason: 'step $i');
        expect(_ofPerson(before()), _ofPerson(values), reason: 'step $i');
      }
    });
  });

  group('a computer of its own', () {
    const marksFile = 'secret-record_marks.key', listsFile = 'secret-record_activity.key', draftsFile = 'secret-record_drafts.key';

    Future<StandaloneCalls> open() async {
      final calls = StandaloneCalls(dir, keychain: false);
      await calls.load();
      return calls;
    }

    Future<void> choose(StandaloneCalls calls, Map<String, String> values) async {
      for (final e in values.entries) {
        await calls.invokeMethod<void>('setPref', {'key': e.key, 'value': e.value});
      }
      await calls.flushed();
    }

    Future<Map<String, String>> prefs(StandaloneCalls calls) async => (await calls.invokeMethod<Map>('prefs'))!.cast<String, String>();

    /// All a device holds: its choices, its friends, its conversations.
    Future<Object> all(StandaloneCalls calls) async => [await prefs(calls), await calls.invokeMethod<String>('buddiesKept'), jsonEncode(calls.chats.toJson())];

    Map<String, Object?> record() => (jsonDecode(file('standalone.json').readAsStringSync()) as Map).cast<String, Object?>();

    /// One with a friend's words and [more] in its record, which has said its revision.
    Future<StandaloneCalls> started([Map<String, String> more = const {}]) async {
      final calls = await open();
      calls.chats.textIn('@bee', 'hello', 1000);
      await choose(calls, {'theme': 'dark', 'cold': 'q' * 20000, 'voice_read': '{}', 'fs_seen': '[]', ...more});
      expect(record().keys, ['prefs', 'buddies', 'next', 'threads'], reason: 'as it always was, until something is to be kept beside it');
      await choose(calls, {'voice_read': '{"a":0}'});
      expect(record()['rev'], isA<String>());
      StandaloneFiles.written.clear();
      return calls;
    }

    test('marks and lists are kept beside the record, the marks first, as private as it is, and read back', () async {
      final calls = await started();
      final was = await all(calls), a = held();
      await choose(calls, {'voice_read': '{"a":1}', 'fs_seen': '["x"]', 'hub_room_at|r|a': '10'});
      expect(StandaloneFiles.written.keys, [marksFile, listsFile]);
      final now = await all(calls), b = held();
      expect(b['standalone.json'], a['standalone.json']);
      expect(mode(marksFile), mode('standalone.json'));

      final marked = [{...await prefs(calls), 'fs_seen': '[]'}, ...(now as List).skip(1)];
      final found = <Object>[];
      for (final files in stops(a, b, const [marksFile, listsFile])) {
        put(files);
        found.add(await all(await open()));
      }
      expect(found, [was, marked, marked, now]);
    });

    test('no mark and no list, moved alone, writes the record; anything else does', () async {
      final calls = await started({for (final key in [..._marks, ..._lists]) key: ''});
      for (final key in [..._marks, ..._lists]) {
        await choose(calls, {key: '1'});
      }
      expect(StandaloneFiles.written.keys, unorderedEquals([marksFile, listsFile]));
      expect(await all(await open()), await all(calls));
      for (final key in _others) {
        StandaloneFiles.written.clear();
        await choose(calls, {key: '1'});
        expect(StandaloneFiles.written.keys, ['standalone.json'], reason: key);
      }
      // Said again as it is, nothing is written at all.
      StandaloneFiles.written.clear();
      await choose(calls, {'theme': '1', 'voice_read': '1', 'fs_seen': '1'});
      expect(StandaloneFiles.written, isEmpty);
    });

    test('the version before finds every setting, friend and message, and what it writes is what counts after', () async {
      final calls = await started({'friends_out': '[1]'});
      final bees = jsonEncode([{'u': 'bee', 'i': 'b' * 32, 'k': 'x', 'n': 'Bee', 'b': '', 's': 'yes', 'a': 0}]);
      await calls.invokeMethod<void>('buddiesKeep', {'json': bees});
      await calls.flushed();
      await choose(calls, {'voice_read': '{"a":1}', 'fs_seen': '["x"]'});
      expect(names(), containsAll([marksFile, listsFile]));

      final old = record();
      expect(old['prefs'], {...await prefs(calls), 'voice_read': '{"a":0}', 'fs_seen': '[]'});
      expect(old['buddies'], bees);
      final chats = UsernameChats(save: () {}, buddies: () => const [])..load(old);
      expect([for (final row in chats.threads.values.single.rows) row.body], ['hello']);
      // It goes on from there: the record is its own then, and says no revision.
      chats.textIn('@bee', 'written there', 2000);
      final theirs = {...(old['prefs'] as Map).cast<String, String>(), 'theme': 'light'};
      file('standalone.json').writeAsStringSync(jsonEncode({'prefs': theirs, 'buddies': bees, ...chats.toJson()}));
      final again = await open();
      expect(await prefs(again), theirs);
      expect([for (final row in again.chats.threads.values.single.rows) row.body], ['hello', 'written there']);
      await choose(again, {'voice_read': '{"a":2}'});
      expect(await all(await open()), await all(again));
    });

    test('what is beside the record and can\'t be read, or goes with another, is passed over', () async {
      final calls = await started();
      final revision = record()['rev'] as String, alone = await prefs(calls);
      for (final bytes in [...useless(revision), null]) {
        for (final name in [marksFile, listsFile]) {
          if (bytes != null) file(name).writeAsBytesSync(bytes);
          if (bytes == null && file(name).existsSync()) file(name).deleteSync();
        }
        final again = await open();
        expect(await prefs(again), alone, reason: '$bytes');
        await choose(again, {'read_out': '{"s:a":2}', 'fs_seen': '["y"]'});
        expect(record()['rev'], revision, reason: 'beside it still');
        expect(await all(await open()), await all(again));
      }
      // Nor is it anyone's once the record itself makes no sense.
      final record_ = file('standalone.json').readAsBytesSync();
      file('standalone.json').writeAsBytesSync(record_.sublist(0, record_.length ~/ 2));
      final anew = await open();
      expect(await prefs(anew), isEmpty);
      await choose(anew, {'theme': 'light'});
      expect(names(), isNot(contains(marksFile)));
      expect(await prefs(await open()), {'theme': 'light'});
    });

    test('a setting, a friend or a message goes into the record with all that was beside it', () async {
      final calls = await started();
      final changes = <String, FutureOr<void> Function()>{
        'a setting': () => choose(calls, {'theme': 'light'}),
        'a friend': () => calls.invokeMethod<void>('buddiesKeep', {'json': '[{"u":"cee"}]'}),
        'a message': () => calls.chats.textIn('@bee', 'again', 2000),
      };
      var n = 0;
      for (final MapEntry(key: what, value: change) in changes.entries) {
        await choose(calls, {'voice_read': '{"a":${++n}}', 'fs_seen': '["$n"]'});
        expect(names(), containsAll([marksFile, listsFile]), reason: what);
        final was = await all(calls), a = held();
        await change();
        await calls.flushed();
        final now = await all(calls);
        expect(names(), isNot(anyOf(contains(marksFile), contains(listsFile))), reason: what);
        expect(record()['prefs'], await prefs(calls), reason: what);
        final b = held(), found = <Object>[];
        for (final files in stops(a, b, const ['standalone.json', marksFile, listsFile])) {
          put(files);
          found.add(await all(await open()));
        }
        expect(found, [was, now, now, now], reason: '$what: from the moment the record is in place, no older mark or list counts');
      }
    });

    test('what is half written is kept beside the record, a few hundred bytes for sixty letters', () async {
      final calls = await started();
      final bee = calls.chats.threadWith('@bee').id, cee = calls.chats.threadWith('@cee').id;
      Future<void> type(int thread, String text) async {
        await calls.invokeMethod<void>('setDraft', {'thread': thread, 'text': text});
        await calls.flushed();
      }

      Future<List<String?>> drafts() async {
        final again = await open();
        return [again.chats.draft(bee), again.chats.draft(cee)];
      }

      // Into the record with what else changes, and so for the version before.
      await type(bee, 'half');
      await choose(calls, {'theme': 'light'});
      expect(names(), isNot(contains(draftsFile)));
      final was = file('standalone.json').readAsBytesSync();
      expect(jsonEncode(record()['threads']), contains('"d":"half"'));

      StandaloneFiles.written.clear();
      final words = 'x' * 60;
      for (var n = 1; n <= words.length; n++) {
        await type(cee, words.substring(0, n));
      }
      expect(StandaloneFiles.written.keys, [draftsFile]);
      expect(StandaloneFiles.written[draftsFile]!.bytes, lessThan(60 * 200));
      expect(file('standalone.json').readAsBytesSync(), was);
      expect(mode(draftsFile), mode('standalone.json'));
      expect(await drafts(), ['half', words]);

      // One emptied stays empty, and the next start goes on with both.
      await type(bee, '');
      expect(await drafts(), [null, words]);
      final next = await open();
      next.chats.setDraft(cee, 'other words');
      await next.flushed();
      expect(await drafts(), [null, 'other words']);
      await next.invokeMethod<void>('setPref', {'key': 'theme', 'value': 'dark'});
      await next.flushed();
      expect(names(), isNot(contains(draftsFile)));
      expect(await drafts(), [null, 'other words']);

      // Sent, it is nothing half written any more.
      next.chats.setDraft(cee, 'sent now');
      await next.flushed();
      next.chats.textOut('@cee', 'sent now', at: 3000);
      await next.flushed();
      expect(await drafts(), [null, null]);
    });

    test('where it can\'t be written what was kept stands, it is said so, and the first save after keeps everything', () async {
      final calls = await started();
      var n = 0;
      for (final blocked in ['$marksFile.new', '$listsFile.new', 'standalone.json.new', '']) {
        final was = await all(calls);
        // A folder in the way of the file it is written as first; or nothing can be made here at all.
        final block = Directory('${dir.path}/$blocked');
        blocked.isEmpty ? Process.runSync('chmod', ['500', dir.path]) : block.createSync();
        final failing = choose(calls, {'voice_read': '{"a":${++n}}', 'fs_seen': '["$n"]', if (blocked.startsWith('standalone')) 'theme': '$n'});
        await expectLater(failing, throwsA(isA<FileSystemException>()), reason: blocked);
        expect(await all(await open()), blocked.startsWith(listsFile) ? [{...(was as List).first as Map, 'voice_read': '{"a":$n}'}, ...was.skip(1)] : was, reason: blocked);
        blocked.isEmpty ? Process.runSync('chmod', ['700', dir.path]) : block.deleteSync();
        await choose(calls, {'voice_seen': '$n'});
        expect(await all(await open()), await all(calls), reason: blocked);
        expect(record()['prefs'], await prefs(calls), reason: 'in the record itself: $blocked');
      }
      // A folder where the marks themselves should be.
      Directory('${dir.path}/$marksFile').createSync();
      await expectLater(choose(calls, {'voice_read': '{"a":9}'}), throwsA(isA<FileSystemException>()));
      await choose(calls, {'voice_read': '{"a":10}'});
      expect(await all(await open()), await all(calls));
    });

    test('everything of the person\'s deleted takes them too, in the version before as in this one', () async {
      final calls = await started();
      await choose(calls, {'voice_read': '{"${'5e' * 32}":1}', 'fs_seen': '["x"]'});
      // A write cut short.
      file('$marksFile.new').writeAsStringSync('{"base');
      file('$listsFile.new').writeAsStringSync('{"base');
      expect(names(), containsAll([marksFile, listsFile]));
      expect(names(), everyElement(matches(_wipedBefore)));
      await calls.invokeMethod<void>('wipeHere', {'note': 'removed'});
      expect(names(), ['standalone.json']);
      await choose(calls, {'voice_read': '{"a":2}'});
      expect(names(), ['standalone.json']);
      expect(await prefs(await open()), {StandaloneCalls.noteKey: 'removed'});
    });

    test('marks a quarter as long as the record go into it', () async {
      final calls = await started();
      await choose(calls, {'voice_read': 'r' * 4000});
      expect(StandaloneFiles.written.keys, [marksFile]);
      await choose(calls, {'voice_read': 'r' * 8000});
      expect(StandaloneFiles.written.keys, [marksFile, 'standalone.json']);
      expect(await all(await open()), await all(calls));
    });

    test('writes asked for at once land in order, and nothing half written is left', () async {
      final calls = await started({'cold': 'q' * 400000});
      for (var i = 0; i < 3; i++) {
        unawaited(calls.invokeMethod<void>('setPref', {'key': 'theme', 'value': 'theme $i'}));
        await Future<void>.delayed(Duration.zero);
        calls.chats.textIn('@bee', 'line $i', 2000 + i);
        unawaited(calls.invokeMethod<void>('setPref', {'key': 'voice_read', 'value': '{"a":$i}'}));
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await calls.flushed();
      expect(names().where((name) => name.endsWith('.new')), isEmpty);
      final again = await open();
      expect(await all(again), await all(calls));
      expect((await prefs(again))['theme'], 'theme 2');
      expect([for (final row in again.chats.threads.values.single.rows) row.body], ['hello', 'line 0', 'line 1', 'line 2']);
    });

    test('whatever changes, in whatever order, and whatever fails, both versions find it', () async {
      final random = Random(6), calls = await started();
      for (var i = 0; i < 200; i++) {
        Directory? block;
        if (random.nextInt(10) == 0) block = Directory('${dir.path}/${['$marksFile.new', '$listsFile.new', '$draftsFile.new', 'standalone.json.new'][random.nextInt(4)]}')..createSync();
        for (var k = 0; k <= random.nextInt(3); k++) {
          switch (random.nextInt(8)) {
            case 0:
              calls.chats.textIn('@bee', 'line $i', 2000 + i);
            case 1:
              calls.chats.setDraft(calls.chats.threadWith('@bee').id, 'draft ${random.nextInt(3)}');
            case 2:
              await calls.invokeMethod<void>('buddiesKeep', {'json': '[{"u":"cee ${random.nextInt(3)}"}]'});
            case final what:
              final among = [_others, _lists, _marks, _marks, _marks][what - 3];
              await calls.invokeMethod<void>('setPref', {'key': among[random.nextInt(among.length)], 'value': '${random.nextInt(100)}'});
          }
          if (random.nextBool()) await Future<void>.delayed(Duration.zero);
        }
        if (block != null) {
          await calls.flushed().catchError((_) {});
          block.deleteSync();
          await calls.invokeMethod<void>('setPref', {'key': 'voice_seen', 'value': 'after $i'});
        }
        await calls.flushed();
        expect(await all(await open()), await all(calls), reason: 'step $i');
        final old = record();
        expect(_ofPerson(old['prefs'] as Map), _ofPerson(await prefs(calls)), reason: 'step $i');
        // What is half written may be an older try, and nothing else is.
        List<Object?> said(Map history) => [history['next'], for (final t in history['threads'] as List) {...t as Map, 'd': null}];
        expect([old['buddies'], said(old)], [await calls.invokeMethod<String>('buddiesKept'), said(jsonDecode(jsonEncode(calls.chats.toJson())) as Map)], reason: 'step $i');
      }
    });

    // The long values' JSON is held from one record to the next (StandaloneCalls._compose), and a long record is made by
    // a worker; what is written stays what jsonEncode makes of it all.
    final long = '"quoted" 漢字 \\ \n\t\u2028 \u{1F30D}' * 300;
    final steps = <Map<String, String>>[
      {'theme': 'dark', 'room a': long, 'b': 'short', 'room "c"\n': 'q' * 5000, 'last': ''},
      {'b': 'other'},
      {'room a': '$long!'},
      {'room a': 'x'},
      {'room a': long},
      {'room "c"\n': 'q' * 4095, 'last': 'z'},
      {'room "c"\n': 'q' * 4096},
      // Half a character; and the same words under another name.
      {'half': 'a\ud800b' * 2000, 'another': long},
      {'half': '', 'another': ''},
      {'voice_read': '{"a":1}', 'fs_seen': long},
    ];

    test('the record is what jsonEncode makes of it, whatever is held of the one before', () async {
      final page = _Page(), calls = StandaloneCalls.on(page);
      await calls.load();
      final now = <String, String>{};
      var friends = '[]';
      void same() => expect(page.states.last, jsonEncode({'prefs': now, 'buddies': friends, ...calls.chats.toJson()}));
      for (final step in steps) {
        now.addAll(step);
        await choose(calls, step);
        same();
        // Long friends' lists, changed and left as they were, and a conversation.
        friends = jsonEncode([for (var i = 0; i < 40; i++) {'u': 'friend $i', 'b': '${step.keys} ' * 20}]);
        await calls.invokeMethod<void>('buddiesKeep', {'json': friends});
        await calls.flushed();
        same();
        calls.chats.textIn('@bee', 'line', 1000 + page.states.length);
        await calls.flushed();
        same();
        // One that fails, and the next: whole, whatever it changes.
        page.full = true;
        now['room a'] = '${now['room a']}?';
        await expectLater(choose(calls, {'room a': now['room a']!}), throwsStateError);
        page.full = false;
        now['b'] = 'after ${page.states.length}';
        await choose(calls, {'b': now['b']!});
        same();
      }
      final again = StandaloneCalls.on(page);
      await again.load();
      expect(await prefs(again), now);
    });

    for (final (what, cold) in [('a short record, made here', 0), ('a long one, made by a worker', 300000)]) {
      test('$what: the file is what jsonEncode makes of it', () async {
        final calls = await open(), now = <String, String>{};
        final all = [{'cold': 'c' * cold}, ...steps];
        for (final step in all) {
          StandaloneFiles.encoded = 0;
          now.addAll(step);
          await choose(calls, step);
          final rev = record()['rev'];
          expect(file('standalone.json').readAsBytesSync(), utf8.encode(jsonEncode({'prefs': now, 'buddies': '[]', 'rev': ?rev, ...calls.chats.toJson()})));
          expect(rev != null, step == steps.last, reason: 'said once there is a mark or a list to keep beside it');
          if (cold > 0) expect(StandaloneFiles.encoded, 0);
        }
        expect(await prefs(await open()), now);
      });
    }
  });

  test('Review\'s cold start takes in what is kept beside the record, and none of it comes back', () async {
    final profile = Directory('${dir.path}/Uplink Review')..createSync();
    final spaces = Directory('${dir.path}/im.satellite.uplink.review.fixture/spaces')..createSync(recursive: true);
    Future<StandaloneCalls> open() async {
      final calls = StandaloneCalls(Directory('${profile.path}/standalone'), keychain: false);
      await calls.load();
      return calls;
    }

    Future<void> choose(StandaloneCalls calls, Map<String, String> values) async {
      for (final e in values.entries) {
        await calls.invokeMethod<void>('setPref', {'key': e.key, 'value': e.value});
      }
      await calls.flushed();
    }

    final calls = await open();
    final kept = {'acct_address': 'account', 'cold': 'q' * 20000};
    await choose(calls, {...kept, 'friends_in': 'a'});
    await choose(calls, {'friends_in': 'a,b'});
    StandaloneFiles.written.clear();
    await choose(calls, {'friends_in': 'a,b,c', 'voice_read': '{"a":2}', 'hub_room_at|r|a': '20', 'fs_seen': '["x"]'});
    expect(StandaloneFiles.written.keys, isNot(contains('standalone.json')));
    final review = ReviewSync(profile);
    await review.request(() async => true);
    await review.prepare(() async => spaces);
    expect(review.error, isNull);
    expect(await (await open()).invokeMethod<Map>('prefs'), {...kept, 'friends_in': 'a,b,c', 'fs_seen': '["x"]'});
    expect(Directory('${profile.path}/standalone').listSync().map((f) => f.uri.pathSegments.last), isNot(anyElement(startsWith('secret-record_'))));
  });
}
