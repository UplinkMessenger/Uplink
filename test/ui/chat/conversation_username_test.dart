import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/people/username_friends.dart';

import '../../support/listed_friends.dart';

void main() {
  const maya = Person(address: '@maya');
  const unnamed = Buddy(id: 'account-a', username: 'maya', key: '');
  late Buddies buddies;

  setUp(() {
    buddies = Buddies(ListedFriends())..all = [unnamed];
    Buddies.instance = buddies;
    addTearDown(() {
      Buddies.instance = null;
      buddies.dispose();
    });
  });

  test('only an exact accepted Uplink address supplies the id and username for a premium check', () {
    final badge = conversationUsernameBadge([maya], '@maya');
    expect(badge?.id, unnamed.id);
    expect(badge?.username, unnamed.username);
    expect(badge?.me, isFalse);
    expect(conversationUsernameBadge([const Person(address: '@maya', name: 'maya')], 'maya')?.id, unnamed.id);
    expect(conversationUsernameBadge([maya], '@other'), isNull);
    expect(conversationUsernameBadge([maya], 'maya'), isNull);
    expect(conversationUsernameBadge([maya, maya], '@maya'), isNull);
    expect(conversationUsernameBadge([const Person(address: '@maya', gmGroup: 'room')], '@maya'), isNull);
    expect(conversationUsernameBadge([const Person(address: '@maya', business: '@maya')], '@maya'), isNull);
    expect(conversationUsernameBadge([const Person(address: 'discord:123', name: '@maya')], '@maya'), isNull);
    expect(conversationUsernameBadge([const Person(address: '1234', name: '@maya')], '@maya'), isNull);
  });

  test('a display name gets no check, even when it mimics the underlying handle', () {
    buddies.all = [const Buddy(id: 'account-b', username: 'maya', key: '', name: 'maya')];
    const friend = Person(address: '@maya', name: 'maya');
    expect(conversationUsernameBadge([friend], 'maya'), isNull);
    expect(conversationUsernameBadge([friend], '@maya', addressLine: true)?.id, 'account-b');
    expect(conversationUsernameBadge([friend], 'another', addressLine: true), isNull);
  });

  test('disputed, unresolved, tagged, remote and empty identities supply no premium check', () {
    for (final state in ['contested', 'asked', 'invited', 'blocked']) {
      buddies.all = [Buddy(id: 'account-a', username: 'maya', key: '', state: state)];
      expect(conversationUsernameBadge([maya], '@maya'), isNull, reason: state);
    }
    for (final name in ['maya#1023', 'maya@elsewhere.test']) {
      buddies.all = [Buddy(id: 'account-a', username: name, key: '')];
      expect(conversationUsernameBadge([Person(address: '@$name')], '@$name'), isNull, reason: name);
    }
    buddies.all = [const Buddy(id: '', username: 'maya', key: '')];
    expect(conversationUsernameBadge([maya], '@maya'), isNull);
  });
}
