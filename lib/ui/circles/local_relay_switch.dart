import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../circles/relay_offers.dart';
import '../../l10n/words.dart';
import '../../relay_host/hosting.dart';
import '../../relay_host/relay_stats.dart';

/// The same device choice in a circle and in Settings. The switch reflects
/// intent. Approval and link status are separate, even while the app is offline.
class LocalRelaySwitch extends StatelessWidget {
  const LocalRelaySwitch({super.key, required this.host, required this.offers, required this.room, required this.name});

  final RelayHosting host;
  final RelayOffers offers;
  final String room, name;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String?>(
    valueListenable: offers.switching,
    builder: (context, busy, _) => GlacierSwitch(
      checked: host.circlesChosen.contains(room),
      disabled: busy != null || host.state == HostState.starting,
      ariaLabel: 'Host a relay for {circle}'.tf({'circle': name}),
      onCheckedChange: (enabled) async {
        // The dashboard replaces this row while the first launch is in progress.
        final toasts = GlacierToast.of(context);
        final problem = await offers.setLocalCircle(host, room, enabled);
        if (problem != null) toasts.toast(message: Text(problem.t), tone: GlacierToastTone.danger);
      },
    ),
  );
}

String localRelayStatus(RelayHosting host, HostCircleState state) {
  if (state == HostCircleState.declined) return 'Declined'.t;
  if (host is SharedWithUplinkRelay && (host as SharedWithUplinkRelay).handedAway) {
    return (host as SharedWithUplinkRelay).otherSideRuns ? 'Running in Uplink Relay'.t : "Uplink Relay isn't open".t;
  }
  if (!host.on) return 'Paused in Host Relay'.t;
  if (host.state == HostState.failed) return "Couldn't start".t;
  if (host.state == HostState.starting) return 'Starting…'.t;
  if (host.state == HostState.off) return host.phone || host.limits?.wifiOnly == true ? 'Waiting for Wi-Fi or Ethernet'.t : 'Waiting for a connection'.t;
  if (state == HostCircleState.chosen) return 'Waiting to send offer'.t;
  if (state == HostCircleState.waiting) return 'Waiting for approval'.t;
  return switch (host.viaLink.kind) {
    ViaKind.stays => 'Accepted · Linked'.t,
    ViaKind.linking || ViaKind.off => 'Accepted · Connecting…'.t,
    ViaKind.down => 'Accepted · Reconnecting…'.t,
    ViaKind.refused || ViaKind.linkedOnly => 'Accepted · Link unavailable'.t,
  };
}

String quickRelayHint(bool phone) => phone
    ? 'Runs while you use Uplink on Wi-Fi or Ethernet. Circles share 1 GB of storage and 1 MB/s each way. It slows after 100 GB a month.'.t
    : 'Runs while Uplink is open and online. Circles share 1 GB of storage and 1 MB/s each way. It slows after 100 GB a month.'.t;
