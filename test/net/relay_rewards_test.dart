import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/net/relay_rewards.dart';
import 'package:uplink_crypto/signer.dart' show NetSigner;

class _Signer implements NetSigner {
  @override
  String get id => 'me';

  @override
  Uint8List get publicKey => Uint8List.fromList([7, 11, 255, 123]);

  @override
  Future<Uint8List> sign(List<int> message) async {
    expect(utf8.decode(message), startsWith('ghost-files v1\nPOST\n/proxy/rewards/claim\n449\n'));
    return Uint8List.fromList([248, 255, 12, 5]);
  }
}

/// Stardust for running a relay, as the app asks Uplink's relay for it (lib/net/relay_rewards.dart). A relay with
/// its rewards off has no /rewards: the address falls through to its plain page, which says 200 with no JSON, and is
/// read as not paying yet, never as "said 200".
void main() {
  RelayRewards answering(int status, String body) => RelayRewards(
        base: Uri.parse('https://gogho.st'),
        transport: (method, url, headers, sent, {required most}) async => (status: status, headers: const <String, String>{}, body: Uint8List.fromList(utf8.encode(body))),
      );
  Future<String> said(RelayRewards r) async {
    try {
      await r.list();
      return 'listed';
    } on RewardsError catch (e) {
      return '$e';
    }
  }

  test('a claim uses the signed path, headers and limit at the chosen service', () async {
    expect(rewardsServiceFor(browser: false).base, 'https://deepspaceshipping.co/rewards');
    final requests = <String>[];
    final rewards = RelayRewards(
      base: Uri.parse('https://relay.test/proxy/rewards?region=one'),
      now: () => DateTime.fromMillisecondsSinceEpoch(449),
      transport: (method, url, headers, body, {required most}) async {
        requests.add('$method $url');
        expect(most, 256 * 1024);
        expect(headers, {'content-type': 'application/json', 'x-ghost-key': 'Bwv/ew==', 'x-ghost-time': '449', 'x-ghost-sig': '+P8MBQ=='});
        expect(jsonDecode(utf8.decode(body)), {'hub': 'wss://example.test/hub'});
        return (status: 200, headers: const <String, String>{}, body: Uint8List.fromList(utf8.encode('{}')));
      },
    );
    await rewards.claim(hub: ' wss://example.test/hub ', signer: _Signer());
    expect(requests, ['POST https://relay.test/proxy/rewards/claim?region=one']);
  });

  test('a relay without rewards, by a 404 or by its plain page, doesn\'t pay yet', () async {
    expect(await said(answering(404, 'not found')), contains('doesn\'t pay for relays yet'));
    expect(await said(answering(200, 'Ghost Messaging relay')), contains('doesn\'t pay for relays yet'));
  });

  test('anything else is said as it came', () async {
    expect(await said(answering(502, '<html>Bad gateway</html>')), contains('said 502'));
    expect(await said(answering(429, '{"err":"Slow down."}')), contains('Slow down.'));
  });

  test('with relay proofs, the rules say the quorum and each relay how many saw it up', () async {
    final got = await answering(200, jsonEncode({
      'rules': {'daily': 20, 'proofs': true, 'quorum': 3},
      'relays': [
        {'relay': 'aa', 'host': 'a.example', 'seen': 4},
        {'relay': 'bb', 'host': 'b.example'},
      ],
    })).list();
    expect(got.rules.proofs, isTrue);
    expect(got.rules.quorum, 3);
    expect([for (final r in got.relays) r.seen], [4, null]);
    final before = await answering(200, jsonEncode({'rules': {'daily': 20}, 'relays': []})).list();
    expect(before.rules.proofs, isFalse, reason: 'a relay from before proofs');
  });
}
