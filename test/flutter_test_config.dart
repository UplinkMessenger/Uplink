// Every test file in test/ runs through here. With FIGMA_DUMP set, the pictures the tests take (run with
// --update-goldens) are written as dumps for Figma instead (test/support/figma_dump.dart), and
// build/shots is left as it is. Without it, nothing changes, but off a Mac (below).
import 'dart:async';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:ghost_messaging/net/net.dart' show Net;
import 'package:ghost_messaging/me/name_chain.dart' show NameChain;

import 'support/core_alarms.dart';
import 'support/test_config_io.dart' if (dart.library.js_interop) 'support/test_config_web.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  configurePlatformTests();
  // test/core/ alone goes by way of the core's own threads.
  core.debugCoreInline = true;
  // Direct's default is the device's kind (on a computer, off on a phone): under a test it is a phone's, whatever machine
  // runs the tests, unless a test says it is a computer (test/net/p2p_net_test.dart).
  Net.debugDirectByDefault = false;
  // Usernames on Monad (lib/me/name_chain.dart) are off under a test, so no lookup reads the real chain: a test of
  // them names its own contract (test/me/name_chain_test.dart).
  NameChain.isOn = false;
  restCoreAlarms();
  await testMain();
}
