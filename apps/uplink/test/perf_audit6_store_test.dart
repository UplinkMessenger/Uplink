import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/net/crypto.dart' show NetCrypto, NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner, RoomEvent;
import 'package:ghost_messaging/net/packet.dart' show Envelope;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chat_notice.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/overlay.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/standalone/store.dart';
import 'package:ghost_messaging/standalone/store_files.dart';
import 'package:ghost_messaging/ui/thread.dart' show ThreadScreen;
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/web/browser.dart' show MemoryBrowserProfile;
import 'package:ghost_messaging/web/store.dart';

import 'support/fake_friends.dart';
import 'support/list_harness.dart';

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

/// What a computer of its own keeps in memory instead of a folder, with every record it was given.
class _Memory implements StandaloneStore {
  final states = <String>[];

  @override
  Future<void> open() async {}
  @override
  Future<String?> readState() async => states.lastOrNull;
  @override
  Future<void> writeState(String text) async => states.add(text);
  @override
  Future<String?> readIdentity() async => '1' * 64;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The Android phone's own channel under [OverlayCalls], with Bee as a friend by username.
class _Phone implements SmsCalls {
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => (method == 'buddiesKept' ? _bees : null) as T?;
}

final _bees = jsonEncode([
  {'u': 'bee', 'i': 'b' * 32, 'k': 'x', 'n': 'Bee', 'b': '', 's': 'yes', 'a': 0},
]);

/// Friends' port with the other phone's stand-in, which keeps a friend's words in the app's own store as the real one
/// does (lib/friends/friends.dart).
class _Port extends FakePort {
  _Port(super.me);
  @override
  Future<int?> storeIn(String address, String words, int at, {bool fresh = true, String? id, String? score}) async {
    await super.storeIn(address, words, at, fresh: fresh, id: id, score: score);
    return Sms.instance.netTextIn(address, words, at, fresh: fresh, mid: id, score: score);
  }
}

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

  setUp(() {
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
    final calls = StandaloneCalls.on(store);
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
  Future<({AppState app, _Port port})> device(StandaloneCalls calls) async {
    final before = Sms.calls;
    Sms.calls = calls;
    final app = AppState();
    await app.load();
    final port = _Port('@matt')..twin = FakePort('@matt');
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
      final calls = await used();
      calls.chats.textIn('@bee', 'hello', 1000);
      await calls.flushed();

      final app = (await device(calls)).app;
      final room = _room('Book club');
      final voice = Voice.instance..testApp = app;
      voice.own = [room.channel];
      voice.putHangout(room);
      voice.clearRead();
      addTearDown(() => voice
        ..own = []
        ..clearHangouts()
        ..clearRead()
        ..testApp = null);
      StandaloneFiles.written.clear();
      for (var i = 0; i < 10; i++) {
        room.messages = [...room.messages, HangoutMessage(id: 'new-$i', from: 'a', name: 'Maya', text: 'Line $i', at: 1797451200000 + i * 1000)];
        voice.markRead(room.channel);
        await calls.flushed();
        // Told to the account's other device, which says it has it (Friends.readSettle).
        await until(() => app.choice('read_out', '').isEmpty);
        await calls.flushed();
      }
      _perf('store1', 'computer of its own, ten messages heard in the open space: whole records written', StandaloneFiles.written['standalone.json']?.times ?? 0, 'writes', most: 0);
      _perf('store1', 'computer of its own, ten messages heard in the open space: bytes given to the disk', StandaloneFiles.written.values.fold<int>(0, (n, w) => n + w.bytes), 'bytes', most: 100000);
      final again = await open(StandaloneFiles(root, keychain: false));
      expect(await again.invokeMethod<Map>('prefs'), await calls.invokeMethod<Map>('prefs'));
      expect(jsonDecode((await again.invokeMethod<Map>('prefs'))!['voice_read'] as String), {room.channel.seed: 1797451200000 + 9000});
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
      _perf('store1', 'computer of its own, ten messages from a friend: whole records written', StandaloneFiles.written['standalone.json']?.times ?? 0, 'writes', most: 20);
      _perf('store1', 'computer of its own, ten messages from a friend: bytes given to the disk', StandaloneFiles.written.values.fold<int>(0, (n, w) => n + w.bytes), 'bytes', most: 45000000);
      final again = await open(StandaloneFiles(root, keychain: false));
      expect(await again.invokeMethod<Map>('prefs'), await calls.invokeMethod<Map>('prefs'));
      expect([for (final row in again.chats.threads.values.single.rows) row.body], [for (var i = 0; i < 10; i++) 'Line $i']);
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
      final store = _Memory();
      final calls = StandaloneCalls.on(store);
      final before = Sms.calls;
      Sms.calls = calls;
      addTearDown(() => Sms.calls = before);
      final threads = [
        for (var i = 0; i < 10; i++) calls.chats.threadWith('@friend$i'),
      ];
      for (final t in threads) {
        calls.chats.textIn(t.address, 'Shall we say eight?', 1797451200000);
        calls.chats.markRead(t.id);
      }
      final sheet = await loadSheet(tester);
      final app = AppState();
      await settle(tester);
      store.states.clear();
      for (final t in threads) {
        await pumpScreen(tester, sheet, ThreadScreen(key: ValueKey(t.id), thread: t.id, people: [Person(address: t.address)]), app);
        expect(find.textContaining('Shall we say eight?', findRichText: true), findsWidgets);
        await tester.pumpWidget(const SizedBox());
        await settle(tester);
      }
      _perf('store2', 'ten friends\' chats opened and left with nothing typed: whole records written', store.states.length, 'writes', most: 0);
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

    test('a computer of its own', () async {
      final store = _Memory();
      final calls = StandaloneCalls.on(store);
      await calls.invokeMethod<void>('buddiesKeep', {'json': _bees});
      for (var i = 0; i < 1000; i++) {
        calls.chats.textIn('@bee', 'a line of an ordinary length, more or less, $i', 1000 + i);
      }
      await calls.flushed();
      Future<int> kept() async {
        await calls.flushed();
        final n = store.states.length;
        if (n > 0) store.states.removeRange(0, n - 1);
        return n - 1;
      }

      await kept();
      final thread = calls.chats.threadWith('@bee').id;
      _perf('store3', 'computer of its own, thirty calls that change nothing: whole records written', await thirty(calls, thread, kept), 'writes', most: 0);
      await calls.invokeMethod<void>('setDraft', {'thread': thread, 'text': 'half a thought'});
      expect(await kept(), 1, reason: 'a changed draft is kept');
      final again = await open(store);
      expect(await again.invokeMethod<String>('draft', {'thread': thread}), 'half a thought');
      await calls.invokeMethod<int>('threadFor', {'addresses': ['@cee']});
      expect(await kept(), 1, reason: 'a new friend\'s chat is kept');
    });

    test('friends\' chats kept beside a phone\'s', () async {
      final file = File('${root.path}/chats.json');
      final calls = OverlayCalls(_Phone(), file);
      await calls.load();
      await calls.invokeMethod<void>('netTextIn', {'address': '@bee', 'body': 'hi', 'at': 9000});
      // The file taken away after each write: there again where it was written again.
      Future<int> kept() async {
        await calls.flushed();
        if (!file.existsSync()) return 0;
        file.renameSync('${file.path}.last');
        return 1;
      }

      expect(await kept(), 1);
      final thread = calls.chats.threadWith('@bee').id;
      _perf('store3', 'friends\' chats beside a phone\'s, thirty calls that change nothing: whole files written', await thirty(calls, thread, kept), 'writes', most: 0);
      await calls.invokeMethod<void>('setDraft', {'thread': thread, 'text': 'half a thought'});
      expect(await kept(), 1, reason: 'a changed draft is kept');
      File('${file.path}.last').renameSync(file.path);
      final again = OverlayCalls(_Phone(), file);
      await again.load();
      expect(again.chats.draft(thread), 'half a thought');
      await calls.invokeMethod<int>('threadFor', {'addresses': ['@cee']});
      await calls.flushed();
      expect(jsonDecode(file.readAsStringSync())['threads'], hasLength(2), reason: 'a new friend\'s chat is kept');
    });

    // Written every time, a chat opened or left kept what a full disk had refused a moment before. It still does.
    final touched = <String, Future<void> Function(SmsCalls calls, int thread)>{
      'left with nothing typed': (calls, thread) => calls.invokeMethod<void>('setDraft', {'thread': thread, 'text': ''}),
      'opened from her card': (calls, thread) => calls.invokeMethod<int>('threadFor', {'addresses': ['@bee']}),
    };
    for (final MapEntry(key: how, value: touch) in touched.entries) {
      /// Bee's second message comes while [record] can't be written, and her chat is [touch]ed once it can.
      Future<void> refused(SmsCalls calls, UsernameChats chats, File record, Future<void> Function() flushed) async {
        await calls.invokeMethod<void>('netTextIn', {'address': '@bee', 'body': 'first', 'at': 9000});
        await flushed();
        final inTheWay = Directory('${record.path}.new')..createSync();
        await calls.invokeMethod<void>('netTextIn', {'address': '@bee', 'body': 'second', 'at': 10000});
        await expectLater(flushed(), throwsA(isA<FileSystemException>()));
        final thread = chats.threadWith('@bee').id;
        await touch(calls, thread);
        await expectLater(flushed(), throwsA(isA<FileSystemException>()), reason: 'still refused, and said so');
        inTheWay.deleteSync();
        await touch(calls, thread);
        await flushed();
        expect(record.readAsStringSync(), contains('second'));
        record.deleteSync();
        await touch(calls, thread);
        await flushed();
        expect(record.existsSync(), isFalse, reason: 'kept, so nothing is written again');
      }

      test('a message a computer of its own could not keep is kept as the chat is $how', () async {
        final calls = await open(StandaloneFiles(root, keychain: false));
        await calls.invokeMethod<void>('buddiesKeep', {'json': _bees});
        await refused(calls, calls.chats, File('${root.path}/standalone.json'), calls.flushed);
      });

      test('a message that could not be kept beside a phone\'s is kept as the chat is $how', () async {
        final calls = OverlayCalls(_Phone(), File('${root.path}/chats.json'));
        await calls.load();
        await refused(calls, calls.chats, calls.file, calls.flushed);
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
      calls.chats.textIn('@bee', 'hello', 1000);
      await choose(calls, choices);
      StandaloneCalls.escaped = StandaloneFiles.encoded = 0;
      await choose(calls, {'theme': 'light'});
      _perf('store4', 'computer of its own, one setting changed: characters made into JSON on the drawing thread', StandaloneCalls.escaped, 'characters', most: 0);
      _perf('store4', 'computer of its own, one setting changed: characters made into UTF-8 on the drawing thread', StandaloneFiles.encoded, 'characters', most: 0);
      expect(File('${root.path}/standalone.json').readAsStringSync(), jsonEncode({'prefs': {...choices, 'theme': 'light'}, 'buddies': '[]', ...calls.chats.toJson()}));
    });
  });

  group('store5: a browser\'s record', () {
    test('ten rooms of three hundred messages, and one message in one of them', () async {
      final profile = MemoryBrowserProfile();
      final calls = await open(WebStandaloneStore(profile.store));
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
      final kept = jsonDecode((await profile.store.readSealed(WebStandaloneStore.stateName))!) as Map;
      expect(kept['prefs'], await calls.invokeMethod<Map>('prefs'));
      expect(jsonDecode((kept['prefs'] as Map)['hangout_${'3' * 32}_m'] as String), hasLength(300));
    });
  });
}
