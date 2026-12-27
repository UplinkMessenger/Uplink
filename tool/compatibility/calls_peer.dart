// The only carrier here is the loopback relay. Identities are the same fixed
// test identities in both builds. Devices of one account share its key.
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_routes/carrier.dart' as route;

import 'peer.dart';

Future<void> waitForSignal(String name, bool Function() ready) async {
  final clock = Stopwatch()..start();
  while (!ready()) {
    if (clock.elapsed > const Duration(seconds: 20)) throw StateError('No $name after 20 seconds');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

class SignalPhone implements PeerBook {
  SignalPhone(this.p, {required int account, required int friend}) : keys = _keys(account), other = _keys(friend) {
    final url = Uri.parse(p.url);
    if (url.scheme != 'ws' || url.host != '127.0.0.1' || !url.hasPort) throw ArgumentError('Loopback required');
    HubCarrier.device = p.role * 32;
    hub = HubCarrier(url: p.url, signer: KeysSigner(keys));
    board = Switchboard(me: keys.id, peers: this, carriers: [hub]);
  }
  final Peer p;
  final NetKeys keys, other;
  late final HubCarrier hub;
  late final Switchboard board;

  static NetKeys _keys(int n) => NetKeys.fromScalar(List.generate(32, (i) => n + i));
  route.Peer _peer(NetKeys remote) => route.Peer(id: remote.id, key: NetCrypto.netKey(NetCrypto.conversationKey(keys, remote.public)!));

  late final self = _peer(keys), contact = _peer(other);
  @override
  route.Peer? byId(String id) => id == keys.id
      ? self
      : id == other.id
      ? contact
      : null;
  @override
  // The release's PeerBook only required byId.
  // ignore: override_on_non_overriding_member
  Iterable<route.Peer> get people => [contact];

  Future<void> start() async {
    await hub.start();
    await waitForSignal('local hub sign-in', () => hub.state.value == route.CarrierState.up);
  }
}
