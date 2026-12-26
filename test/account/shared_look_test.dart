// The look, the settings and the smaller lists, the same on every device of the account (lib/account/shared_parts.dart).
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/shared_choices.dart';
import 'package:ghost_messaging/account/shared_parts.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/claude/claude_dm.dart';
import 'package:ghost_messaging/claude/claude_network.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/workspace_layout.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/topics/followed_topics.dart';
import 'package:uplink_core/uplink_core.dart' show ChatLine;

import '../support/chat_words.dart';
import '../support/shared_record.dart';

class _Device {
  _Device(FakeRecord record, String name, {Map<String, String> had = const {}, List<SharedPart> Function(AppState app)? parts}) {
    app.keep('acct_address', 'me');
    had.forEach(app.keep);
    shared = SharedChoices(app, (parts ?? sharedLook)(app), port: FakeRecordPort(record), device: name)..start();
  }
  final app = AppState();
  late final SharedChoices shared;
  String of(String key) => app.choice(key, '');

  /// As the app does it: some choices tell nobody but [AppState.kept].
  void keep(String key, String value) {
    app.keep(key, value);
    shared.touched();
  }
}

Buddy _friend(String username) => Buddy.fromJson({'u': username, 'i': 'id-$username', 'k': base64Encode(List.filled(65, 4)), 's': 'yes'})!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null));

  test('reading an answer on another device clears the live Claude and Codex inbox counts', () async {
    final app = AppState();
    final seat = AppCore.of(app);
    addTearDown(() async {
      ClaudeNetwork.debugReset();
      await seat.end();
    });
    ClaudeNetwork.startApp(app);
    final shared = AssistantReadPart(app);
    for (final network in [ClaudeNetwork.instance, ClaudeNetwork.codex]) {
      final dm = network.dm;
      final root = await dm.write('question');
      final reply = await dm.write('answer', root: root, by: ClaudeBy.claude);
      final at = dm.message(reply)!.at;
      expect(network.chats.single.unread, 1);
      shared.apply({network.id: at});
      await seat.running.settled;
      expect(network.chats.single.unread, 0);
      shared.apply({network.id: at - 1});
      await seat.running.settled;
      expect(network.chats.single.unread, 0);
      expect(shared.read()[network.id], at);
    }
  });

  void run(void Function(FakeAsync async, FakeRecord record, void Function() pass, _Device phone, _Device laptop) body, {Map<String, String> phoneHad = const {}, Map<String, String> laptopHad = const {}, List<SharedPart> Function(AppState app)? parts}) =>
      fakeAsync((async) {
        final record = FakeRecord();
        final phone = _Device(record, 'p', had: phoneHad, parts: parts), laptop = _Device(record, 'l', had: laptopHad, parts: parts);
        void pass() => passRecord(async, [phone.shared, laptop.shared]);
        pass();
        body(async, record, pass, phone, laptop);
        phone.shared.dispose();
        laptop.shared.dispose();
      }, initialTime: DateTime(2026, 12, 25));

  test('each device keeps its own look as they meet; one chosen after is on both, whole', () => run(phoneHad: {'theme': 'light', 'emoji': 'twemoji'}, laptopHad: {'theme': 'dark', 'look': 'orbit'}, (async, record, pass, phone, laptop) {
        expect((phone.of('theme'), phone.of('look'), laptop.of('theme'), laptop.of('look')), ('light', '', 'dark', 'orbit'));
        phone.app
          ..set('look', 'rose')
          ..set('bubble', 'theme')
          ..set('theme_bubble', 'pink');
        pass();
        expect((laptop.of('look'), laptop.of('theme'), laptop.of('bubble'), laptop.of('theme_bubble')), ('rose', 'light', 'theme', 'pink'));
        laptop.app.set('look', '');
        pass();
        expect(phone.of('look'), '');
      }));

  test('settings changed on either are on both; a word this version doesn\'t know is not taken', () => run((async, record, pass, phone, laptop) {
        phone.app
          ..set('emoji_tone', '3')
          ..set('sound_new-message', 'off')
          ..set('interface_motion', 'playful')
          ..set('language', 'fr');
        laptop.app.set('font', 'readable');
        pass();
        for (final d in [phone, laptop]) {
          expect((d.of('emoji_tone'), d.of('sound_new-message'), d.of('interface_motion'), d.of('language'), d.of('font')), ('3', 'off', 'playful', 'fr', 'readable'));
        }
        phone.app.set('font', 'comic');
        pass();
        expect(laptop.of('font'), 'readable');
      }));

  test('what goes by the device is not told: the size of its words, its microphone, notifications', () => run((async, record, pass, phone, laptop) {
        phone.app
          ..set('text_size', '130')
          ..set('voice_mic', 'usb')
          ..set('notif_sound', 'off')
          ..set('chat_bg', 'image:/data/picture.jpg');
        pass();
        expect((laptop.of('text_size'), laptop.of('voice_mic'), laptop.of('notif_sound'), laptop.of('chat_bg')), ('', '', '', ''));
        expect(jsonEncode(record.value), isNot(contains('picture.jpg')));
      }));

  test('a server\'s channels put in order on one are so on the other, read anew there', () => run((async, record, pass, phone, laptop) {
        final here = WorkspaceLayouts.of(phone.app), there = WorkspaceLayouts.of(laptop.app);
        final before = there.version;
        phone.app.keep('workspace_layout:discord:42', jsonEncode({'order': ['b', 'a']}));
        here.reread('workspace_layout:discord:42');
        phone.shared.touched();
        pass();
        expect(laptop.of('workspace_layout:discord:42'), phone.of('workspace_layout:discord:42'));
        expect(there.version, greaterThan(before));
      }));

  test('servers hidden or switched off on one are so on the other, and can be brought back', () => run(parts: (app) => sharedParts(app).where((p) => p.id.startsWith('workspaces_')).toList(), phoneHad: {'discord_workspaces_hidden': '7'}, laptopHad: {'discord_workspaces_off': '9'}, (async, record, pass, phone, laptop) {
        for (final d in [phone, laptop]) {
          expect((d.of('discord_workspaces_hidden'), d.of('discord_workspaces_off')), ('7', '9'));
        }
        laptop.app.set('discord_workspaces_hidden', '8');
        pass();
        expect(phone.of('discord_workspaces_hidden'), '8');
      }));

  test('the names of the blocked, places marked on a chat, and how far Claude was read', () => run(parts: (app) => [...sharedLook(app), BlockedNamesPart(app)], (async, record, pass, phone, laptop) {
        phone
          ..keep('inbox_whatsapp_blocked_names', jsonEncode({'1@s': 'Sam'}))
          ..keep('map_bookmarks_space:abc', jsonEncode(['m1', 'm2']))
          ..keep('map_bookmarks_sms:4', jsonEncode(['9']))
          ..keep('claude_dm_read', '500');
        pass();
        expect(jsonDecode(laptop.of('inbox_whatsapp_blocked_names')), {'1@s': 'Sam'});
        expect((jsonDecode(laptop.of('map_bookmarks_space:abc')) as List).toSet(), {'m1', 'm2'});
        expect(laptop.of('map_bookmarks_sms:4'), '', reason: 'numbered by the phone\'s own store');
        laptop
          ..keep('map_bookmarks_space:abc', jsonEncode(['m2']))
          ..keep('claude_dm_read', '400');
        pass();
        expect(jsonDecode(phone.of('map_bookmarks_space:abc')), ['m2']);
        expect((phone.of('claude_dm_read'), laptop.of('claude_dm_read')), ('500', '500'), reason: 'the furthest read');
      }));

  test('a topic followed on one is on the other, with its messages but never their words; a text stays on its phone', () {
    final was = Net.instance.id;
    Net.instance.id = 'me';
    addTearDown(() => Net.instance.id = was);
    final kept = 'local_topics_v1_${FollowedTopics.owner}';
    run((async, record, pass, phone, laptop) {
      final room = ['discord', 'a', 'c', 'm1', 1000, 'r'], text = ['text', '', '4', '9', 2000, 'r'];
      phone.keep(kept, jsonEncode([
        {'name': 'Friday', 'refs': [room, text]},
      ]));
      pass();
      expect([for (final t in FollowedTopics(laptop.app).all) (t.name, [for (final r in t.refs) r.provider].join())], [('Friday', 'discord')]);
      expect(FollowedTopics(phone.app).all.single.refs, hasLength(2));
      laptop.keep(kept, '[]');
      pass();
      expect(FollowedTopics(phone.app).all.single.refs.map((r) => r.provider), ['text'], reason: 'the text is only here');
    });
  });

  test('conversations pinned, muted and archived on one are so on the other, also before there is anything of them there', () => fakeAsync((async) {
        final record = FakeRecord();
        T now<T>(Future<T> work) {
          late T done;
          work.then((it) => done = it);
          async.flushMicrotasks();
          return done;
        }

        (UsernameChats, _Device) device(String name) {
          final chats = UsernameChats(buddies: () => [_friend('ben'), _friend('amy')]);
          now(chats.open());
          final it = _Device(record, name, parts: (app) => [ChatMarksPart(() => chats)]);
          chats.onMarked = it.shared.touched;
          return (chats, it);
        }

        final (a, phone) = device('p');
        final (b, laptop) = device('l');
        void pass() => passRecord(async, [phone.shared, laptop.shared]);
        ChatLine chat(UsernameChats c, String address) => c[now(c.threadWith(address))]!;
        now(a.textIn('@ben', 'hi', 1000));
        now(a.flag('pinned', chat(a, '@ben').id, true));
        now(a.archive(chat(a, '@amy').id, true));
        pass();
        expect((chat(b, '@ben').pinned, chat(b, '@amy').archived), (true, true));
        now(b.flag('pinned', chat(b, '@ben').id, false));
        pass();
        expect(chat(a, '@ben').pinned, isFalse);
        // A message after it was archived has it back on both, and no later look puts it away again.
        final later = DateTime.now().millisecondsSinceEpoch + 100000;
        for (final c in [a, b]) {
          now(c.textIn('@amy', 'hello', later));
        }
        pass();
        expect((chat(a, '@amy').archived, chat(b, '@amy').archived), (false, false));
        phone.shared.dispose();
        laptop.shared.dispose();
      }, initialTime: DateTime(2026, 12, 25)));
}
