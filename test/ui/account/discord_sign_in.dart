// The browser's completion now reaches the profile through its core-owned hub link.
// Only the remote Discord service is simulated. The hub, link and profile are real.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show HubCarrier, KeysSigner;
import 'package:ghost_relay/handles.dart' show Handles;
import 'package:ghost_relay/hub.dart' show Hub;
import 'package:uplink_crypto/crypto.dart' show NetKeys;
import 'package:uplink_routes/carrier.dart' show CarrierState;

import '../../support/hub_pair.dart';

class DiscordSignIn extends Handles {
  DiscordSignIn(this.url);
  final String url;
  late void Function(Map<String, Object?>) _send;

  @override
  Map<String, String> get ways => {'discord': 'signin'};

  @override
  Future<void> said(String id, Map message, [void Function(Map<String, Object?>)? asking, String? key, String place = '']) async {
    if (message['dir'] == 'link' && message['p'] == 'discord') {
      _send = asking!;
      _send({'dir': 'link', 'p': 'discord', 'url': url});
      return;
    }
    await super.said(id, message, asking, key, place);
  }

  void completeLink({required String handle, required String key, required Map<String, String> about}) {
    _send({'dir': 'linked', 'p': 'discord', 'handle': handle, 'k': key, 'about': about});
  }

  Future<void> connect(Me me) async {
    load();
    final memory = MemoryHub(Hub(handles: this));
    final hub = HubCarrier(url: memory.url, signer: KeysSigner(NetKeys.generate()), dial: memory.dial);
    addTearDown(memory.hub.stop);
    addTearDown(hub.stop);
    final routes = ChangeNotifier();
    addTearDown(routes.dispose);
    await hub.start();
    await _until(() => hub.state.value == CarrierState.up);
    me.ready = false;
    me.ways = {};
    await me.start(MemoryMeStore(), routes, () => hub);
    me.wake();
    await _until(() => me.ready && me.ways['discord'] == 'signin');
  }

  Future<void> _until(bool Function() ready) async {
    for (var i = 0; i < 1000 && !ready(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(ready(), isTrue);
  }
}
