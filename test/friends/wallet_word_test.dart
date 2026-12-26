import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:uplink_crypto/packet.dart';

import '../support/vouch_world.dart';

/// A friend's signed word for which wallet is theirs, from one install to the next: told sealed, held to the key held for
/// them, the newest standing. What else is no word of theirs is tested with the rules (native/core/src/signed/tests.rs).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const chain = 10143;
  const first = '0x70997970C51812dc3A010C7d01b50e0d17dc79C8', second = '0x2B5AD5c4795c026514f8317c7a215E218DcCD6cF';
  Future<void> turn() => Future<void>.delayed(const Duration(milliseconds: 20));

  test('friends are told, sealed and once, and know it for theirs', () async {
    final w = VouchWorld(), maya = VouchPort(w, 'maya'), matt = VouchPort(w, 'matt');
    final all = await makeFriends([(maya, matt)]);
    expect(all[matt]!.walletOf(maya.keys.id, chain: chain), isNull);
    await all[maya]!.sayWallet(chain, first.toLowerCase());
    await all[maya]!.sayWallet(chain, first);
    await turn();
    expect(all[matt]!.walletOf(maya.keys.id, chain: chain), first);
    expect(all[matt]!.walletOf(maya.keys.id, chain: 143), isNull, reason: 'another chain\'s');
    expect(maya.sent.where((s) => s.envelope.body['s'] == 'sw'), hasLength(1));
    expect(maya.sent.where((s) => !s.sealed && s.envelope.body.containsKey('sw')), isEmpty);
    // It is kept with them, and read back.
    final back = Buddy.fromJson(all[matt]!.byId(maya.keys.id)!.toJson())!;
    expect(back.wallet!['a'], first);
  });

  test('a newer wallet takes its place; an older one sent again, or one whose address was changed on the way, changes nothing', () async {
    final w = VouchWorld(), maya = VouchPort(w, 'maya'), matt = VouchPort(w, 'matt');
    final all = await makeFriends([(maya, matt)]);
    await all[maya]!.sayWallet(chain, first);
    await turn();
    final old = all[matt]!.byId(maya.keys.id)!.wallet!;
    await all[maya]!.sayWallet(chain, second);
    await turn();
    expect(all[matt]!.walletOf(maya.keys.id, chain: chain), second);
    maya.deliver(matt, Envelope(kind: 'buddy', body: {'s': 'sw', 'sw': old}));
    maya.deliver(matt, Envelope(kind: 'buddy', body: {'s': 'me', 'n': 'Maya', 'sw': {...all[matt]!.byId(maya.keys.id)!.wallet!, 'a': first}}));
    await turn();
    expect(all[matt]!.walletOf(maya.keys.id, chain: chain), second);
  });
}
