// The native runner's file-based image comparator cannot run in a browser.
import 'dart:async';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:ghost_messaging/net/net.dart' show Net;
import 'package:ghost_messaging/me/name_chain.dart' show NameChain;

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // As the app does before its first screen (lib/web/app.dart). node native/core/web/build.mjs test/browser puts it here.
  await core.open();
  Net.debugDirectByDefault = false;
  NameChain.isOn = false;
  await testMain();
}
