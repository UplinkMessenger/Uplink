import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show HubCarrier;
import 'package:ghost_messaging/net/net.dart' show Net;
import 'package:ghost_relay/handles.dart' show Handles;
import 'package:ghost_relay/hub.dart' show Hub;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/signer.dart';

import 'hub_pair.dart';

/// Run the authenticated profile protocol against an in-memory relay. The
/// server supplies the linked names and echoes only the signed-in identity.
class UsernameDirectory extends Handles {
  UsernameDirectory(this.selected, List<String> aliases) : aliases = [...aliases];
  String selected;
  final List<String> aliases;
  final changes = <String>[];

  @override
  Future<void> said(String id, Map message, [void Function(Map<String, Object?>)? asking, String? key, String place = '']) async {
    if (message['dir'] != 'displayAs') return super.said(id, message, asking, key, place);
    final op = message['op'] as String;
    changes.add(op);
    if (op == 'add' && !aliases.contains(message['name'])) aliases.add(message['name'] as String);
    if (op == 'set') {
      final name = message['name'] as String;
      if (name.isEmpty || aliases.contains(name)) selected = name;
    }
    asking!({'dir': 'displayAs', 'displayId': message['displayId'], 'ok': true, 'id': id, 'names': aliases, 'selected': selected});
  }

  Future<void> until(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 200 && !ready(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(ready(), isTrue, reason: 'Directory requests: $changes');
  }
}

Future<void> withUsernameDirectory(
  WidgetTester tester,
  Future<void> Function(UsernameDirectory directory) body, {
  NetSigner? identity,
  String original = 'robin',
  String selected = 'maya',
  List<String> aliases = const ['maya'],
}) async {
  final directory = UsernameDirectory(selected, aliases)..load();
  final relay = MemoryHub(Hub(handles: directory));
  final me = Me.instance;
  final hub = HubCarrier(url: Net.defaultHub, dial: relay.dial, signer: identity ?? KeysSigner(NetKeys.generate()));
  final routes = ChangeNotifier();
  final store = MemoryMeStore()
    ..set('acct_address', 'account')
    ..set('me_username', original);
  try {
    await hub.start();
    await me.start(store, routes, () => hub);
    me.wake();
    await directory.until(tester, () => directory.changes.isNotEmpty && (me.displayAs ?? '') == selected);
    await body(directory);
  } finally {
    await tester.pumpWidget(const SizedBox());
    await me.start(MemoryMeStore(), ValueNotifier(0), () => null);
    routes.dispose();
    await hub.stop();
    relay.hub.stop();
    await hub.core.end();
  }
}
