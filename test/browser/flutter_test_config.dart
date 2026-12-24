// The native runner's file-based image comparator cannot run in a browser.
import 'dart:async';

import 'package:ghost_messaging/net/net.dart' show Net;
import 'package:ghost_messaging/wallet/chains.dart' show OwnChain;

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  Net.debugDirectByDefault = false;
  OwnChain.names = null;
  await testMain();
}
