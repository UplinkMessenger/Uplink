import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:uplink_crypto/crypto.dart' show NetCrypto, NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner, RoomEvent;
import 'package:uplink_crypto/packet.dart' show Envelope;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chat_notice.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/overlay.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/standalone/store.dart';
import 'package:ghost_messaging/standalone/store_files.dart';
import 'package:ghost_messaging/ui/chat/thread.dart' show ThreadScreen;
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/web/browser.dart' show MemoryBrowserStore;
import 'package:ghost_messaging/web/store.dart';

import '../support/chat_words.dart';
import '../support/fake_friends.dart';
import '../support/list_harness.dart';
import '../support/version_before.dart';
import '../support/space_store.dart';

/// The frontend performance audit's Store batch: what a small note costs a computer to keep, counted.
///
/// Each measurement prints one line, `PERF|<finding>|<what>|<number>|<unit>`.

void _perf(String id, String what, int n, String unit, {required int most}) {
  // ignore: avoid_print
  print('PERF|$id|$what|$n|$unit');
  expect(n, lessThanOrEqualTo(most), reason: what);
}

/// As many characters of settings and lists as the record of someone who uses the app every day holds.
final _cold = 'q' * 2000000;

/// The seed of a made-up space.
String _seed(int i) => NetCrypto.hex(List.filled(32, i));

/// A browser's store, which says what it was given to keep.
class _Counted extends MemoryBrowserStore {
  final written = <({String name, int bytes})>[];

  @override
  Future<void> writeBytes(String name, Uint8List value) {
    written.add((name: name, bytes: value.length));
    return super.writeBytes(name, value);
  }
}

/// The Android phone's own channel under [OverlayCalls], with Bee as a friend by username.
class _Phone implements SmsCalls {
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => (method == 'buddiesKept' ? _bees : null) as T?;
}

final _bees = jsonEncode([
  {'u': 'bee', 'i': 'b' * 32, 'k': 'x', 'n': 'Bee', 'b': '', 's': 'yes', 'a': 0},
]);

class _NoRoute implements VoiceRoute {
  _NoRoute(this.me);
  @override
  final String me;
  @override
  Future<List<String>> join(String room, String token) async => const [];
  @override
  void leave(String room) {}
  @override
  void send(String room, Uint8List bytes) {}
  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => const Stream.empty();
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => const Stream.empty();
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

/// A space this device is in, with nothing said in it.
HangoutRoom _room(String name) {
  final keys = NetKeys.generate();
  final channel = VoiceChannel.make(name, owner: NetCrypto.hex(keys.public));
  final store = MemoryHangoutStore()..keepRoster(channel.chatRoom, Roster.first(channel.owner));
  return HangoutRoom(channel: channel, route: _NoRoute(keys.id), name: 'Me', signer: KeysSigner(keys), store: store);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  StandaloneCalls? last;

  setUp(() {
    last = null;
    for (final c in ['ghost_desktop/system', 'ghost_messaging/sms']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(c), (_) async => null);
    }
    root = Directory.systemTemp.createTempSync('perf-store-');
    ChatNotice.after = Duration.zero;
    DeskStore.written.clear();
    StandaloneFiles.written.clear();
    DeskStore.encoded = StandaloneFiles.encoded = StandaloneCalls.escaped = 0;
  });
  tearDown(() {
    ChatNotice.resetTiming();
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  /// A computer of its own over [store], as its app opens it.
  Future<StandaloneCalls> open(StandaloneStore store) async {
    await last?.chats.close();
    final calls = last = StandaloneCalls.on(store);
    await calls.load();
    return calls;
  }

  Future<void> choose(StandaloneCalls calls, Map<String, String> values) async {
    for (final e in values.entries) {
      await calls.invokeMethod<void>('setPref', {'key': e.key, 'value': e.value});
    }
    await calls.flushed();
  }

  /// A computer of its own whose record is long, holds [more], and has had a mark moved in it before: once is what the
  /// first after an update may cost.
  Future<StandaloneCalls> used([Map<String, String> more = const {}]) async {
    final calls = await open(StandaloneFiles(root, keychain: false));
    await choose(calls, {'theme': 'dark', 'cold': _cold, 'voice_read': '{}', ...more});
    await choose(calls, {'voice_seen': '{}'});
    return calls;
  }

  /// The app over [calls], with a friend, Bee, and another device of the account's that answers.
  Future<({AppState app, FakePort port})> device(StandaloneCalls calls) async {
    final before = Sms.calls;
    Sms.calls = calls;
    final app = AppState();
    await app.load();
    final port = FakePort('@matt', chats: calls.chats)..twin = FakePort('@matt');
    port
      ..other = (FakePort('@bee')..other = port)
      ..stand('@bee', friend: 'yes');
    final friends = Friends(port);
    Friends.instance = friends;
    addTearDown(() async {
      Sms.calls = before;
      await friends.shutdown();
      Friends.instance = null;
    });
    await friends.start(app);
    await calls.flushed();
    return (app: app, port: port);
  }

  /// Real time, in short steps, until [done].
  Future<void> until(bool Function() done) async {
    for (var waited = 0; waited < 250 && !done(); waited++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(done(), isTrue);
  }

  group('store1: bookkeeping', () {
    test('a computer paired with a phone reads ten messages in a space', () async {
      final store = DeskStore(root);
      final values = {'theme': 'dark', 'cold': _cold, 'fs_seen': 'a' * 1000, 'voice_read': '{}', 'read_out': ''};
      await store.savePrefs(values);
      DeskStore.written.clear();
      for (var i = 0; i < 10; i++) {
        values['voice_read'] = jsonEncode({_seed(1): 1797451200000 + i});
        values['read_out'] = jsonEncode({'s:${_seed(1)}': 1797451200000 + i});
        await store.savePrefs(values, changedKey: 'read_out');
        // The account's other device has it.
        values['read_out'] = '';
        await store.savePrefs(values, changedKey: 'read_out');
      }
      _perf('store1', 'paired computer, ten messages read in a space: whole files of choices written', DeskStore.written['prefs.json']?.times ?? 0, 'writes', most: 0);
      _perf('store1', 'paired computer, ten messages read in a space: bytes given to the disk', DeskStore.written.values.fold<int>(0, (n, w) => n + w.bytes), 'bytes', most: 100000);
      expect(await DeskStore(root).prefs(), values);
    });

    test('a computer of its own hears ten messages in the space it has open', () async {
      final room = _room('Book club');
      // This computer already listened to the space. Otherwise the first
      // listen marks everything up to now read, including all ten fixtures.
      const first = 1797451200000;
      final calls = await used({'voice_read': jsonEncode({room.channel.seed: first - 1000})});
      await calls.chats.textIn('@bee', 'hello', 1000);

      final app = (await device(calls)).app;
      final voice = Voice.instance;
      await voice.testPersonalSpaces(app);
      addTearDown(() async {
        await voice.testPersonalSpaces(null);
        voice
          ..own = []
          ..clearHangouts()
          ..clearRead();
      });
      voice.putHangout(room);
      await voice.takeShared(room.channel);
      await calls.chats.seat.running.settled;
      await calls.flushed();
      StandaloneFiles.written.clear();
      for (var i = 0; i < 10; i++) {
        final at = first + i * 1000;
        await room.says(HangoutMessage(id: 'new-$i', from: 'a', name: 'Maya', text: 'Line $i', at: at));
        voice.markRead(room.channel);
        await calls.chats.seat.running.settled;
        expect(jsonDecode(app.choice('voice_read', '{}')), {room.channel.seed: at});
        await calls.flushed();
        // Told to the account's other device, which says it has it (Friends.readSettle).
        await until(() => app.choice('read_out', '').isEmpty);
        await calls.flushed();
      }
      _perf('store1', 'computer of its own, ten messages heard in the open space: whole records written', StandaloneFiles.written['standalone.json']?.times ?? 0, 'writes', most: 0);
      _perf('store1', 'computer of its own, ten messages heard in the open space: bytes given to the disk', StandaloneFiles.written.values.fold<int>(0, (n, w) => n + w.bytes), 'bytes', most: 100000);
      final again = await open(StandaloneFiles(root, keychain: false));
      expect(await again.invokeMethod<Map>('prefs'), await calls.invokeMethod<Map>('prefs'));
      expect(jsonDecode((await again.invokeMethod<Map>('prefs'))!['voice_read'] as String), {room.channel.seed: first + 9000});
    });

    test('a computer of its own hears of ten reactions in a space', () async {
      final calls = await used();
      final app = (await device(calls)).app;
      final rooms = AppHangoutStore(app);
      StandaloneFiles.written.clear();
      for (var i = 0; i < 10; i++) {
        // The room's journal of who said what of which message, as lib/voice/hangout.dart keeps it: whole at each.
        rooms.keepVotes('5' * 32, jsonEncode([for (var k = 0; k <= 50 + i; k++) {'m': '$k'.padLeft(32, '0'), 'f': 'a' * 32, 'e': ':heart:', 'at': 1797451200000 + k}]));
        await calls.flushed();
      }
      _perf('store1', 'computer of its own, ten reactions in a space: whole records written', StandaloneFiles.written['standalone.json']?.times ?? 0, 'writes', most: 0);
      _perf('store1', 'computer of its own, ten reactions in a space: bytes given to the disk', StandaloneFiles.written.values.fold<int>(0, (n, w) => n + w.bytes), 'bytes', most: 200000);
      expect(await (await open(StandaloneFiles(root, keychain: false))).invokeMethod<Map>('prefs'), await calls.invokeMethod<Map>('prefs'));
    });

    test('a computer of its own hears from a friend ten times', () async {
      final calls = await used();
      final (:app, :port) = await device(calls);
      StandaloneFiles.written.clear();
      for (var i = 0; i < 10; i++) {
        port.arriveAgain('@bee', Envelope(id: '$i'.padLeft(16, '0'), kind: 'text', body: {'t': 'Line $i'}));
        // Kept, noted as held, and passed on to the account's other device, which says it has it.
        await until(() => app.choice('friends_in', '').endsWith('$i') && app.choice('copies_out', '').isEmpty);
        await calls.flushed();
        // The sealed packet it came in, two seconds after (lib/net/net.dart).
        app.keep('fs_seen', jsonEncode([for (var k = 0; k <= 200 + i; k++) '$k'.padLeft(32, '0')]));
        app.keep('fs_passed', jsonEncode([for (var k = 0; k <= i; k++) '$k'.padLeft(32, '0')]));
        await calls.flushed();
      }
      _perf('store1', 'computer of its own, ten messages from a friend: whole records written', StandaloneFiles.written['standalone.json']?.times ?? 0, 'writes', most: 4);
      _perf('store1', 'computer of its own, ten messages from a friend: bytes given to the disk', StandaloneFiles.written.values.fold<int>(0, (n, w) => n + w.bytes), 'bytes', most: 9000000);
      final again = await open(StandaloneFiles(root, keychain: false));
      expect(await again.invokeMethod<Map>('prefs'), await calls.invokeMethod<Map>('prefs'));
      expect(await wordsWith(again.chats, '@bee'), [for (var i = 0; i < 10; i++) 'Line $i']);
    });

    test('a computer of its own catches up with a hundred rooms', () async {
      final calls = await used({for (var i = 0; i < 100; i++) 'hub_room_at|wss://relay.test/hub|room$i': '1797451200000'});
      StandaloneFiles.written.clear();
      // Each room's cursor moves once what was kept of it is taken in: in ten waves here.
      for (var i = 0; i < 100; i++) {
        await calls.invokeMethod<void>('setPref', {'key': 'hub_room_at|wss://relay.test/hub|room$i', 'value': '1797451300000'});
        if (i % 10 == 9) await calls.flushed();
      }
      _perf('store1', 'computer of its own, a hundred rooms caught up with in ten waves: whole records written', StandaloneFiles.written['standalone.json']?.times ?? 0, 'writes', most: 0);
      _perf('store1', 'computer of its own, a hundred rooms caught up with in ten waves: bytes given to the disk', StandaloneFiles.written.values.fold<int>(0, (n, w) => n + w.bytes), 'bytes', most: 100000);
      expect(await (await open(StandaloneFiles(root, keychain: false))).invokeMethod<Map>('prefs'), await calls.invokeMethod<Map>('prefs'));
    });
  });

  group('store2: a conversation opened and left', () {
    testWidgets('ten friends\' chats opened and left with nothing typed', (tester) async {
      ListPhone(const []).install();
      final store = _Counted();
      final calls = await open(WebStandaloneStore(store));
      final before = Sms.calls;
      Sms.calls = calls;
      addTearDown(() => Sms.calls = before);
      for (var i = 0; i < 10; i++) {
        final kept = await calls.chats.textIn('@friend$i', 'Shall we say eight?', 1797451200000);
        await calls.chats.markRead(kept.thread);
      }
      final sheet = await loadSheet(tester);
      final app = AppState();
      await settle(tester);
      store.written.clear();
      for (final t in calls.chats.all) {
        await pumpScreen(tester, sheet, ThreadScreen(key: ValueKey(t.id), thread: t.id, people: [Person(address: t.address)]), app);
        expect(find.textContaining('Shall we say eight?', findRichText: true), findsWidgets);
        await tester.pumpWidget(const SizedBox());
        await settle(tester);
      }
      _perf('store2', 'ten friends\' chats opened and left with nothing typed: records written', store.written.length, 'writes', most: 0);
    });
  });

  group('store3: a draft that did not change, a chat that exists', () {
    /// Ten empty drafts where there is none, the same words ten times, and an existing friend's chat asked for ten
    /// times, each kept before the next: how many times [kept] says the store was written.
    Future<int> thirty(SmsCalls calls, int thread, Future<int> Function() kept) async {
      var writes = 0;
      for (var i = 0; i < 10; i++) {
        await calls.invokeMethod<void>('setDraft', {'thread': thread, 'text': ''});
        writes += await kept();
      }
      await calls.invokeMethod<void>('setDraft', {'thread': thread, 'text': 'half a tho'});
      expect(await kept(), 1);
      for (var i = 0; i < 10; i++) {
        await calls.invokeMethod<void>('setDraft', {'thread': thread, 'text': 'half a tho'});
        writes += await kept();
      }
      for (var i = 0; i < 10; i++) {
        expect(await calls.invokeMethod<int>('threadFor', {'addresses': ['@bee']}), thread);
        writes += await kept();
      }
      return writes;
    }

    /// What is in the database of the conversations here, and in the file its last changes stand in.
    int database() => Object.hashAll([for (final file in root.listSync().whereType<File>()) if (RegExp(r'chats\.(key|db)(-wal)?$').hasMatch(file.path)) ...file.readAsBytesSync()]);

    final browser = _Counted();
    final devices = <String, (Future<(SmsCalls, UsernameChats)> Function(), int Function())>{
      'a computer of its own': (
        () async {
          final calls = await open(StandaloneFiles(root, keychain: false));
          return (calls, calls.chats);
        },
        database,
      ),
      'friends\' chats beside a phone\'s': (
        () async {
          final calls = OverlayCalls(_Phone(), File('${root.path}/chats.json'));
          await calls.load();
          return (calls, calls.chats);
        },
        database,
      ),
      'a browser': (
        () async {
          final calls = await open(WebStandaloneStore(browser));
          return (calls, calls.chats);
        },
        () => browser.written.length,
      ),
    };
    for (final MapEntry(key: who, value: (start, writes)) in devices.entries) {
      test(who, () async {
        final (calls, chats) = await start();
        await chats.textIn('@bee', 'hi', 9000);
        final thread = await chats.threadWith('@bee');
        Future<void> flushed() async => calls is StandaloneCalls ? calls.flushed() : null;
        await flushed();
        var was = writes();
        Future<int> kept() async {
          await flushed();
          final now = writes();
          final wrote = now == was ? 0 : 1;
          was = now;
          return wrote;
        }

        _perf('store3', '$who, thirty calls that change nothing: writes', await thirty(calls, thread, kept), 'writes', most: 0);
        await calls.invokeMethod<void>('setDraft', {'thread': thread, 'text': 'half a thought'});
        expect(await kept(), 1, reason: 'a changed draft is kept');
        await calls.invokeMethod<int>('threadFor', {'addresses': ['@cee']});
        expect(await kept(), 1, reason: 'a new friend\'s chat is kept');
        await chats.close();
        final (_, again) = await start();
        expect(again.draft(thread), 'half a thought');
        expect(again.all, hasLength(2));
      });
    }
  });

  group('store4: a setting changed, in a long record', () {
    final choices = {
      'theme': 'dark',
      'cold': _cold,
      for (var i = 0; i < 600; i++) 'choice_$i': 'v' * 500,
    };

    test('a computer paired with a phone', () async {
      final store = DeskStore(root);
      await store.savePrefs(choices);
      DeskStore.encoded = 0;
      await store.savePrefs({...choices, 'theme': 'light'});
      _perf('store4', 'paired computer, one setting changed: characters made into JSON and UTF-8 on the drawing thread', DeskStore.encoded, 'characters', most: 0);
      expect(File('${root.path}/prefs.json').readAsStringSync(), jsonEncode({...choices, 'theme': 'light'}));
    });

    test('a computer of its own', () async {
      final calls = await open(StandaloneFiles(root, keychain: false));
      await calls.chats.textIn('@bee', 'hello', 1000);
      await choose(calls, choices);
      StandaloneCalls.escaped = StandaloneFiles.encoded = 0;
      await choose(calls, {'theme': 'light'});
      _perf('store4', 'computer of its own, one setting changed: characters made into JSON on the drawing thread', StandaloneCalls.escaped, 'characters', most: 0);
      _perf('store4', 'computer of its own, one setting changed: characters made into UTF-8 on the drawing thread', StandaloneFiles.encoded, 'characters', most: 0);
      expect(File('${root.path}/standalone.json').readAsStringSync(), jsonEncode({'prefs': {...choices, 'theme': 'light'}, 'buddies': '[]', 'history': 1, 'core': 1}));
    });
  });

  group('store5: a browser\'s record', () {
    test('ten rooms of three hundred messages, and one message in one of them', () async {
      final store = MemoryBrowserStore();
      final calls = await open(WebStandaloneStore(store));
      final before = Sms.calls;
      Sms.calls = calls;
      addTearDown(() => Sms.calls = before);
      final app = AppState();
      final rooms = AppHangoutStore(app);
      HangoutMessage line(int room, int i) => HangoutMessage(id: '${'$room'.padLeft(4, '0')}${'$i'.padLeft(28, '0')}', from: 'a' * 32, name: 'Maya Chen', text: 'Message $i of room $room, "quoted", as long as the lines people write in a space tend to be: a sentence or two, and sometimes a third one after it. ' * 2, at: 1797451200000 + i * 1000);
      final held = [
        for (var room = 0; room < 10; room++) [for (var i = 0; i < 300; i++) line(room, i)],
      ];
      for (var room = 0; room < 10; room++) {
        rooms.keepMessages('$room' * 32, held[room]);
      }
      app.set('theme', 'dark');
      await calls.flushed();
      StandaloneCalls.escaped = 0;
      rooms.keepMessages('3' * 32, [...held[3].skip(1), line(3, 300)]);
      await calls.flushed();
      _perf('store5', 'browser with ten full rooms, one message in: characters of choices made into JSON again', StandaloneCalls.escaped, 'characters', most: 150000);
      final kept = jsonDecode((await store.readSealed(WebStandaloneStore.stateName))!) as Map;
      expect(kept['prefs'], await calls.invokeMethod<Map>('prefs'));
      expect(jsonDecode((kept['prefs'] as Map)['hangout_${'3' * 32}_m'] as String), hasLength(300));
    });
  });

  group('store6: a message, and a draft, in a conversation of four thousand', () {
    final long = VersionBefore();
    for (var i = 0; i < 4000; i++) {
      long.say('@bee', 'Message $i, about as long as a message is: see you at the station at seven?', 1000 + i);
    }
    // Each with the most bytes it may cost.
    final said = <String, (Future<void> Function(UsernameChats), int)>{
      'a message': ((chats) => chats.textIn('@bee', 'one more', 9000), 40000),
      'a draft': ((chats) => chats.setDraft(chats.all.single.id, 'half a thought'), 10000),
    };

    test('a computer of its own', () async {
      long.leaveIn(root);
      await (await open(StandaloneFiles(root, keychain: false))).chats.close();
      final chats = (await open(StandaloneFiles(root, keychain: false))).chats, changes = File('${root.path}/secret-chats.key-wal');
      for (final MapEntry(key: what, value: (say, most)) in said.entries) {
        final before = changes.lengthSync();
        await say(chats);
        _perf('store6', 'computer of its own, $what: bytes given to the disk', changes.lengthSync() - before, 'bytes', most: most);
      }
    });

    test('a browser', () async {
      final store = _Counted();
      await store.writeSealed(WebStandaloneStore.stateName, long.record);
      await store.writeSealed(WebStandaloneStore.identityName, '1' * 64);
      final calls = await open(WebStandaloneStore(store));
      await calls.flushed();
      for (final MapEntry(key: what, value: (say, most)) in said.entries) {
        store.written.clear();
        await say(calls.chats);
        await calls.writesDone();
        _perf('store6', 'browser, $what: records written', store.written.length, 'writes', most: 2);
        _perf('store6', 'browser, $what: bytes given to its store', store.written.fold(0, (n, w) => n + w.bytes), 'bytes', most: most);
        expect(store.written.map((w) => w.name), contains('chats:heads'));

        // A restart or tab handoff also needs the latest history for an older app
        // and the heads with the export position, so an interrupted update can tell
        // which messages the old app saw. Charge these two writes only at handoff.
        store.written.clear();
        await calls.flushed();
        expect(store.written.map((w) => w.name), unorderedEquals(['chats:heads', WebStandaloneStore.historyName]));
        final before = VersionBefore.open((await store.readSealed(WebStandaloneStore.stateName))!, await store.readSealed(WebStandaloneStore.historyName));
        expect(before.words('@bee').last, 'one more');
        if (what == 'a draft') expect(before.thread('@bee')['d'], 'half a thought');

        store.written.clear();
        await calls.flushed();
        expect(store.written, isEmpty);
      }
    });
  });
}
