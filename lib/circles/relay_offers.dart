import 'dart:async';

import 'package:flutter/foundation.dart';

import '../net/file_seal.dart';
import '../net/home_record.dart' show canonicalHub;
import '../relay_host/address.dart';
import '../relay_host/hosting.dart';
import '../relay_host/limits.dart' as limits;
import '../relay_host/relay_stats.dart' show HostCircleState;
import '../relay_host/remote_relay.dart';
import 'circles.dart';

/// The host's choice of circles in Settings › Host Relay, put into the circles themselves (Matt, 2026-12-06: "I'm
/// running a test relay and I'd like to open it up to a few circles but I can't see how to link them in the app"; the
/// choice was kept on this device and nothing was ever posted). For a relay hosted here and one on another device
/// alike:
///
/// - a circle turned on gets an offer ([CircleRelays.offerRelay]) with its share of the disk and the host's speeds,
///   offered again where the share or the address changed while it waits, never after a circle declined;
/// - where the host may grant relays in that circle (its owner or an admin), the offer is accepted at once: nobody
///   else need say yes to their own relay;
/// - a circle turned off has the relay withdrawn ([CircleRelays.withdraw]);
/// - [stateOf] is how each circle stands, for the dashboard's pills.
///
/// [watch] runs independently of either screen. A switch also calls [sync] immediately.
class RelayOffers {
  RelayOffers(this.circles);

  static final RelayOffers instance = RelayOffers(Circles.instance);

  final Circles circles;

  /// The time, for a keeper card's `at`.
  DateTime Function() clock = DateTime.now;

  /// Settings and the members drawer control the same local process. Serialize
  /// changes so simultaneous first offers cannot both initialize or restart it.
  final ValueNotifier<String?> switching = ValueNotifier(null);
  Future<void> _changes = Future.value();

  Future<String?> setLocalCircle(RelayHosting host, String room, bool enabled) {
    final change = _changes.then((_) async {
      switching.value = room;
      try {
        final circle = circles.all.where((c) => roomHashOf(c) == room).firstOrNull;
        if (circle == null) return 'You left this circle.';
        final signer = circles.signer?.id;
        if (enabled) {
          if (signer == null) return 'Sign in to offer a relay.';
          final problem = await host.prepareForCircles();
          if (problem != null) return problem;
          if (circles.signer?.id != signer || circles.bySeed(circle.seed) == null) return 'This circle is no longer available.';
          final away = host is SharedWithUplinkRelay && (host as SharedWithUplinkRelay).handedAway;
          // An explicitly paused group stays paused while its selection is edited.
          if (!away && ((!host.on && host.circlesChosen.isEmpty) || host.state == HostState.failed)) {
            final wasOn = host.on;
            await host.setOn(true);
            if (host.state == HostState.failed) {
              final error = host.problem ?? "The relay couldn't start.";
              if (!wasOn) await host.setOn(false);
              return error;
            }
          }
          if (circles.signer?.id != signer || circles.bySeed(circle.seed) == null) {
            await _stopIfUnused(host);
            return 'This circle is no longer available.';
          }
        } else {
          await host.loadLimits();
        }
        host.chooseCircle(room, enabled, name: circle.name);
        try {
          await sync(host);
        } finally {
          if (!enabled) await _stopIfUnused(host);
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
    if (host.circlesChosen.isEmpty && host.on && host.circlesOnly) await host.setOn(false);
  }

  /// The circle room and all its spaces, including the circle's own file space.
  static Set<String> roomsOf(Circle c) => {
    roomHashOf(c),
    for (final ch in [c.bannerChannel, ...c.channels]) ...[
      limits.roomHashOf(ch.room),
      limits.roomHashOf(ch.chatRoom),
      limits.roomHashOf(FileSeal.filesRoom(ch.seed)),
    ],
  };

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
    if (name == null || !RelayCanon.isName(name)) return null;
    final v = canonicalHub(via);
    if (v == null || !v.endsWith('/hub')) return null;
    return GhostRelayAddress(relay: name, via: v);
  }

  /// What [host] offers the circle [room]: its share of the disk (the host's weights, evenly by default, everyone on
  /// Uplink counted where it is shared with them), and its speeds.
  static CircleRelayLimits limitsFor(ManagedRelay host, String room) {
    final l = host.limits!;
    final keys = [...host.circlesChosen, if (l.public) 'public'];
    final disk = l.shareBytes(keys)[room] ?? 0;
    return CircleRelayLimits(disk: disk, up: l.up, down: l.down, directWhenDown: l.directWhenDown);
  }

  Timer? _every;
  Timer? _soon;
  bool _includeRemotes = false;
  ManagedRelay? Function()? _here;
  RemoteRelays? _remotes;
  ManagedRelay? _observed;
  List<Circle> _known = const [];

  /// Keeps the relays this device hosts or manages in step with their circles without Settings › Host Relay open (Matt,
  /// 2026-12-06: "The circle briefly showed the 50gb from the relay but it doesnt stick"; the grants reached a relay
  /// only while its page was drawn): [here], the relay on this device, and each of [remotes]' relays on other devices,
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
    _every = Timer.periodic(const Duration(minutes: 10), (_) => _syncSoon());
    _syncSoon();
  }

  void _observeHost() {
    final current = _here?.call();
    if (identical(_observed, current)) return;
    _observed?.removeListener(_localSoon);
    _observed = current;
    current?.addListener(_localSoon);
  }

  void _membershipChanged() {
    if (identical(_known, circles.all)) return;
    final previous = _known;
    _known = circles.all;
    final host = _here?.call();
    if (host is! RelayHosting || host.circlesChosen.isEmpty) return;
    for (final c in previous) {
      if (!circles.removed(c.seed) || !host.circlesChosen.contains(roomHashOf(c))) continue;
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

  void _syncSoon() {
    _includeRemotes = true;
    _localSoon();
  }

  void _localSoon() {
    _soon ??= Timer(const Duration(seconds: 2), () {
      _soon = null;
      final remotes = _includeRemotes;
      _includeRemotes = false;
      unawaited(_syncAll(includeRemotes: remotes));
    });
  }

  Future<void> _syncAll({required bool includeRemotes}) async {
    try {
      _observeHost();
      final host = _observed;
      if (host != null) {
        await host.loadLimits();
        if (host.setUp) await sync(host);
      }
      final remotes = _remotes;
      if (remotes == null || !includeRemotes) return;
      for (final p in remotes.all) {
        final r = remotes.open(p);
        try {
          await r.loadLimits();
          if (r.limits != null) await sync(r);
        } finally {
          // Stopped, not disposed: the first ask it made as it was opened may still answer.
          r.close();
        }
      }
    } catch (_) {}
  }

  final Map<ManagedRelay, Future<int>> _busy = {};
  final Set<ManagedRelay> _again = {};

  /// Puts [host]'s choice into its circles. Answers how many offers and withdrawals were posted.
  Future<int> sync(ManagedRelay host) {
    final pending = _busy[host];
    if (pending != null) {
      _again.add(host);
      return pending;
    }
    return _busy[host] = _syncChanges(host);
  }

  Future<int> _syncChanges(ManagedRelay host) async {
    try {
      var done = 0;
      do {
        _again.remove(host);
        done += await _syncNow(host);
      } while (_again.contains(host));
      return done;
    } finally {
      _busy.remove(host);
    }
  }

  Future<int> _syncNow(ManagedRelay host) async {
    final chosen = host.circlesChosen;
    if (host is RelayHosting) {
      host.circleRooms({for (final c in circles.all) if (chosen.contains(roomHashOf(c))) roomHashOf(c): roomsOf(c)});
    }
    final a = addressOf(host);
    final me = circles.signer?.id;
    if (a == null || host.limits == null || me == null) return 0;
    final relays = circles.relays;
    final addr = '$a';
    final direct = host is RelayHosting ? GhostRelayAddress.parse(host.directUrl ?? '')?.node : null;
    var done = 0;
    for (final c in [...circles.all]) {
      if (!relays.canPost(c)) continue;
      final room = roomHashOf(c);
      final status = relays.statusIn(c, a.relay);
      final offer = relays.offerOf(c, a.relay);
      if (status != null && offer?.by != me) continue;
      if (chosen.contains(room)) {
        if (status == CircleRelayStatus.declined || relays.endedByModerator(c, a.relay)) continue;
        final want = limitsFor(host, room);
        final same = offer != null && offer.addr == addr && offer.disk == want.disk && offer.up == want.up && offer.down == want.down && offer.direct == (want.directWhenDown ? direct : null);
        if (status == CircleRelayStatus.accepted && offer?.addr == addr) {
          if (await relays.updateOwnGrant(c, a.relay, want, direct: direct)) done++;
          continue;
        }
        final again = switch (status) {
          null || CircleRelayStatus.withdrawn || CircleRelayStatus.accepted => true,
          CircleRelayStatus.offered => !same,
          CircleRelayStatus.declined => false,
        };
        if (again && await relays.offerRelay(c, want, relay: a.relay, addr: addr, direct: direct)) done++;
        if (relays.statusIn(c, a.relay) == CircleRelayStatus.offered && relays.mayGrant(c) && await relays.accept(c, a.relay)) done++;
      } else if (status == CircleRelayStatus.offered || status == CircleRelayStatus.accepted) {
        if (await relays.withdraw(c, a.relay)) done++;
      }
    }
    // The grants its circles signed for it, where the relay on this device reads them (stage 4): it shows them to the
    // official relay it stays linked to, which places those circles' Files chunks on it and counts its room in their
    // spaces' limits.
    final grants = [
      for (final c in circles.all)
        if (chosen.contains(roomHashOf(c)))
          for (final r in relays.liveOf(c))
            if (r.relay == a.relay && r.addr == addr && (r.host.isEmpty || r.host == me)) r.grant,
    ];
    // With them, where the host chose to be paid for the storage (docs/circle_storage_pay.md), their keeper card: the
    // official relay pays the Stardust it counts for this relay to whoever it names.
    final keeper = host.limits!.storagePay && grants.isNotEmpty ? await keeperCard(a.relay) : null;
    if (host is RelayHosting) await host.setGrants(grants, keeper: keeper);
    if (host is RemoteRelay) await host.setGrants(grants, keeper: keeper);
    return done;
  }

  /// The keeper cards made, by relay: one is used again while under [keeperRenewDays] old, so the relay's file isn't
  /// written again at every look.
  final Map<String, Map<String, Object?>> _cards = {};

  /// A card is made again when this old; the official relay takes one up to 90 days old.
  static const keeperRenewDays = 30;

  /// This device's word that [relay] is its keeper's, to be paid for the storage it gives (relay/lib/storage_pay.dart's
  /// KeeperCard): `{"t":"relay-keeper","v":1,"relay":…,"at":…,"by","key","sig"}`, signed by the hub key as an offer is.
  /// Null signed out.
  Future<Map<String, Object?>?> keeperCard(String relay) async {
    final s = circles.signer;
    if (s == null) return null;
    final now = clock().millisecondsSinceEpoch;
    final had = _cards[relay];
    final at = had?['at'];
    if (had != null && had['by'] == s.id && at is int && now - at < const Duration(days: keeperRenewDays).inMilliseconds) return had;
    return _cards[relay] = await RelayCanon.sign({'t': 'relay-keeper', 'v': 1, 'relay': relay, 'at': now}, s);
  }

  /// How the circle [room] stands with [host]: not offered yet, waiting for its owner or an admin, accepted, or
  /// declined.
  HostCircleState stateOf(ManagedRelay host, String room) {
    final a = addressOf(host);
    if (a == null) return HostCircleState.chosen;
    final c = circles.all.where((c) => roomHashOf(c) == room).firstOrNull;
    if (c == null) return HostCircleState.chosen;
    if (circles.relays.endedByModerator(c, a.relay)) return HostCircleState.declined;
    return switch (circles.relays.statusIn(c, a.relay)) {
      null || CircleRelayStatus.withdrawn => HostCircleState.chosen,
      CircleRelayStatus.offered => HostCircleState.waiting,
      CircleRelayStatus.accepted => HostCircleState.accepted,
      CircleRelayStatus.declined => HostCircleState.declined,
    };
  }
}
