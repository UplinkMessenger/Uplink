import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/me/locked_souls.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/invites/link_relay.dart';
import 'package:uplink_crypto/account_crypto.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('only the phone operations meant for a computer are accepted', () async {
    final me = Me.forTest()..seed(ready: true, ways: {'phone': 'text'}, links: {'phone': '+15550100199'}, listed: true);
    expect(
      await me.forComputer({
        'what': {'dir': 'state'},
      }),
      {
        'ready': true,
        'ways': {'phone': 'text'},
        'links': {'phone': '+15550100199'},
        'listed': true,
      },
    );
    for (final request in [
      {'dir': 'unlink', 'p': 'github'},
      {'dir': 'forget'},
      {'dir': 'claim', 'name': 'jane'},
    ]) {
      await expectLater(me.forComputer(request), throwsA(isA<MeError>().having((e) => e.message, 'reason', 'The phone does not do that for a computer.')));
    }
    await expectLater(
      me.forComputer({'dir': 'invite-leave', 'invite': {}, 'who': List.filled(201, 'a')}),
      throwsA(isA<MeError>().having((e) => e.message, 'reason', 'That is not an invite.')),
    );
  });

  test('numbered and unnumbered directory replies and sync hints are kept apart', () async {
    final me = Me.forTest();
    await me.start(MemoryMeStore(), ValueNotifier(0), () => null);
    addTearDown(() => me.seat.end());
    final events = <String>[];
    me.onPortableSync = () => events.add('portable');
    me.onSharedChoices = () => events.add('choices');
    for (final index in [-1, 8, '2', null]) {
      await me.hear({'dir': 'sync-changed', 'index': index});
    }
    await me.hear({'dir': 'sync-changed', 'index': 2, 'rid': 3});
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(events, isEmpty);
    for (final index in [2, 2, 7]) {
      await me.hear({'dir': 'sync-changed', 'index': index});
    }
    expect(events, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(events, ['portable', 'choices']);
    await me.hear({'dir': 'sync-changed', 'index': 3});
    me.forgetCurlKey();
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(events, ['portable', 'choices']);
  });

  test('a mixed badge reply and a locked gift keep the released shape', () async {
    final me = Me.forTest();
    await me.start(MemoryMeStore(), ValueNotifier(0), () => null);
    addTearDown(() => me.seat.end());
    me.asking = (_) async => {
      'dir': 'badges',
      'ids': ['ID', null],
      'names': ['MAYA', 'maya', false],
      'special': {
        'ID': ['alpha', 4],
      },
      'specialNames': {
        'MAYA': ['helper'],
      },
      'show': {'ID': 'alpha'},
      'showNames': {'MAYA': 'helper'},
    };
    Object? got;
    Me.onSpecial = (ids, names, byId, byName, shown, shownNames) => got = [ids, names, byId, byName, shown, shownNames];
    addTearDown(() => Me.onSpecial = null);
    final badges = await me.badges(['ID'], ['Maya']);
    expect(badges.ids, {'ID'});
    expect(badges.names, {'maya'});
    expect(got, [
      ['ID'],
      ['Maya'],
      {
        'id': ['alpha'],
      },
      {
        'maya': ['helper'],
      },
      {'id': 'alpha'},
      {'maya': 'helper'},
    ]);
    final reading = LockedSouls.from({
      'n': 3,
      'list': [
        false,
        {'n': 1, 'until': 'friend'},
        {'n': 2, 'why': 'welcome'},
      ],
      'since': '2026-12-01',
      'phoneSince': 'no date',
    });
    expect(reading!.toJson(), {
      'n': 3,
      'list': [
        {'n': 1, 'why': '', 'until': 'friend', 'friend': ''},
        {'n': 2, 'why': 'welcome', 'until': 'grown'},
      ],
      'age': 30,
      'since': '2026-12-01',
    });
  });

  test('link addresses and keys read back as the account wrote them', () {
    LinkRelay.here = () => 'ReLaY.example.com:443';
    addTearDown(() => LinkRelay.here = null);
    expect(LinkRelay.mark('#example'), '#example@relay.example.com:443');
    expect(LinkRelay.split('#example@ReLaY.example.com:443'), (link: '#example', relay: 'relay.example.com:443'));
    final words = AccountCrypto.wordsOf(List.filled(16, 3));
    final seed = AccountCrypto.seedOf(words);
    expect(Me.curlKeyOf(words), AccountCrypto.hkdf(seed, 'ghost-account v1', 'ghost curl v1'));
    expect(Me.mineKeyOf(words), AccountCrypto.hkdf(seed, 'ghost-account v1', 'ghost mine v1'));
  });
}
