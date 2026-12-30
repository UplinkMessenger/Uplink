import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chat_notice.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:uplink_crypto/packet.dart';

import '../support/chat_words.dart';
import '../support/fake_friends.dart';

/// An iPhone of its own (lib/standalone): who
/// it is, the friends it reaches and the key each pair seals with, and the conversations it keeps.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    for (final c in ['ghost_desktop/system', 'ghost_messaging/sms']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(c), (_) async => null);
    }
  });

  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('standalone'));
  tearDown(() => root.deleteSync(recursive: true));

  final installed = <String, StandaloneCalls>{};
  Future<StandaloneCalls> install(String name) async {
    await installed[name]?.chats.close();
    final c = installed[name] = StandaloneCalls(Directory('${root.path}/$name'), keychain: false);
    await c.load();
    return c;
  }

  Map<String, Object> buddy(String username, Map me, String state) => {'u': username, 'i': me['id'] as String, 'k': me['key'] as String, 'n': '', 'b': '', 's': state, 'a': 0};

  test('who it is stays who it is', () async {
    final a = await install('a');
    final first = await a.invokeMethod<Map>('netIdentity');
    final again = await (await install('a')).invokeMethod<Map>('netIdentity');
    expect(again, first);
    expect(base64Decode(first!['key'] as String), hasLength(33));
    expect(first['id'], NetCrypto.idOf(base64Decode(first['key'] as String)));
  });

  test('two iPhones who are friends seal with the same key, as each works it out', () async {
    final a = await install('a'), b = await install('b');
    final ida = (await a.invokeMethod<Map>('netIdentity'))!, idb = (await b.invokeMethod<Map>('netIdentity'))!;
    // a asked b; b was asked: each has the other.
    await a.invokeMethod('buddiesKeep', {'json': jsonEncode([buddy('bee', idb, 'asked')])});
    await b.invokeMethod('buddiesKeep', {'json': jsonEncode([buddy('ay', ida, 'invited')])});
    final pa = (await a.invokeMethod<List>('netPeers'))!, pb = (await b.invokeMethod<List>('netPeers'))!;
    expect(pa, hasLength(1));
    expect(pb, hasLength(1));
    expect((pa.single as Map)['id'], idb['id']);
    expect((pb.single as Map)['id'], ida['id']);
    expect((pa.single as Map)['key'] as Uint8List, (pb.single as Map)['key'] as Uint8List);
    // Only a friend who said yes is a conversation.
    expect((pa.single as Map)['address'], '');
    await a.invokeMethod('buddiesKeep', {'json': jsonEncode([buddy('bee', idb, 'yes')])});
    expect(((await a.invokeMethod<List>('netPeers'))!.single as Map)['address'], '@bee');
    await a.flushed();
    await b.flushed();
  });

  test('a friend\'s words, kept and shown as a conversation, newest first; pinned ones come too', () async {
    final a = await install('a');
    await a.chats.textIn('@bee', 'first', 1000);
    await a.chats.textIn('@bee', 'second', 2000);
    final out = await a.chats.textOut('@cee', 'to cee');
    await a.chats.textState(out, ChatState.delivered);
    final page = Map<String, Object?>.from((await a.invokeMethod<Map>('conversationsPage', {'limit': 1, 'offset': 0, 'pinned': true}))!);
    final items = [for (final c in page['items'] as List) Conversation.from(c as Map)];
    expect(items.single.people.single.address, '@cee', reason: 'the newest');
    expect(page['next'], 1);
    final bee = (await a.invokeMethod<int>('threadFor', {'addresses': ['@bee']}))!;
    await a.invokeMethod('threadFlag', {'name': 'pinned', 'thread': bee, 'on': true});
    final again = (await a.invokeMethod<Map>('conversationsPage', {'limit': 1, 'offset': 0, 'pinned': true}))!;
    expect([for (final c in again['items'] as List) (c as Map)['id']], containsAll([bee]), reason: 'a pinned one heads the list however old');
    final messages = [for (final m in (await a.invokeMethod<List>('messages', {'thread': bee, 'limit': 50}))!) Message.from(m as Map)];
    expect(messages.map((m) => m.body), ['second', 'first'], reason: 'newest first, as the phone gives them');
    expect(messages.first.via, 'net');
    final c = Conversation.from((await a.invokeMethod<Map>('conversation', {'thread': bee}))!);
    expect(c.unread, isTrue);
    await a.invokeMethod('markRead', {'thread': bee});
    expect(Conversation.from((await a.invokeMethod<Map>('conversation', {'thread': bee}))!).unread, isFalse);
    // Kept across a restart.
    await a.flushed();
    final back = await install('a');
    expect([for (final m in (await back.invokeMethod<List>('messages', {'thread': bee, 'limit': 50}))!) (m as Map)['body']], ['second', 'first']);
  });

  // Matt, 2026-12-07: "I don't see stuff like "new message from tintin" with a message preview or anything". A
  // computer of its own had no notification of a friend's message at all; now it is told what an Android phone's
  // notification says (lib/standalone/chat_notice.dart), and shows it where it can (a Mac: lib/desktop/notices.dart).
  test('a friend\'s message is said by the computer\'s own notifications, and taken away once read', () async {
    final said = <Map<String, Object?>>[], gone = <int>[];
    ChatNotice.after = Duration.zero;
    ChatNotice.onComputer = said.add;
    ChatNotice.offComputer = gone.add;
    addTearDown(() {
      ChatNotice.resetTiming();
      ChatNotice.onComputer = null;
      ChatNotice.offComputer = null;
    });
    final a = await install('a'), b = await install('b');
    await a.invokeMethod('buddiesKeep', {'json': jsonEncode([{...buddy('bee', (await b.invokeMethod<Map>('netIdentity'))!, 'yes'), 'n': 'Bee'}])});
    final port = FakePort('@matt', chats: a.chats)..stand('@bee', friend: 'yes');
    final friends = Friends(port);
    addTearDown(friends.shutdown);
    await friends.start();
    // FakePort sends real dated packets. Copies and read marks refer to that same timeline.
    final startAt = a.chats.seat.now().millisecondsSinceEpoch - 10000;
    // A message comes, from Bee or as a copy from another device of the account, and is said if it is to be.
    Future<void> hear(String body, int offset, {bool fresh = true}) async {
      final at = startAt + offset;
      if (fresh) {
        port.arriveAgain('@bee', Envelope(kind: 'text', at: at, body: {'t': body}));
      } else {
        port.arriveFrom('mine', '', Envelope(kind: Own.copy, body: {'a': '@bee', 't': body, 'i': 'copy-$at', 'at': at, 'o': false}));
      }
      await pumpEventQueue();
    }

    /// Another device of the account has read it up to then.
    Future<void> readThere(int offset) async {
      port.arriveFrom('mine', '', Envelope(kind: Own.read, body: {'r': {'@bee': startAt + offset}}));
      await pumpEventQueue();
    }

    await hear('first', 1000);
    await hear('**second**', 2000);
    final bee = (await a.invokeMethod<int>('threadFor', {'addresses': ['@bee']}))!;
    expect(said, hasLength(2));
    expect(said.last['thread'], bee);
    expect(said.last['who'], 'Bee', reason: 'who wrote, by the name they go by here');
    expect([for (final l in said.last['lines'] as List) (l as Map)['body']], ['first', '**second**'], reason: 'every line still unread, oldest first');
    expect(said.last['unread'], 2);

    // Read here: its notification goes.
    await a.invokeMethod('markRead', {'thread': bee});
    expect(gone, [bee]);
    // Read on another of the account's devices: gone here too, and only where that read it all.
    await hear('third', 3000);
    await hear('fourth', 4000);
    expect([for (final l in said.last['lines'] as List) (l as Map)['body']], ['third', 'fourth'], reason: 'what was read is not said again');
    await readThere(3000);
    expect(gone, [bee], reason: 'the newest is still unread');
    await readThere(4000);
    expect(gone, [bee, bee]);

    // A muted conversation says nothing, nor does a copy of what the account has read already, nor the conversation
    // open in front of the person.
    final before = said.length;
    await hear('an old copy', 3500, fresh: false);
    await a.invokeMethod('setOpenThread', {'thread': bee});
    await hear('seen as it comes', 5000);
    await a.invokeMethod('setOpenThread', {'thread': -1});
    await a.invokeMethod('threadFlag', {'name': 'muted', 'thread': bee, 'on': true});
    await hear('unheard', 6000);
    expect(said, hasLength(before));
    await a.flushed();
    await b.flushed();
  });

  test('an iPhone of its own, which has no such notifications, is told nothing and loses nothing', () async {
    expect(ChatNotice.onComputer, isNull);
    ChatNotice.after = Duration.zero;
    addTearDown(ChatNotice.resetTiming);
    final a = await install('a');
    await a.chats.textIn('@bee', 'first', 1000);
    final bee = (await a.invokeMethod<int>('threadFor', {'addresses': ['@bee']}))!;
    expect(Conversation.from((await a.invokeMethod<Map>('conversation', {'thread': bee}))!).unread, isTrue);
    await a.invokeMethod('markRead', {'thread': bee});
    await a.flushed();
  });

  // lib/account/account.dart: signed out with everything deleted, or removed from the account from another device, an
  // iPhone or a computer of its own deletes everything of it: an honest client stops being the account.
  test('wiped: the conversations, who it is and every secret gone; a note kept for the welcome; nothing written after', () async {
    final a = await install('a');
    final before = (await a.invokeMethod<Map>('netIdentity'))!['id'];
    await a.chats.textIn('@bee', 'a canary nobody else wrote', 1000);
    await a.invokeMethod('setPref', {'key': 'circles_joined_at', 'value': '{"${'5e' * 32}":1}'});
    await a.invokeMethod('secretKeep', {'name': 'account_words', 'value': 'twelve words'});
    await a.invokeMethod('secretKeep', {'name': 'circle_keys', 'value': 'keys'});
    await a.flushed();
    final dir = Directory('${root.path}/a');
    expect(File('${dir.path}/secret-names.json').readAsStringSync(), allOf(contains('account_words'), contains('circle_keys')));
    // Something else of the app's in the same folder (on an iPhone it is Application Support) is left alone.
    File('${dir.path}/pairing.json').writeAsStringSync('{}');
    await a.invokeMethod('wipeHere', {'note': 'removed'});
    expect(dir.listSync().map((e) => e.uri.pathSegments.last).toSet(), {'standalone.json', 'pairing.json'});
    expect(jsonDecode(File('${dir.path}/standalone.json').readAsStringSync()), {
      'prefs': {StandaloneCalls.noteKey: 'removed'},
    });
    // Nothing asked after it is written: the app is about to start again.
    await a.chats.textIn('@bee', 'after', 2000);
    await a.invokeMethod('secretKeep', {'name': 'circle_keys', 'value': 'again'});
    await a.flushed();
    expect(File('${dir.path}/secret-circle_keys.key').existsSync(), isFalse);
    expect(File('${dir.path}/standalone.json').readAsStringSync(), isNot(contains('after')));
    // Started again: someone new, nothing of before, the note for the welcome.
    final again = await install('a');
    expect((await again.invokeMethod<Map>('netIdentity'))!['id'], isNot(before));
    expect(await again.invokeMethod<List>('conversations'), isEmpty);
    expect(await again.invokeMethod('secretRead', {'name': 'account_words'}), isNull);
    expect((await again.invokeMethod<Map>('prefs'))!, {StandaloneCalls.noteKey: 'removed'});
  });

  // The second review: a read that failed at start was taken for "nothing kept", and the first write after replaced
  // the real conversations. What can't be read is not started on; what makes no sense is kept aside, never written over.
  test('what can\'t be read just now is not started on, and nothing is written over it', () async {
    final dir = Directory('${root.path}/a')..createSync(recursive: true);
    // The JSON is there, and can't be read just now (here: not readable by this user).
    final json = File('${dir.path}/standalone.json')..writeAsStringSync('{"prefs":{"theme":"dark"},"buddies":"[]"}');
    Process.runSync('chmod', ['000', json.path]);
    addTearDown(() => Process.runSync('chmod', ['644', json.path]));
    final c = StandaloneCalls(dir, keychain: false);
    await expectLater(c.loadAgain(tries: 2, apart: Duration.zero), throwsA(isA<FileSystemException>()));
    Process.runSync('chmod', ['644', json.path]);
    expect(json.readAsStringSync(), '{"prefs":{"theme":"dark"},"buddies":"[]"}', reason: 'left as it was');
    expect(File('${dir.path}/identity.key').existsSync(), isFalse, reason: 'no one new made in its place');
  });

  test('what was read and makes no sense is kept aside, and the app starts without writing over it', () async {
    final a = await install('a');
    await a.chats.textIn('@bee', 'kept', 1000);
    await a.flushed();
    final dir = Directory('${root.path}/a');
    File('${dir.path}/standalone.json').writeAsStringSync('{"prefs": {"theme": "da');
    final again = await install('a');
    expect(await again.invokeMethod<List>('conversations'), hasLength(1), reason: 'the conversations are not in it');
    final aside = [for (final f in dir.listSync().whereType<File>()) if (f.path.contains('standalone.json.unreadable-')) f];
    expect(aside, hasLength(1));
    expect(aside.single.readAsStringSync(), '{"prefs": {"theme": "da');
    // Written after: the JSON anew, the one kept aside untouched.
    await again.invokeMethod('setPref', {'key': 'theme', 'value': 'dark'});
    await again.flushed();
    expect(aside.single.readAsStringSync(), '{"prefs": {"theme": "da');
    // Who it is was read as ever.
    expect((await again.invokeMethod<Map>('netIdentity'))!['id'], (await a.invokeMethod<Map>('netIdentity'))!['id']);
    // Everything of the person's deleted (signed out, or removed) takes the copy kept aside too (third review); only
    // the welcome's note is written after.
    await again.invokeMethod('wipeHere', {'note': 'signed-out'});
    expect([for (final f in dir.listSync().whereType<File>()) if (f.path.contains('unreadable')) f.uri.pathSegments.last], isEmpty);
  });

  test('where it lives: Application Support beside tmp, not inside it (iOS gives the app no HOME)', () {
    final dir = StandaloneCalls.defaultDir().path;
    expect(dir, endsWith('/Library/Application Support/Ghost Messaging'));
    expect(dir.startsWith(Directory.systemTemp.path) && Platform.environment['HOME'] == null, isFalse);
  });

  test('standalone desktop restarts on Windows, Linux and macOS, and returns false on mobile or launch failure', () async {
    Future<({bool exited, int beforeExit, String? program, List<String>? args, Map<String, String>? env, bool? returned})> run({
      bool isMacOS = false,
      bool isWindows = false,
      bool isLinux = false,
      String executable = '',
      bool failLaunch = false,
    }) async {
      var before = 0;
      String? program;
      List<String>? args;
      Map<String, String>? env;
      var exited = false;
      bool? returned;
      try {
        returned = await StandaloneCalls.restartStandalone(
          isTest: false,
          isMacOS: isMacOS,
          isWindows: isWindows,
          isLinux: isLinux,
          executable: executable,
          beforeExit: () async => before++,
          launch: (p, a, e) async {
            if (failLaunch) throw const ProcessException('uplink', []);
            program = p;
            args = a;
            env = e;
          },
          quit: (code) {
            expect(code, 0);
            exited = true;
            throw StateError('exited');
          },
        );
      } on StateError catch (e) {
        if (e.message != 'exited') rethrow;
      }
      return (exited: exited, beforeExit: before, program: program, args: args, env: env, returned: returned);
    }

    final win = await run(isWindows: true, executable: r'C:\Program Files\Uplink\uplink.exe');
    expect(win.exited, isTrue);
    expect(win.beforeExit, 1);
    expect(win.program, r'C:\Program Files\Uplink\uplink.exe');
    expect(win.args, isEmpty);
    expect(win.env, {'GHOST_DESK_AGAIN': '1'});

    final linux = await run(isLinux: true, executable: '/usr/bin/uplink');
    expect(linux.exited, isTrue);
    expect(linux.beforeExit, 1);
    expect(linux.program, '/usr/bin/uplink');
    expect(linux.args, isEmpty);
    expect(linux.env, {'GHOST_DESK_AGAIN': '1'});

    final mac = await run(isMacOS: true, executable: '/Applications/Uplink.app/Contents/MacOS/Uplink');
    expect(mac.exited, isTrue);
    expect(mac.beforeExit, 1);
    expect(mac.program, 'open');
    expect(mac.args, ['-n', '/Applications/Uplink.app']);
    expect(mac.env, isNull);

    final macDev = await run(isMacOS: true, executable: '/tmp/uplink');
    expect(macDev.exited, isFalse);
    expect(macDev.beforeExit, 0);
    expect(macDev.returned, isFalse);

    final ios = await run(executable: '/var/containers/Uplink');
    expect(ios.exited, isFalse);
    expect(ios.beforeExit, 0);
    expect(ios.returned, isFalse);

    final failed = await run(isWindows: true, executable: r'C:\Program Files\Uplink\uplink.exe', failLaunch: true);
    expect(failed.exited, isFalse);
    expect(failed.beforeExit, 1);
    expect(failed.returned, isFalse);
  });
}
