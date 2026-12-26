// The one-time fresh start of the desktop's kept lists (lib/desktop/review_sync.dart). Old lists are moved aside before
// anything opens them, and moved back if the new profile cannot be written.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/review_sync.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/voice/hangout.dart' show HangoutMessage;
import 'package:uplink_core/uplink_core.dart' show Turns;

import '../support/space_store.dart' show StoredMessage;

import '../support/chat_words.dart';

void main() {
  late Directory root, profile, spaces;
  late File state, discord;
  late ReviewSync review;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('uplink-review-test-');
    profile = await Directory('${root.path}/Uplink Review').create();
    spaces = await Directory('${root.path}/im.satellite.uplink.review.fixture/spaces').create(recursive: true);
    await File('${spaces.path}/ab.json').writeAsString('history');
    state = File('${profile.path}/standalone/standalone.json');
    discord = File('${profile.path}/discord/chats.json');
    await discord.parent.create();
    await discord.writeAsString('{"workspaces":[{"id":"server"}],"chats":{"general":{}}}');
    await File('${discord.parent.path}/session.json').writeAsString('untouched');
    await state.parent.create();
    await state.writeAsString(
      jsonEncode({
        'prefs': {
          'acct_address': 'account',
          'acct_device': 'device',
          'me_username': 'test',
          'inbox_on_discord': 'on',
          'acct_taken': '100',
          'circles': '[{"s":"circle"}]',
          'history_done': 'yes',
          'since_by': '{"other":10}',
          'hub_room_at|relay|ab': '30',
          'hangout_ab_m': '[]',
          'copies_out': 'pending',
          'draft_ab': 'kept',
        },
        'buddies': '[{}]',
        'next': 8,
        'threads': [
          {
            'id': 1,
            'a': '@one',
            'rows': [
              {'i': 1, 's': 'received', 'b': 'hello', 't': 1},
            ],
          },
          {
            'id': 2,
            'a': '@two',
            'd': 'draft',
            'rows': [
              {'i': 2, 's': 'sent', 'o': true, 'b': 'hi', 't': 2},
            ],
          },
          {
            'id': 3,
            'a': '@three',
            'rows': [
              {'i': 7, 's': 'sending', 'o': true, 'b': 'queued', 't': 10},
            ],
          },
        ],
      }),
    );
    review = ReviewSync(profile);
  });
  tearDown(() => root.delete(recursive: true));

  /// The profile as the app has it once it is started.
  Future<StandaloneCalls> opened() async {
    final calls = StandaloneCalls(state.parent, keychain: false);
    addTearDown(() async {
      await calls.flushed();
      await calls.chats.close();
    });
    await calls.load();
    return calls;
  }

  test('a cold start discards warm lists before the stores open, once only', () async {
    final original = await state.readAsString();
    await review.request(() async => true);
    expect(await state.readAsString(), original);
    final next = ReviewSync(profile);
    await next.prepare(() async => spaces);
    expect(next.error, isNull);
    expect(next.watching, isTrue);
    final saved = jsonDecode(await state.readAsString()) as Map;
    expect(saved['prefs'], {
      'acct_address': 'account',
      'acct_device': 'device',
      'me_username': 'test',
      'inbox_on_discord': 'on',
      'copies_out': 'pending',
      'draft_ab': 'kept',
    });
    expect(saved['buddies'], '[]');
    expect(saved['next'], 8);
    expect(await spaces.exists(), isFalse);
    expect(await discord.exists(), isFalse);
    expect(await File('${discord.parent.path}/session.json').readAsString(), 'untouched');
    final recovery = profile.listSync().whereType<Directory>().singleWhere((d) => d.path.contains('before-resync-'));
    expect(await File('${recovery.path}/standalone.json').readAsString(), original);
    expect(await File('${recovery.path}/discord-chats.json').readAsString(), contains('server'));
    expect(await File('${recovery.path}/spaces/ab.json').readAsString(), 'history');
    final calls = await opened();
    expect([for (final chat in calls.chats.all) (chat.id, chat.draft, chat.last?.body)], unorderedEquals([(2, 'draft', null), (3, null, 'queued')]));
    await discord.writeAsString('new');
    final reopened = ReviewSync(profile);
    await reopened.prepare(() async => fail('must not clear again'));
    expect(reopened.watching, isTrue);
    expect(await discord.readAsString(), 'new');
    await reopened.dismissMonitor();
    final dismissed = ReviewSync(profile);
    await dismissed.prepare(() async => fail('must not clear again'));
    expect(dismissed.watching, isFalse);
  });

  test('of conversations the app has opened since, what was never sent and what is half written stay, and all of them are put aside', () async {
    final before = await opened();
    await before.chats.textIn('@four', 'hello', 3);
    await before.chats.setDraft(await before.chats.threadWith('@four'), 'half');
    await before.flushed();
    await before.chats.close();
    expect(jsonDecode(await state.readAsString()), isNot(contains('threads')));
    await review.request(() async => true);
    await review.prepare(() async => spaces);
    expect(review.error, isNull);
    final chats = (await opened()).chats;
    expect([for (final chat in chats.all) (chat.address, chat.draft, chat.last?.body)], unorderedEquals([('@two', 'draft', null), ('@three', null, 'queued'), ('@four', 'half', null)]));
    final recovery = profile.listSync().whereType<Directory>().singleWhere((d) => d.path.contains('before-resync-'));
    final had = UsernameChats(buddies: () => const []);
    addTearDown(had.close);
    await had.open(file: '${recovery.path}/secret-chats.key');
    expect(had.withAddress('@four')!.last!.body, 'hello');
  });

  test('the Review monitor expires after a brief relaunch window', () async {
    await review.request(() async => true);
    await review.prepare(() async => spaces);
    final marker = File('${profile.path}/.review-monitor');
    await marker.setLastModified(DateTime.now().subtract(const Duration(minutes: 3)));
    final later = ReviewSync(profile);
    await later.prepare(() async => fail('must not clear again'));
    expect(later.watching, isFalse);
    expect(await marker.exists(), isFalse);
  });

  test('manual fallback reads just the last circle list for this account and device', () async {
    await review.request(() async => true);
    await review.prepare(() async => spaces);
    final cold = await state.readAsString();
    expect(await review.savedMemberships('account', 'device'), [{'s': 'circle'}]);
    expect(await review.savedMemberships('account', 'other'), isEmpty);
    expect(await review.savedMemberships('other', 'device'), isEmpty);
    expect(await review.savedMemberships('', ''), isEmpty);
    expect(await state.readAsString(), cold);
    expect(await spaces.exists(), isFalse);
    expect(await discord.exists(), isFalse);
  });

  test('rooms-only replay preserves memberships, conversations, contacts, history flags and servers', () async {
    final original = jsonDecode(await state.readAsString()) as Map;
    final servers = await discord.readAsString();
    await review.request(() async => true, roomsOnly: true);
    await review.prepare(() async => spaces);
    expect(review.error, isNull);
    expect(review.roomsOnly && review.watching, isTrue);
    expect(await discord.readAsString(), servers);
    expect(await spaces.exists(), isFalse);
    original['prefs'].remove('hub_room_at|relay|ab');
    original['prefs'].remove('hangout_ab_m');
    expect(jsonDecode(await state.readAsString()), original);
  });

  test('rooms-only replay forgets the spaces beside the conversations, which stay', () async {
    const space = 'ab';
    final before = await opened();
    await before.chats.textIn('@four', 'hello', 3);
    final said = HangoutMessage(id: '1', from: 'cc', name: 'Ann', text: 'in the space', at: DateTime.now().millisecondsSinceEpoch);
    await before.chats.seat.spaces.roomTakeOld(space: space, file: utf8.encode(jsonEncode([said.toStored()])), tail: null, choices: const []);
    expect(await before.chats.seat.spaces.roomMessages(space, 5), hasLength(1));
    await before.flushed();
    await before.chats.close();
    await review.request(() async => true, roomsOnly: true);
    await review.prepare(() async => spaces);
    expect(review.error, isNull);
    final chats = (await opened()).chats;
    expect(chats.withAddress('@four')!.last!.body, 'hello');
    expect(await chats.seat.spaces.roomMessages(space, 5), isEmpty);
  });

  test('failure to restart does not reset a later launch', () async {
    await expectLater(review.request(() async => false), throwsStateError);
    await ReviewSync(profile).prepare(() async => spaces);
    expect(await discord.exists(), isTrue);
    expect(await spaces.exists(), isTrue);
  });

  test('rejects a shared cache path before moving anything', () async {
    await review.request(() async => true);
    await review.prepare(() async => Directory('${root.path}/other/spaces'));
    expect(review.error, isNotNull);
    expect(await discord.exists(), isTrue);
    expect(await state.readAsString(), contains('history_done'));
  });

  test('rolls back cache moves if the profile cannot be written', () async {
    final original = await state.readAsString();
    await Directory('${state.path}.new').create();
    await review.request(() async => true);
    await review.prepare(() async => spaces);
    expect(review.error, isNotNull);
    expect(await state.readAsString(), original);
    expect(await discord.exists(), isTrue);
    expect(await spaces.exists(), isTrue);
  });
}
