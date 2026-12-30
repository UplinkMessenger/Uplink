import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/wallet/rpc.dart';
import 'package:uplink_crypto/crypto.dart';

/// Historical signatures and proofs are replayed in the Rust fixture suite.
/// Neither a relay nor an old profile can turn the retired registry back on.
void main() {
  final straight = ChainRpc.straight;
  late _Counting signer;
  late Me m;
  late List<Map<String, Object?>> requests;
  late int reads;
  final name = Me.nameKeyOf('matt');
  var network = 143;
  var holder = true;
  var claimed = '';
  setUp(() async {
    requests = [];
    reads = 0;
    claimed = name;
    signer = _Counting(NetKeys.generate());
    m = Me.forTest();
    await m.start(
      MemoryMeStore()..set('me_username', 'matt'),
      ValueNotifier(0),
      () => null,
    );
    m.nameSigner = signer;
    m.asking = (request) async {
      requests.add(request);
      if (request['dir'] == 'name') {
        return {
          'dir': 'name',
          'k': claimed,
          'n': 'matt',
          'chain': {
            'chainId': network,
            'contract': '0x012a2b1770c26b3134190013f3326d9935745407',
            'on': holder,
            'nonce': 4,
            'ready': !holder,
          },
        };
      }
      return {'dir': 'released', 'ok': true};
    };
    ChainRpc.straight = (_, _) async {
      reads++;
      throw StateError('retired registry');
    };
  });
  tearDown(() {
    ChainRpc.straight = straight;
    expect(reads, 0);
    expect(signer.signed, 0);
    expect(
      requests.where((r) => r['dir'] == 'name-chain' || r.containsKey('chain')),
      isEmpty,
    );
  });

  for (final id in [10143, 143]) {
    for (final held in [false, true]) {
      for (final other in [false, true]) {
        test(
          'no registry signatures or background reads on $id, held $held, mismatched name $other',
          () async {
            network = id;
            holder = held;
            if (other) claimed = Me.nameKeyOf('maya');
            expect(await m.heldName(), claimed);
            expect(requests.where((r) => r['dir'] == 'name'), hasLength(1));
            expect(m.ownChain, isNull);
            await m.releaseUsername();
            expect(requests.where((r) => r['dir'] == 'release'), hasLength(1));
          },
        );
      }
    }
  }

  test(
    'directory lookup returns the free identity and respects contested names',
    () async {
      final alice = NetKeys.generate();
      m.asking = (r) async => {
        'dir': 'whois',
        'name': 'matt',
        'id': alice.id,
        'key': base64Encode(alice.public),
      };
      expect((await m.whois('matt'))?.id, alice.id);
      m.asking = (r) async => {
        'dir': 'whois',
        'name': 'maya',
        'contested': true,
        'old': alice.id,
        'claims': const [],
      };
      expect(await m.whois('maya'), isNull);
      expect(m.ownChain, isNull);
    },
  );
}

/// A signer that counts what it signs.
class _Counting extends KeysSigner {
  _Counting(super.keys);
  int signed = 0;
  @override
  Future<Uint8List> sign(List<int> message) {
    signed++;
    return super.sign(message);
  }
}
