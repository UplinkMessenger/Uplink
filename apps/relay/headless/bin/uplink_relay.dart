import 'dart:io';

import 'package:uplink_relay_headless/cli.dart';

/// `uplink-relay`: Uplink Relay with no window (docs/CIRCLE_RELAYS.md, section 9), for a server with no screen.
/// Built with `dart build cli -t bin/uplink_relay.dart -o build/cli` (apps/relay/README.md).
Future<void> main(List<String> argv) async {
  exitCode = await runHeadlessCli(argv);
}
