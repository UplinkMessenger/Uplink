import 'dart:io';
import '../app_core.dart';
import '../platform_info.dart';

import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import 'link/link.dart';
import 'remote.dart';
import 'store.dart';
import 'updates.dart';
import '../site.dart';

/// Where the relay would be once it is on a server (docs/app/desktop.md): the address the wizard starts with.
const defaultRelay = 'wss://$backendHost/relay';

/// The Mac app's own parts, handed down to its screens: the link to the phone, what answers the phone's screens,
/// and what is kept on this Mac.
class DeskScope extends InheritedWidget {
  const DeskScope({super.key, required this.link, required this.calls, required this.store, this.envPeers = const [], this.updates, this.relaunch, required super.child});
  final PhoneLink link;

  /// What opens the app again in place of restarting it (restartApp), for a test.
  final Future<void> Function()? relaunch;
  final LinkCalls calls;
  final DeskStore store;

  /// The app's own updates (lib/desktop/updates.dart); null where it looks for none (a test, `GHOST_DESK_UPDATES=off`).
  final MacUpdates? updates;

  /// Addresses for the phone given as the app was started (GHOST_DESK_PEERS), kept beside one given in Settings.
  final List<Peer> envPeers;

  static DeskScope of(BuildContext context) => context.getInheritedWidgetOfExactType<DeskScope>()!;

  @override
  bool updateShouldNotify(DeskScope old) => false;
}

/// Whether a relay answers at [relay]: asked the way a browser would, where the relay says what it is.
Future<bool> relayAnswers(String relay) async {
  final uri = Uri.tryParse(relay.trim());
  if (uri == null) return false;
  final probe = core.deskProbe(scheme: uri.scheme, host: uri.host, path: uri.path);
  if (probe == null) return false;
  final timeout = Duration(seconds: probe.timeout);
  final client = HttpClient()..connectionTimeout = Duration(seconds: probe.connect);
  try {
    final request = await client.getUrl(uri.replace(scheme: probe.scheme, path: probe.path)).timeout(timeout);
    final response = await request.close().timeout(timeout);
    final body = await response.take(1).map(String.fromCharCodes).join().timeout(timeout);
    return core.smsRelayAnswer(response.statusCode, body);
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

/// Set for a copy of the app that the app opened itself, in place of the one closing (GMFB-47): Windows' and Linux's
/// runners keep one window of the app on a computer, and let this one start while the other is still there.
const startedAgain = 'GHOST_DESK_AGAIN';

/// Opens this app afresh and closes this copy: how a computer moves between using no phone and using a linked one,
/// since what answers the screens is chosen as it starts (lib/desktop/main.dart). A test passes [relaunch].
Future<void> restartApp({Future<void> Function()? relaunch}) async {
  await AppCore.beforeExit();
  if (relaunch != null) return relaunch();
  final command = core.deskRestart(PlatformInfo.resolvedExecutable, PlatformInfo.isMacOS);
  if (command != null) {
    await Process.start(command.program, command.args,
        environment: PlatformInfo.isMacOS ? null : const {startedAgain: '1'}, mode: ProcessStartMode.detached);
  }
  exit(0);
}
