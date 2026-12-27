/// Circle relays in the circle's members list (docs/network/circle-relays.md, section 3; lib/circles/circle_relays.dart): the
/// owner or an admin sees each offer waiting, "Ana offered a circle relay: 20 GB, up to 5 MB/s", with Accept and
/// Decline, quiet above the list as a moved admin's ask is; everyone sees which relays serve the circle, under their
/// own heading below the people, each named by its host and never by an address. The host, the owner or an admin
/// presses one to withdraw it.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../circles/circles.dart';
import '../../circles/relay_offers.dart';
import '../../kit/settings_kit.dart' show settingsRowSurface;
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../net/net.dart' show Net;
import '../../relay_host/hosting.dart';
import '../common/common.dart' show Choice, showChoices, toast;
import '../shell/drawer_head.dart';
import 'local_relay_switch.dart';
import 'new_circle.dart' show circlePeople;

/// "20 GB, up to 5 MB/s": what a relay offers, in words. The faster of up and down is said; with neither capped, the
/// disk alone.
String relayLimitsLine(int disk, int up, int down) {
  final rate = math.max(up, down);
  final size = relaySize(disk);
  return rate == 0 ? size : '{size}, up to {rate}/s'.tf({'size': size, 'rate': relaySize(rate)});
}

/// A size in whole units where it is one ("20 GB", "5 MB"), else to one place ("1.5 GB").
String relaySize(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1000 && i < units.length - 1) {
    v /= 1000;
    i++;
  }
  final whole = (v - v.roundToDouble()).abs() < 0.05;
  return '${whole ? v.round() : v.toStringAsFixed(1)} ${units[i]}';
}

/// The name of [id] in [c], as the members list has it: "You" for this device's person, "Someone" where unknown.
String _hostName(Circle c, String id) {
  final people = circlePeople(c);
  final i = core.screenPersonIndex([for (final p in people) p.id], id);
  final p = i == null ? null : people[i];
  if (p == null || p.name.isEmpty) return 'Someone'.t;
  return p.me ? 'You'.t : ownWords(p.name);
}

/// What sits above [c]'s members: the offers waiting for its owner or an admin. Empty for anyone else.
List<Widget> circleRelayOffers(Circle c) {
  final relays = Circles.instance.relays;
  if (!relays.mayGrant(c)) return const [];
  return [for (final o in relays.waiting(c)) CircleRelayOfferCard(key: ValueKey('circle-relay-offer-${o.relay}'), circle: c, offer: o)];
}

/// Members can offer this device even if nobody else has offered a relay yet.
List<Widget> circleRelayRows(BuildContext context, Circle c, {RelayHosting? localHost}) {
  final t = context.tokens;
  final live = Circles.instance.relaysOf(c);
  final host = localHost ?? Net.instance.relayHost;
  if (live.isEmpty && host == null) return const [];
  return [
    Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t.space(2), t.space(2), t.space(2), 0),
      child: DrawerHeading(live.isEmpty ? 'Circle relays'.t : 'Circle relays — {count}'.tf({'count': '${live.length}'})),
    ),
    if (host != null) CircleHostRow(circle: c, host: host, offers: RelayOffers.instance),
    for (final r in live) CircleRelayRow(key: ValueKey('circle-relay-${r.relay}'), circle: c, relay: r, localHost: localHost),
    SizedBox(height: t.space(3)),
  ];
}

class CircleHostRow extends StatelessWidget {
  const CircleHostRow({super.key, required this.circle, required this.host, required this.offers});
  final Circle circle;
  final RelayHosting host;
  final RelayOffers offers;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final room = roomHashOf(circle);
    return ListenableBuilder(
      listenable: Listenable.merge([host, offers.circles.relays, offers.switching]),
      builder: (context, _) {
        final selected = host.circlesChosen.contains(room);
        final hint = switch ((selected, host.setUp)) {
          _ when offers.switching.value == room => 'Updating…'.t,
          (true, _) => localRelayStatus(host, offers.stateOf(host, room)),
          (false, false) => quickRelayHint(host.phone),
          _ when !host.on && host.circlesChosen.isNotEmpty => 'Paused in Host Relay'.t,
          _ => 'Uses the limits in Host Relay.'.t,
        };
        final toggle = localRelaySwitch(context, key: const ValueKey('circle-host-switch'), host: host, offers: offers, room: room, name: circle.name);
        return GlacierPressable(
          // The switch keeps the keyboard's focus and its own name for a screen reader.
          canRequestFocus: false,
          excludeSemantics: true,
          haptic: HapticKind.selection,
          onPressed: toggle.disabled ? null : () => toggle.onCheckedChange!(!selected),
          builder: (context, state) => settingsRowSurface(context, state, Padding(
            padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(2)),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Host on this device'.t, style: pageText(t, t.fontSize('sm'), weight: 'medium')),
                Text(hint, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2'))),
                if (!selected && !offers.circles.relays.mayGrant(circle))
                  Text('Needs admin approval.'.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2'))),
              ])),
              SizedBox(width: t.space(2)),
              toggle,
            ]),
          )),
        );
      },
    );
  }
}

/// An offer waiting for the owner or an admin: who offered what, Accept and Decline.
class CircleRelayOfferCard extends StatelessWidget {
  const CircleRelayOfferCard({super.key, required this.circle, required this.offer});
  final Circle circle;
  final CircleRelayOffer offer;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final relays = Circles.instance.relays;
    Widget action(String key, String words, Future<bool> Function() run, {bool strong = false}) => GlacierPressable(
          key: ValueKey(key),
          onPressed: () => unawaited(run()),
          semanticLabel: words,
          builder: (context, state) => Padding(
            padding: EdgeInsetsDirectional.fromSTEB(0, t.space(1), t.space(4), t.space(1)),
            child: Text(words, style: pageText(t, t.fontSize('sm'), weight: strong ? 'bold' : 'regular', color: t.color(state.pressed ? 'app-ink-3' : (strong ? 'app-ink' : 'app-ink-2')))
                .copyWith(decoration: state.focused ? TextDecoration.underline : null)),
          ),
        );
    final line = '{host} offered a circle relay: {limits}'.tf({'host': _hostName(circle, offer.by), 'limits': relayLimitsLine(offer.disk, offer.up, offer.down)});
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t.space(2), t.space(1), t.space(2), t.space(3)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: EdgeInsetsDirectional.only(top: 2, end: t.space(2)), child: AppIcon(Lucide.hardDrive, size: 16, color: t.color('app-ink-2'))),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(line, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
            SizedBox(height: t.space(1)),
            Wrap(children: [
              action('circle-relay-accept', 'Accept'.t, () => relays.accept(circle, offer.relay), strong: true),
              action('circle-relay-decline', 'Decline'.t, () => relays.withdraw(circle, offer.relay)),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// A relay serving the circle: its host's relay, what it gives, and (for its host, the owner or an admin) a press to
/// withdraw it.
class CircleRelayRow extends StatelessWidget {
  const CircleRelayRow({super.key, required this.circle, required this.relay, this.localHost});
  final Circle circle;
  final CircleRelay relay;
  final RelayHosting? localHost;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final circles = Circles.instance;
    final me = circles.signer?.id;
    core.ScreenCircleRelay plan([String? local]) => core.screenCircleRelay(
      me: me, host: relay.host, relay: relay.relay, grant: circles.relays.mayGrant(circle), local: local,
    );
    final access = plan();
    final mine = access.mine, may = access.withdraw;
    final name = relay.host.isEmpty ? 'A member\'s relay'.t : (mine ? 'Your relay'.t : '{host}\'s relay'.tf({'host': _hostName(circle, relay.host)}));
    void menu() => showChoices(context, title: name, choices: [
          Choice('Withdraw relay', Lucide.unlink, () async {
            // Clear this host's saved selection too, or the next sync offers it again.
            final host = localHost ?? Net.instance.relayHost;
            if (host != null && plan(host.relayId).local) {
              final problem = await RelayOffers.instance.setLocalCircle(host, roomHashOf(circle), false);
              if (!context.mounted) return;
              // The local switch can be saved while disconnected. A signed grant can still be active.
              final listed = core.screenPersonIndex([for (final r in circles.relaysOf(circle)) r.relay], relay.relay) != null;
              final result = listed ? 'Hosting switched off for this circle. The relay is still listed.'.t : 'Relay withdrawn'.t;
              toast(context, problem?.t ?? result, tone: problem == null ? GlacierToastTone.neutral : GlacierToastTone.danger);
              return;
            }
            final ok = await circles.relays.withdraw(circle, relay.relay);
            if (context.mounted) {
              toast(context, ok ? 'Relay withdrawn'.t : "Couldn't withdraw the relay. Try again.".t,
                  tone: ok ? GlacierToastTone.neutral : GlacierToastTone.danger);
            }
          }, danger: true),
        ]);
    return GlacierPressable(
      onPressed: may ? menu : null,
      semanticLabel: '$name, ${relayLimitsLine(relay.disk, relay.up, relay.down)}',
      builder: (context, s) => Container(
        decoration: BoxDecoration(color: s.pressed ? t.color('app-paper-3') : null, borderRadius: BorderRadius.circular(t.radius('sm'))),
        padding: EdgeInsetsDirectional.fromSTEB(t.space(2), t.space(2), t.space(2), t.space(2)),
        child: Row(children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: t.color('app-paper-3')),
            child: AppIcon(Lucide.hardDrive, size: 16, color: t.color('app-ink-2')),
          ),
          SizedBox(width: t.space(3)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'medium')),
              Text(relayLimitsLine(relay.disk, relay.up, relay.down), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
            ]),
          ),
        ]),
      ),
    );
  }
}
