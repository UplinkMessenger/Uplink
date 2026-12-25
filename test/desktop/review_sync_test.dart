// The one-time fresh start of the desktop's kept lists (lib/desktop/review_sync.dart). Old lists are moved aside before
// anything opens them, and moved back if the new profile cannot be written.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/review_sync.dart';
import 'package:ghost_messaging/standalone/standalone.dart';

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
              {'s': 'received'},
            ],
          },
          {
            'id': 2,
            'a': '@two',
            'd': 'draft',
            'rows': [
              {'s': 'sent'},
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
    final calls = StandaloneCalls(state.parent, keychain: false);
    await calls.load();
    expect(calls.chats.threads.keys, unorderedEquals([2, 3]));
    expect(calls.chats.threads[2]!.draft, 'draft');
    expect(calls.chats.threads[2]!.rows, isEmpty);
    expect(calls.chats.threads[3]!.rows.single.body, 'queued');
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
