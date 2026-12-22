import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/standalone/bookkeeping.dart';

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

/// Everything but the app's bookkeeping: what a version from before must find as it was left.
Map<String, String> _ofPerson(Map prefs) => {
  for (final MapEntry(:key, :value) in prefs.entries)
    if (!Bookkeeping.mark('$key') && !Bookkeeping.activity('$key')) '$key': '$value',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() {
    for (final c in ['ghost_desktop/system', 'ghost_messaging/sms']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(c), (_) async => null);
    }
    dir = Directory.systemTemp.createTempSync('bookkeeping-');
    DeskStore.written.clear();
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
}
