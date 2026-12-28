import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/net/official_relays.dart';
import 'package:uplink_routes/carrier.dart';

import '../live/friends_live_kit.dart';
import '../support/hub_pair.dart';

void main() {
  setUpAll(friendsSetUpAll);
  test('the live friend fixture can attach its switchboard and sign in before any peers are known', () async {
    final memory = MemoryHub();
    final relay = OfficialRelay((code: 'loc', city: 'Local', country: 'ZZ', lat: 0.0, lon: 0.0, hub: memory.url, mesh: 'https://memory.test/mesh'));
    final device = await LiveFriend.up(relay, dial: memory.dial, claim: false);
    expect(memory.dialled, [memory.url]);
    expect(device.hub.state.value, CarrierState.up);
    expect(device.people, isEmpty);
  });

  test('closing the fixture keeps the conversation before its core is disposed', () async {
    final memory = MemoryHub();
    final relay = OfficialRelay((code: 'loc', city: 'Local', country: 'ZZ', lat: 0.0, lon: 0.0, hub: memory.url, mesh: 'https://memory.test/mesh'));
    final device = await LiveFriend.up(relay, dial: memory.dial, claim: false);
    await device.chats.callNote('@river', 'Earlier call', DateTime.now().millisecondsSinceEpoch, out: false);
    await device.close();
    final again = await LiveFriend.reopen(device, relay);
    expect(again.said('@river'), [('Earlier call', false)]);
  });
}
