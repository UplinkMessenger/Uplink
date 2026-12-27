import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/standalone/bookkeeping.dart';
import 'package:uplink_core/uplink_core.dart';

// Let the core restore the queues before it knows any contacts. No accounts,
// device credentials, assistant runners or network transports are attached.
class _Offline extends AppCore {
  _Offline() : super(now: () => DateTime.fromMillisecondsSinceEpoch(_at + 25000));
  final recordsReady = Completer<FriendRecords>();
  @override
  Future<FriendRecords> friendRecords() => recordsReady.future;
}

const _first = 9007199254740993;
const _at = 1763200000000;
const _thread = _first + 50000;
const _recording = 'test/upgrade_v0166/snapshots';

Map<String, Object?> _profile() => jsonDecode(File('$_recording/queued.json').readAsStringSync()) as Map<String, Object?>;

// Expand the small profile instead of committing 20,000 rows. Require the
// bytes of the result to match the released streaming writer's recording.
String _large() {
  final profile = _profile();
  final thread = (profile['threads'] as List).single as Map;
  final rows = thread['rows'] as List;
  const count = 20000;
  profile['next'] = _first + count;
  for (var i = 1; i < count; i++) {
    rows.add({'i': _first + i, 'b': 'row $i', 't': _at + i, 'o': false, 's': 'received', 'm': 'mid-$i', 'k': _at + i});
  }
  return jsonEncode(profile);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late File db, fallback;

  setUp(() {
    root = Directory.systemTemp.createTempSync('uplink-0166-queue-');
    addTearDown(() => root.deleteSync(recursive: true));
    db = File('${root.path}/own/chats.db')..parent.createSync();
    fallback = File('${root.path}/own/chats.json');
  });

  Future<void> open(Core core, {String? original}) async {
    final started = await core.startChats((
      file: db.path,
      oldForm: fallback.path,
      base: 0,
      record: original == null ? null : utf8.encode(original),
      recordFile: null,
      again: false,
      blocks: false,
    ));
    expect(started.needs, isNull);
    expect(started.read, isTrue);
  }

  test('the release queues, bookkeeping and unmatched name units survive the first settings rewrite', () async {
    final host = _Offline();
    addTearDown(host.end);
    final core = host.running;
    final profile = _profile();
    final before = (profile['prefs'] as Map).cast<String, String>();
    final opened = await core.standaloneOpen(text: jsonEncode(profile));
    expect(opened.unreadable, isFalse);
    expect(opened.record.within, isTrue);
    final restored = Bookkeeping.prefs(opened.record.prefs);
    for (final row in opened.record.halves) {
      restored[row.name] = String.fromCharCodes(row.units.map((v) => v.toUnsigned(16)));
    }
    expect(restored, before);
    expect(restored['profile_name']!.codeUnits, [74, 111, 0xd801, 32, 68, 101, 115, 107, 0xdc00]);
    await open(core, original: jsonEncode(profile));
    final saved = await core.standaloneSave(folder: true, changes: const [], buddies: opened.record.buddies, restore: false, halves: const []);
    final actual = jsonDecode(utf8.decode(saved!.bytes!)) as Map;
    expect(actual['prefs'], before);
    expect(actual['threads'], isNull);
    await core.chatsEnd();
  });

  test('the pending message follows its original id if the row number changed', () async {
    final host = _Offline();
    addTearDown(host.end);
    final core = host.running;
    final profile = _profile();
    final prefs = (profile['prefs'] as Map).cast<String, String>();
    final waiting = jsonDecode(prefs['friends_out']!) as List;
    final changed = jsonDecode(prefs['friends_out']!) as List;
    (changed.single as Map)['r'] = 7;
    final kept = {
      'friends_out': jsonEncode(changed),
      for (final name in ['copies_out', 'friends_in']) name: prefs[name]!,
    };
    core.add(CorePart(kept: kept, keep: (key, value) => kept[key] = value, begin: (_) {}));
    await open(core, original: jsonEncode(profile));
    await core.friendsBegin(false, (up: false, relay: '', device: null));
    await core.friendsEnd();
    host.recordsReady.complete((all: <FriendRecord>[], listed: <String>[], blocked: <String>[]));
    await core.chatsEnd();
    expect(jsonDecode(kept['friends_out']!), waiting);
    for (final name in ['copies_out', 'friends_in']) {
      expect(kept[name], prefs[name], reason: name);
    }
  });

  test('each released assistant chat retains the completed task and its threaded answer', () async {
    final prefs = (_profile()['prefs'] as Map).cast<String, String>();
    for (var run = 0; run < 2; run++) {
      final host = _Offline();
      final core = host.running;
      try {
        await open(core);
        // On restart use the database alone. A second import of the same
        // preference would hide a failure to persist the assistant rows.
        final records = {
          for (final name in ['claude_dm', 'codex_dm', 'local_dm']) name: run == 0 ? prefs[name]! : '',
        };
        core.add(CorePart(kept: records, begin: (_) {}));
        for (final who in [Assistant.claude, Assistant.codex, Assistant.local]) {
          await core.assistantBegin(who, 'replay');
          final rows = (await core.assistantRows(who).first).rows;
          expect(rows.map((r) => r.id), ['question', 'answer']);
          expect(rows.first.message!.mine, isTrue);
          expect(rows.first.message!.text, 'first');
          expect(rows.first.state!.status, TaskStatus.done);
          expect(rows.first.state!.heard, _at);
          expect(rows.last.message!.mine, isFalse);
          expect(rows.last.message!.text, 'second');
          expect(rows.last.message!.root, 'question');
        }
        await core.chatsEnd();
      } finally {
        await host.end();
      }
    }
  });

  test('20,000 released rows with ids above 2^53 survive migration and restart', () async {
    final text = _large();
    expect(crypto.sha256.convert(utf8.encode(text)).toString(), File('$_recording/large.sha256').readAsStringSync().trim());
    for (var run = 0; run < 2; run++) {
      final host = _Offline();
      final core = host.running;
      try {
        await open(core, original: run == 0 ? text : null);
        final rows = await core.chatRows(_thread, 0);
        expect(rows, hasLength(20000));
        expect(rows.map((r) => r.id), [for (var i = 19999; i >= 0; i--) _first + i]);
        expect(rows.first.body, 'row 19999');
        expect(rows.last.body, 'first');
        await core.chatsKeepOldForm(0);
        await core.chatsEnd();
        final written = jsonDecode(fallback.readAsStringSync()) as Map;
        expect(written['threads'], (jsonDecode(text) as Map)['threads']);
        expect(written['next'] as int, greaterThanOrEqualTo(_first + 20000));
      } finally {
        await host.end();
      }
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
