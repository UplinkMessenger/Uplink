import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../relay_host/address.dart';
import '../relay_host/hosting.dart';
import '../relay_host/relay_stats.dart' show HostCircleState;
import '../relay_host/remote_relay.dart';
import 'circles.dart';

/// The host's choice of circles in Settings › Host Relay, put into the circles themselves (the
/// choice was kept on this device and nothing was ever posted). For a relay hosted here and one on another device
/// alike:
///
/// - a circle turned on is offered it ([CircleRelays.host]) with its share of the disk and the host's speeds, and one
///   turned off has it withdrawn;
/// - [stateOf] is how each circle stands, for the dashboard's pills.
///
/// [watch] runs independently of either screen. A switch also calls [sync] immediately.
class RelayOffers {
  RelayOffers(this.circles);

  static final RelayOffers instance = RelayOffers(Circles.instance);

  final Circles circles;

  /// Settings and the members drawer control the same local process. Serialize
  /// changes so simultaneous first offers cannot both initialize or restart it.
  final ValueNotifier<String?> switching = ValueNotifier(null);
  Future<void> _changes = Future.value();

  Circle? _circle(String room) {
    final rows = circles.all;
    final i = core.circleRelayFind(room, rows.map(roomHashOf).toList());
    return i == null ? null : rows[i];
  }

  core.CircleRelayTargets _targets(List<Circle> rows, Set<String> chosen) => core.circleRelayTargets(
    [for (final c in rows) (room: roomHashOf(c), removed: circles.removed(c.seed))],
    chosen.toList(),
  );

  Future<String?> setLocalCircle(RelayHosting host, String room, bool enabled) {
    final change = _changes.then((_) async {
      switching.value = room;
      try {
        final circle = _circle(room);
        final signer = circles.signer?.id;
        var wasOn = host.on;
        core.CircleOperationPlan next(core.CircleSwitch stage) => core.circleRelaySwitch(stage, (
          enabled: enabled, present: circle != null, signedIn: signer != null,
          current: core.circleRelayCurrent(saved: signer, signer: circles.signer?.id, member: circle != null && circles.bySeed(circle.seed) != null),
          away: host is SharedWithUplinkRelay && (host as SharedWithUplinkRelay).handedAway,
          on: host.on, wasOn: wasOn, empty: host.circlesChosen.isEmpty,
          failed: host.state == HostState.failed, circlesOnly: host.circlesOnly,
        ));
        var plan = next(core.CircleSwitch.begin);
        if (plan.action == core.CircleOperation.prepare) {
          final problem = await host.prepareForCircles();
          if (problem != null) return problem;
          plan = next(core.CircleSwitch.prepared);
        }
        if (plan.action == core.CircleOperation.start) {
          wasOn = host.on;
          await host.setOn(true);
          plan = next(core.CircleSwitch.started);
        }
        final error = switch (plan.action) {
          core.CircleOperation.failed => host.problem ?? "The relay couldn't start.",
          core.CircleOperation.unavailable => 'This circle is no longer available.',
          core.CircleOperation.signIn => 'Sign in to offer a relay.',
          core.CircleOperation.left => 'You left this circle.',
          _ => null,
        };
        if (plan.stop) await host.setOn(false);
        if (error != null) return error;
        if (plan.action == core.CircleOperation.load) await host.loadLimits();
        host.chooseCircle(room, enabled, name: circle!.name);
        try {
          await sync(host);
        } finally {
          if (next(core.CircleSwitch.applied).stop) await host.setOn(false);
        }
        return null;
      } catch (_) {
        return "Couldn't update the relay. Check Host Relay in Settings.";
      } finally {
        switching.value = null;
      }
    });
    _changes = change.then((_) {});
    return change;
  }

  Future<void> _stopIfUnused(RelayHosting host) async {
    if (core.circleRelayStop(empty: host.circlesChosen.isEmpty, on: host.on, circlesOnly: host.circlesOnly)) await host.setOn(false);
  }

  /// The circle room and all its spaces, including the circle's own file space.
  static Set<String> roomsOf(Circle c) => core.circleRelayRooms(c.room, [
    c.bannerChannel.wire, for (final channel in c.channels) channel.wire,
  ]).toSet();

  /// The relay's name and its address through the official relay it stays linked to, as its offers carry them; null
  /// while it has no name yet (never started) or names no official relay.
  static GhostRelayAddress? addressOf(ManagedRelay host) {
    String? name;
    String via;
    if (host is RemoteRelay) {
      name = host.paired.relay;
      via = host.paired.via;
    } else if (host is RelayHosting) {
      name = host.relayId;
      via = host.via;
    } else {
      return null;
    }
    final address = core.circleRelayAddress(name, via);
    return address == null ? null : GhostRelayAddress(relay: address.relay, via: address.via);
  }

  /// What [host] offers the circle [room]: its share of the disk (the host's weights, evenly by default, everyone on
  /// Uplink counted where it is shared with them), and its speeds.
  static CircleRelayLimits limitsFor(ManagedRelay host, String room) {
    final l = host.limits!;
    final disk = core.circleOfferShares(limits: l.record, chosen: host.circlesChosen.toList(), rooms: [room]).single.disk;
    return CircleRelayLimits(disk: disk, up: l.up, down: l.down, directWhenDown: l.directWhenDown);
  }

  static final _timing = core.circleRelayTiming();
  Timer? _every;
  Timer? _soon;
  core.CircleAlarm? _alarm;
  ManagedRelay? Function()? _here;
  RemoteRelays? _remotes;
  ManagedRelay? _observed;
  List<Circle> _known = const [];

  /// Keeps the relays this device hosts or manages in step with their circles without Settings › Host Relay open (the
  /// grants reached a relay only while its page was drawn): [here], the relay on this device, and each of [remotes]'
  /// relays on other devices,
  /// synced as the app starts, whenever a circle's relays change, and every ten minutes.
  void watch({required ManagedRelay? Function() here, RemoteRelays? remotes}) {
    _here = here;
    _remotes = remotes;
    _observeHost();
    if (_every != null) return _syncSoon();
    _known = circles.all;
    circles.addListener(_membershipChanged);
    circles.relays.addListener(_syncSoon);
    circles.relays.ready.addListener(_syncSoon);
    _every = Timer.periodic(Duration(milliseconds: _timing.every), (_) => _syncSoon());
    _syncSoon();
  }

  void _observeHost() {
    final current = _here?.call();
    if (identical(_observed, current)) return;
    _observed?.removeListener(_localSoon);
    _observed = current;
    current?.addListener(_localSoon);
  }

  core.ScreenRelayRefresh _refresh(ManagedRelay host) => core.screenRelayRefresh(
    remote: host is RemoteRelay, chosen: host.circlesChosen.isNotEmpty, setup: host.setUp, limits: host.limits != null,
  );

  void _membershipChanged() {
    if (identical(_known, circles.all)) return;
    final previous = _known;
    _known = circles.all;
    final host = _here?.call();
    if (host is! RelayHosting || !_refresh(host).watch) return;
    for (final index in _targets(previous, host.circlesChosen).left) {
      final c = previous[index];
      host.chooseCircle(roomHashOf(c), false, name: c.name);
      _stopIfUnused(host).ignore();
    }
    _localSoon();
  }

  void dispose() {
    _every?.cancel();
    _soon?.cancel();
    _observed?.removeListener(_localSoon);
    circles.removeListener(_membershipChanged);
    circles.relays.removeListener(_syncSoon);
    circles.relays.ready.removeListener(_syncSoon);
    switching.dispose();
  }

  void _syncSoon() => _schedule(true);
  void _localSoon() => _schedule(false);

  void _schedule(bool remotes) {
    final alarm = _alarm = core.circleRelayAlarm(_alarm, remotes);
    if (alarm.delay case final delay?) {
      _soon = Timer(Duration(milliseconds: delay), () {
        final remotes = _alarm!.remotes;
        _alarm = null;
        _soon = null;
        unawaited(_syncAll(includeRemotes: remotes));
      });
    }
  }

  Future<void> _syncAll({required bool includeRemotes}) async {
    try {
      _observeHost();
      final host = _observed;
      if (host != null) {
        await host.loadLimits();
        if (_refresh(host).sync) await sync(host);
      }
      final remotes = _remotes;
      if (remotes == null || !includeRemotes) return;
      for (final p in remotes.all) {
        final r = remotes.open(p);
        try {
          await r.loadLimits();
          if (_refresh(r).sync) await sync(r);
        } finally {
          // Stopped, not disposed: the first ask it made as it was opened may still answer.
          r.close();
        }
      }
    } catch (_) {}
  }

  final _busy = <ManagedRelay, _Sweep>{};

  /// Puts [host]'s choice into its circles. Answers how many offers and withdrawals were posted.
  Future<int> sync(ManagedRelay host) {
    final job = _busy[host];
    final plan = core.circleRelaySweep(job?.plan, null);
    if (plan.action == core.CircleSweep.wait) {
      job!.plan = plan;
      return job.reply.future;
    }
    final running = _busy[host] = _Sweep(plan);
    running.reply.complete(_syncChanges(host, running));
    return running.reply.future;
  }

  Future<int> _syncChanges(ManagedRelay host, _Sweep job) async {
    try {
      do {
        final posted = await _syncNow(host);
        job.plan = core.circleRelaySweep(job.plan, posted);
      } while (job.plan.action == core.CircleSweep.run);
      return job.plan.total;
    } finally {
      _busy.remove(host);
    }
  }

  Future<int> _syncNow(ManagedRelay host) async {
    final chosen = host.circlesChosen;
    if (host is RelayHosting) {
      final rows = circles.all;
      host.circleRooms({for (final i in _targets(rows, chosen).served) roomHashOf(rows[i]): roomsOf(rows[i])});
    }
    final a = addressOf(host);
    final me = circles.signer?.id;
    if (!core.circleRelayReady(address: a != null, limits: host.limits != null, me: me)) return 0;
    final address = a!;
    final relays = circles.relays;
    final direct = host is RelayHosting ? host.directUrl : null;
    final posted = <bool>[];
    for (final c in [...circles.all]) {
      final next = core.circleRelayPost(
        room: roomHashOf(c),
        open: relays.canPost(c),
        limits: host.limits?.record,
        chosen: chosen.toList(),
        sharing: host.circlesChosen.toList(),
        direct: direct,
      );
      if (next == null) continue;
      final limits = CircleRelayLimits(disk: next.disk, up: next.up, down: next.down, directWhenDown: next.direct != null);
      posted.add(await relays.host(c, limits, relay: address.relay, hub: address.via!, direct: next.direct, chosen: next.chosen));
    }
    // The grants its circles signed for it, where the relay on this device reads them (stage 4): it shows them to the
    // official relay it stays linked to, which places those circles' Files chunks on it and counts its room in their
    // spaces' limits.
    final selected = core.circleHostGrants(
      chosen: chosen.toList(), relay: address.relay, address: '$address', me: me!, paid: host.limits!.storagePay,
      live: [
        for (final c in circles.all)
          for (final r in relays.liveOf(c))
            (room: roomHashOf(c), relay: r.relay, address: r.addr, host: r.host, said: jsonEncode(r.grant)),
      ],
    );
    final grants = [for (final text in selected.grants) jsonDecode(text) as Map<String, Object?>];
    // With them, where the host chose to be paid for the storage (docs/payments/circle-storage-pay.md), their keeper card: the
    // official relay pays the Stardust it counts for this relay to whoever it names.
    final keeper = selected.keeper ? await circles.relays.keeperCard(address.relay, null) : null;
    if (host is RelayHosting) await host.setGrants(grants, keeper: keeper);
    if (host is RemoteRelay) await host.setGrants(grants, keeper: keeper);
    return core.circleRelayPosted(posted);
  }

  /// How the circle [room] stands with [host]: not offered yet, waiting for its owner or an admin, accepted, or
  /// declined.
  HostCircleState stateOf(ManagedRelay host, String room) {
    final a = addressOf(host);
    final c = a == null ? null : _circle(room);
    final state = a == null || c == null
        ? core.circleHostState(null, false)
        : core.circleHostState(circles.relays.statusIn(c, a.relay), circles.relays.endedByModerator(c, a.relay));
    return HostCircleState.values.byName(state.name);
  }
}

class _Sweep {
  _Sweep(this.plan);
  core.CircleSweepPlan plan;
  final reply = Completer<int>();
}
