/// Using a relay server of one's own: whether one answers at an address, and how the relay in use is named in Settings ›
/// Routes. How to run one is docs/network/self-hosting.md.
///
/// What a relay of one's own does and doesn't reach (said in Settings › Routes and the docs). Since relays talk to
/// each other (docs/network/open-network.md, section 4; lib/net/homes.dart), a friend can be on another relay, where both
/// relays allow it. Usernames, sealed account backups, circles, spaces, calls and invite words still live on the relay
/// they were made on, and reach only people using the same relay. Texts (SMS) don't go through any relay. The
/// Marketplace is always read from Uplink's own relay.
library;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart';

import '../app_core.dart';
import '../relay_host/address.dart';
import 'hub_carrier.dart' show HubRelay;
import 'hub_link.dart';
import 'net.dart';
import 'official_relays.dart';

/// The relay in use, in a line for Settings › Routes.
String relayInUseWords(String hubUrl) {
  if (hubUrl == Net.defaultHub) return 'Uplink\'s relay';
  // One of Uplink's other official relays (official_relays.dart), by its city.
  final official = officialRelayAt(hubUrl);
  if (official != null && !official.home) return 'Uplink\'s relay in ${official.city}';
  // A relay hosted from an app (lib/relay_host): this one's own, or someone else's reached over Direct.
  final hosted = GhostRelayAddress.parse(hubUrl);
  if (hosted != null) return hosted.relay == Net.instance.hostedHere ? 'The relay on this device' : 'A relay in someone\'s app (${hosted.relay.substring(0, 8)}), over Direct';
  final u = Uri.tryParse(hubUrl);
  final host = u == null ? hubUrl : '${u.host}${u.hasPort ? ':${u.port}' : ''}';
  return relayIsHome(hubUrl) ? 'Uplink\'s relay ($host)' : 'Your own relay: $host';
}

/// What came of asking an address whether it is an Uplink relay.
class RelayCheck {
  const RelayCheck.answered(this.took, {this.relay, this.hosted = false, this.asksPass = false, this.place}) : problem = null;
  const RelayCheck.failed(this.problem)
      : took = null,
        relay = null,
        hosted = false,
        asksPass = false,
        place = null;

  /// Where it said it is; null where it said nothing of it.
  final RelayAt? place;

  /// What the relay said of itself (its name, the address it is known by, whether it talks to other relays); null from a
  /// relay from before.
  final HubRelay? relay;

  /// Whether it said it runs in someone's app (lib/relay_host), and whether it asks for a pass phrase: said to the person
  /// before they move there, and the phrase asked for.
  final bool hosted, asksPass;

  /// Why it isn't usable, in words; null where a relay answered.
  final String? problem;

  /// How long it took to answer.
  final Duration? took;

  bool get ok => problem == null;
}

/// How long [checkRelay] gives an address to be reached, and then to answer as a relay, where nothing is in between; a test
/// makes it shorter.
@visibleForTesting
Duration checkRelayWithin = Duration(milliseconds: relaySocketDelays().probe);

/// Asks [url] whether an Uplink relay is there. Nothing about this install is sent to it. It is dialled with [connect]
/// where one is given (a test's stand-in, or another way to a hub), and with [dialHub]'s WebSocket where not.
///
/// [timeout], where none is given: [checkRelayWithin], or through Tor or the VPN as much longer as that way is given
/// ([dialGiven]).
Future<RelayCheck> checkRelay(String url, {Duration? timeout, HubDial? connect}) => AppCore.use((core) async {
      final it = await core.visit(url, timeout ?? dialGiven(url, checkRelayWithin), dial: connect);
      if (it.why case final why?) return RelayCheck.failed(notRelayWords(why, it.said));
      return RelayCheck.answered(Duration(milliseconds: it.took), relay: HubRelay.of(it.relay), hosted: it.hosted, asksPass: it.asksPass, place: it.place);
    });

/// Why no relay answered at an address, in words to show. [said]: why it could not be reached, where the platform had words
/// for that.
String notRelayWords(RelayWhy why, String? said) => switch (why) {
      RelayWhy.unreached when (said ?? '').isEmpty => 'Nothing answered there in time.',
      RelayWhy.unreached => 'Couldn\'t connect: ${_short(said!)}',
      RelayWhy.full => doorFullWords,
      RelayWhy.wrongRelay => wrongRelayWords,
      _ => 'A server answered there, but not as an Uplink relay.',
    };

/// Its first line, 120 characters at most.
String _short(String why) {
  final line = why.split('\n').first.trim();
  return line.length > 120 ? '${line.substring(0, 120)}…' : line;
}
