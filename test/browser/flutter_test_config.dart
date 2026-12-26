// The native runner's file-based image comparator cannot run in a browser.
import 'dart:async';

import 'package:ghost_messaging/core/core.dart' as core;
import 'package:ghost_messaging/net/net.dart' show Net;
import 'package:ghost_messaging/wallet/chains.dart' show OwnChain;

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // As the app does before its first screen (lib/web/app.dart). node tool/build/build-core-web.mjs --tests puts it here.
  await core.open();
  Net.debugDirectByDefault = false;
  OwnChain.names = null;
  await testMain();
}
