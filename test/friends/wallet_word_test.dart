import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:uplink_crypto/signer.dart';

import '../support/stardust_relay.dart';
import '../support/vouch_world.dart';
import '../support/wallet_harness.dart';

/// A friend's signed word for which wallet is theirs, from one install to the next: told sealed, once it is the account's
/// and this device's own. What else is no word of theirs is tested with the rules (native/core/src/signed/tests.rs).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => Me.instance.seedChain(null));

  test('friends are told, sealed and once, and know it for theirs', () async {
    final w = VouchWorld(), maya = VouchPort(w, 'maya'), matt = VouchPort(w, 'matt');
    final all = await makeFriends([(maya, matt)]);
    String? known(int chain) => all[matt]!.walletOf(maya.keys.id, chain: chain);
    void linkedTo(String? address, {int balance = 0}) => Me.instance.seedChain({'chain': 10143, 'token': StardustRelay.token, 'wallet': address, 'balance': balance});
    linkedTo('0x${'1' * 40}');

    final own = Wallet(seat: maya.seat, config: testConfig, vault: MemoryVault(), words: () async => 'test test test test test test test test test test test junk'.split(' '), write: (_, _) async => false);
    addTearDown(own.shut);
    final stardust = StardustV2(api: maya.payments.api(KeysSigner(maya.keys)), wallet: own)..watch();
    addTearDown(stardust.dispose);
    await own.load();
    await w.carry();
    expect(known(10143), isNull, reason: 'another wallet is the account\'s');

    linkedTo(StardustRelay.holder);
    await w.carry();
    linkedTo(StardustRelay.holder, balance: 5);
    await w.carry();
    expect(known(10143), StardustRelay.holder);
    expect(known(143), isNull, reason: 'another chain\'s');
    expect(maya.sent.where((s) => s.envelope.body['s'] == 'sw'), hasLength(1));
    expect(maya.sent.where((s) => !s.sealed && s.envelope.body.containsKey('sw')), isEmpty);
    // It is kept with them, and read back.
    expect(Buddy.fromJson(all[matt]!.byId(maya.keys.id)!.toJson())!.wallet!['a'], StardustRelay.holder);
  });
}
