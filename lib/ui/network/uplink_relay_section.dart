import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart' show GlacierToastTone;
import 'package:uplink_core/uplink_core.dart' as core;

import '../../art/app_icon.dart';
import '../../desktop/platform.dart' show MacPlatform;
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../platform_info.dart';
import '../../relay_host/hosting.dart';
import '../../sms.dart';
import '../common/navigation.dart' show toast;

/// Where Uplink Relay is downloaded, and the page saying how to run the relay on a server (website/docs/pages/host-relay.html;
/// UplinkMessenger/relay-app's tool/release/release.mjs --publish puts the files there).
const uplinkRelayDownload = 'https://uplinkmessenger.com/uplink-relay-mac.dmg';
const uplinkRelayServerDocs = 'https://uplinkmessenger.com/docs/host-relay/#server';

/// Settings › Host Relay › Uplink Relay: the relay on this computer moved to Uplink Relay, which keeps it running
/// with Uplink closed, and back; Uplink Relay downloaded where it isn't installed; and the server program, for a
/// computer with no
/// screen. On a computer only: a phone keeps its relay in the app.
class UplinkRelaySection extends StatefulWidget {
  const UplinkRelaySection({super.key, required this.host, this.installed, this.open, this.openLink});

  final ManagedRelay host;

  /// Whether Uplink Relay is installed; the Mac's Applications folders unless a test says.
  final bool Function()? installed;

  /// Opens Uplink Relay; `open -a` unless a test gives its own.
  final Future<void> Function()? open;

  /// Opens a web address in the browser; the system's unless a test gives its own.
  final Future<bool> Function(String url)? openLink;

  /// Shown at all: on a computer, for the relay on this device.
  static bool shownFor(ManagedRelay? host) => core.hostingCanTransfer(
        browser: Sms.browser,
        mac: PlatformInfo.isMacOS,
        windows: PlatformInfo.isWindows,
        linux: PlatformInfo.isLinux,
        allowed: host is SharedWithUplinkRelay && (host as SharedWithUplinkRelay).mayHandOver,
      );

  /// Uplink Relay in one of the Mac's Applications folders.
  static bool installedOnMac() {
    final home = PlatformInfo.environment['HOME'] ?? '';
    return Directory('/Applications/Uplink Relay.app').existsSync() || (home.isNotEmpty && Directory('$home/Applications/Uplink Relay.app').existsSync());
  }

  /// Open Uplink Relay on a Mac. An unsuccessful `open -a` exits normally
  /// with a nonzero status, even though the helper never started.
  static Future<void> openApp({Future<ProcessResult> Function(String, List<String>) run = Process.run}) async {
    const args = ['-a', 'Uplink Relay'];
    final result = await run('open', args);
    if (result.exitCode != 0) throw ProcessException('open', args, 'Uplink Relay failed to start', result.exitCode);
  }

  /// A failed launch leaves the relay assigned to Uplink Relay. Tell the
  /// owner so they can retry or switch hosting back to this app.
  static Future<void> Function() launcher(BuildContext context, Future<void> Function()? open) => () async {
    try {
      await (open ?? openApp)();
    } catch (_) {
      if (context.mounted) toast(context, 'Uplink Relay isn\'t open'.t, tone: GlacierToastTone.danger);
    }
  };

  @override
  State<UplinkRelaySection> createState() => _UplinkRelaySectionState();
}

class _UplinkRelaySectionState extends State<UplinkRelaySection> {
  bool _busy = false;

  bool get _installed => (widget.installed ?? UplinkRelaySection.installedOnMac)();

  Future<void> Function() get _openRelay => UplinkRelaySection.launcher(context, widget.open);

  Future<void> _link(String url) async => (widget.openLink ?? MacPlatform.openLink)(url);

  Future<void> _move(bool toUplinkRelay) async {
    final host = widget.host;
    if (host is! SharedWithUplinkRelay || _busy) return;
    setState(() => _busy = true);
    try {
      // Finish the handoff even if the owner leaves Settings while we stop.
      final launch = toUplinkRelay ? _openRelay : null;
      await (host as SharedWithUplinkRelay).runIn(uplinkRelay: toUplinkRelay);
      if (launch != null) await launch();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget icon(LucideIcon i) => AppIcon(i, size: 18);
    return ListenableBuilder(
      listenable: widget.host,
      builder: (context, _) {
        final shared = widget.host as SharedWithUplinkRelay;
        final mac = PlatformInfo.isMacOS;
        final action = core.hostingTransfer(mac: mac, installed: mac && _installed, away: shared.handedAway);
        return PaneSection(
          key: const ValueKey('uplink-relay'),
          title: 'Uplink Relay',
          description: mac ? const Tr('Keeps the relay running with Uplink closed, from the menu bar. Same key, folder and choices: your circles notice nothing.') : const Tr('Uplink Relay isn\'t out for this computer yet. On a computer that stays on, run the server program instead.'),
          children: [
            if (action == core.HostingTransfer.away || action == core.HostingTransfer.open) ...[
              SettingRow(key: const ValueKey('uplink-relay-runs'), icon: icon(Lucide.check), label: 'Uplink Relay runs it', hint: const Tr('It keeps going with Uplink closed.')),
              if (action == core.HostingTransfer.open) SettingRow(key: const ValueKey('uplink-relay-open'), icon: icon(Lucide.externalLink), label: 'Open Uplink Relay', onPress: () => unawaited(_openRelay())),
              SettingRow(key: const ValueKey('uplink-relay-back'), icon: icon(Lucide.undo2), label: 'Run it in Uplink instead', hint: const Tr('Uplink takes it back at once.'), disabled: _busy, onPress: () => unawaited(_move(false))),
            ] else if (action == core.HostingTransfer.move)
              SettingRow(key: const ValueKey('uplink-relay-move'), icon: icon(Lucide.arrowRight), label: 'Run it in Uplink Relay', hint: const Tr('Uplink hands it over and Uplink Relay opens in the menu bar.'), disabled: _busy, onPress: () => unawaited(_move(true)))
            else if (action == core.HostingTransfer.download)
              SettingRow(key: const ValueKey('uplink-relay-download'), icon: icon(Lucide.download), label: 'Download Uplink Relay', hint: const Tr('For a Mac with Apple silicon. Drag it to Applications, then come back here to move the relay to it.'), onPress: () => unawaited(_link(uplinkRelayDownload))),
            SettingRow(key: const ValueKey('uplink-relay-server'), icon: icon(Lucide.globe), label: 'On a server', hint: const Tr('Linux or a Mac with no screen, behind a home router too: the server program, paired from here.'), onPress: () => unawaited(_link(uplinkRelayServerDocs))),
          ],
        );
      },
    );
  }
}
