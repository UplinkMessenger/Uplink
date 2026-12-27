import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/shared_choices.dart';
import 'package:ghost_messaging/account/shared_parts.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/plugins/portable_sync.dart' show PortableTopic;

Future<Future<void> Function()> choices(HubCarrier hub, MemoryMeStore store, AppState app, String device) async {
  final routes = ChangeNotifier();
  final me = Me.forTest();
  hub.core.keepAccount(store, of: me);
  await me.start(store, routes, () => hub, core: hub.core);
  final shared = SharedChoices(app, {PortableTopic.packs: sharedLook(app)}, seat: hub.core)..start();
  me.onSharedChoices = shared.soon;
  me.wake();
  for (var i = 0; !me.syncV2 && i < 300; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  expect(me.syncV2, isTrue);
  expect(await shared.sync(), isNull);
  return () async {
    me.onSharedChoices = null;
    await shared.stop();
    routes.dispose();
  };
}

Future<void> closeAccountHub(HubCarrier hub) => hub.dispose();
