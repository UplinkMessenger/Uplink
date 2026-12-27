/// The relays that circles keep, where the app goes while none of Uplink's answers (native/core/src/net/fallback.rs;
/// docs/network/circle-relays.md, section 6). The core moves there and back; this shows where it is, asks the person before a
/// circle's relay is reached straight from this device, and dials one relay over another.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';

import '../app_core.dart';
import '../circles/circles.dart' show Circles, roomHashOf;
import '../relay_host/direct_link.dart';
import 'hub_link.dart';
import 'net.dart';

class CircleFallback extends ChangeNotifier {
  CircleFallback([AppCore? core]) {
    if (core != null) follow(core);
  }

  /// The app's own, which follows the device's core.
  static final CircleFallback instance = CircleFallback();

  /// What it is kept under.
  static const keptAs = 'net_circle_fallback';

  StreamSubscription<FallbackNow>? _said;

  /// Shows what [core] says from now on, which asks here.
  void follow(AppCore core) {
    unawaited(_said?.cancel());
    core._fallback = this;
    _said = core.running.fallback().listen((now) {
      if (now.on == on) return;
      on = now.on;
      notifyListeners();
    });
  }

  /// Where the app is while on a circle's relays; null while on Uplink's (or any other).
  OnCircle? on;

  /// Asks the person before the relays of the circle with this name are reached straight from this device
  /// (lib/ui/network/circle_fallback_ui.dart). Null: nobody to ask, so they are not.
  Future<bool> Function(String circle)? confirm;
}

/// What the core asks of the circles' relays.
mixin FallbackHost implements Host {
  Core get running;
  Net get network;

  CircleFallback? _fallback;

  /// Watches over the relay in use from now on. [kept]: where the app was when it last ran; a change is given to [keep].
  void beginFallback({String kept = '', void Function(String kept)? keep}) =>
      running.add(CorePart(kept: {CircleFallback.keptAs: kept}, keep: (_, value) => keep?.call(value), begin: (core) => unawaited(core.fallbackBegin())));

  @override
  Future<CirclesReach> circleRelays() async => (
        direct: circleFallbackDirect(chosen: network.directChosen, helpersOnly: network.helpersOnly, on: network.p2p?.on),
        circles: [
          for (final circle in Circles.instance.all)
            (
              circle: circle.seed,
              name: circle.name,
              relays: [for (final it in Circles.instance.relaysOf(circle)) (name: it.relay, address: it.addr, host: it.host, direct: it.direct ?? '')],
            ),
        ],
      );

  @override
  void circleAsk(String circle) => unawaited(_askOf(circle));
  Future<void> _askOf(String circle) async {
    bool? yes;
    try {
      yes = await _fallback?.confirm?.call(circle);
    } finally {
      unawaited(running.fallbackSaid(yes));
    }
  }

  CircleHop? _hop;

  @override
  void circleHop(CircleHop? hop) => _hop = hop;

  /// A dialer for the active circle hop. No connection until the core selects it.
  Future<HubLink> Function()? circleDialer(String url) => switch (circleHopFor(_hop, url)) {
        final hop? => () => _dialOver(hop),
        null => null,
      };

  Future<HubLink>? dialCircle(String url) => circleDialer(url)?.call();

  Future<HubLink> _dialOver(CircleHop hop) async {
    final direct = network.p2p, circle = Circles.instance.bySeed(hop.circle);
    if (direct == null || circle == null || !circleHopHolds(hop, await circleRelays())) throw const DirectDialError('Circle grants changed.');
    return dialCircleHop(direct, via: hop.via, room: roomHashOf(circle), relay: hop.relay, target: hop.target);
  }
}
