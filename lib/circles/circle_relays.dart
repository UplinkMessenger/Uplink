part of 'circles.dart';

/// The circle relays offered to the circles and accepted by them (docs/network/circle-relays.md, section 3), as the core
/// has them (native/core/src/circles/relays.rs). One of these hangs off [Circles] ([Circles.relays]).
///
/// The wizard and the dashboard offer this device's relay ([host]) and draw how each circle answered ([statuses]).
/// Files storage and falling back go by what serves a circle now ([Circles.relaysOf]). Screens name a relay by its
/// host's name, never its address.
class CircleRelays extends ChangeNotifier {
  CircleRelays._(this._c);
  final Circles _c;

  /// Goes up as a circle's room can carry what is said of its relays again.
  final ValueNotifier<int> ready = ValueNotifier(0);
  bool canPost(Circle c) => _c.bySeed(c.seed)?.line.open ?? false;

  Map<String, core.CircleRelay> _of(Circle c) => _c._about[c.seed]?.relays ?? const {};

  /// How each circle answered what this identity offered it, by the circle's seed.
  ValueListenable<Map<String, CircleRelayStatus>> get statuses => _statuses;
  final ValueNotifier<Map<String, CircleRelayStatus>> _statuses = ValueNotifier(const {});

  void _shown() {
    final me = _c.signer?.id;
    _statuses.value = {
      for (final c in _c.all)
        for (final r in _of(c).values)
          if (me != null && r.offer?.by == me) c.seed: r.state,
    };
    notifyListeners();
  }

  /// Has [circle] offered this device's relay, or, where it is no longer [chosen], the offer or the grant ended. As who
  /// may sign its record, the person accepts their own at once. Whether anything was to be said, and was.
  Future<bool> host(Circle circle, CircleRelayLimits limits, {required String relay, required String hub, String? direct, required bool chosen}) async {
    final own = (relay: relay, hub: hub, direct: limits.directWhenDown ? direct : null, disk: limits.disk, up: limits.up, down: limits.down);
    return (await _c._do((it, work) => it.circleHostRelay(work: work, seed: circle.seed, own: own, chosen: chosen))).did == core.CircleDid.done;
  }

  Future<bool> accept(Circle circle, String relay) => _answer(circle, relay, true);

  /// Declines an offer, or ends what was accepted: as who offered it, or who may sign the circle's record.
  Future<bool> withdraw(Circle circle, String relay) => _answer(circle, relay, false);

  Future<bool> _answer(Circle c, String relay, bool yes) => _c._change((it, work) => it.circleAnswerRelay(work: work, seed: c.seed, relay: relay, yes: yes));

  /// Whether the person may answer for [circle].
  bool mayGrant(Circle circle) => _c._now(circle).manifest.canSign(_c.signer?.id ?? '');

  /// The offers that wait for an answer, the oldest first.
  List<CircleRelayOffer> waiting(Circle circle) =>
      [for (final r in _of(circle).values) if (r.state == CircleRelayStatus.offered && r.offer != null) offerOf(circle, r.relay)!]..sort((a, b) => a.at.compareTo(b.at));

  /// The relays that serve it now.
  List<CircleRelay> liveOf(Circle circle) => [
    for (final r in _of(circle).values)
      if (r.grant case final grant? when r.state == CircleRelayStatus.accepted) CircleRelay._of(r, grant),
  ]..sort((a, b) => a.relay.compareTo(b.relay));

  CircleRelayOffer? offerOf(Circle circle, String relay) => switch (_of(circle)[relay]?.offer) {
    final o? => CircleRelayOffer(relay: relay, disk: o.disk, up: o.up, down: o.down, by: o.by, at: o.at, addr: o.address, direct: o.direct),
    _ => null,
  };
  CircleRelayStatus? statusIn(Circle circle, String relay) => _of(circle)[relay]?.state;

  /// Whether the circle ended it: it isn't offered again by itself.
  bool endedByModerator(Circle circle, String relay) => _of(circle)[relay]?.endedByCircle ?? false;

  /// Signs that [relay] is the person's own, to be paid for what it keeps, unless the card there is will do.
  Future<Map<String, Object?>?> keeperCard(String relay, Map<String, Object?>? had) async {
    final (:did, :said) = await _c._do((it, work) => it.circleKeeperCard(work: work, relay: relay, had: had == null ? null : jsonEncode(had)));
    return switch (did) {
      core.CircleDid.done => jsonDecode(said) as Map<String, Object?>,
      core.CircleDid.same => had,
      core.CircleDid.refused => null,
    };
  }
}

/// How a relay stands in a circle.
typedef CircleRelayStatus = core.CircleRelayState;

/// The hex SHA-256 of [c]'s room id (Circle.room, as its UTF-8): how a grant and every count name a circle.
String roomHashOf(Circle c) => NetCrypto.hex(NetCrypto.sha256(utf8.encode(c.room)));

/// What a relay offers a circle: disk in bytes, and upload and download in bytes a second, 0 for no cap (stage 1's
/// limits, `lib/relay_host/limits.dart`, of which these three go to a circle).
@immutable
class CircleRelayLimits {
  const CircleRelayLimits({required this.disk, this.up = 0, this.down = 0, this.directWhenDown = false});
  final int disk, up, down;

  /// "Let my circles reach me directly if Uplink's relays are down": the relay's Direct node id goes with its offers.
  final bool directWhenDown;
}

/// A relay that someone offers a circle.
@immutable
class CircleRelayOffer {
  const CircleRelayOffer({required this.relay, required this.addr, this.direct, required this.disk, this.up = 0, this.down = 0, required this.by, required this.at});
  final String relay, addr;

  /// Its Direct node id, where the host lets its circles reach it directly while Uplink's relays are down.
  final String? direct;
  final int disk, up, down;

  /// The host's hub id, and when it was offered (ms).
  final String by;
  final int at;
}

/// A relay serving a circle ([Circles.relaysOf]).
@immutable
class CircleRelay {
  const CircleRelay({required this.relay, required this.addr, this.direct, required this.host, required this.disk, required this.up, required this.down, required this.until, required this.by, required this.grant});

  factory CircleRelay._of(core.CircleRelay r, core.CircleRelayWord grant) => CircleRelay(
    relay: r.relay,
    addr: grant.address,
    direct: grant.direct,
    host: r.offer?.by ?? '',
    disk: grant.disk,
    up: grant.up,
    down: grant.down,
    until: grant.until,
    by: grant.by,
    grant: Map.unmodifiable(jsonDecode(grant.said) as Map<String, Object?>),
  );

  /// The relay's federation name (32 hex digits) and its `ghost-relay://<name>?via=…` address. Never shown.
  final String relay, addr;

  /// Its Direct node id (64 hex digits), only where its host lets its circles reach it directly while Uplink's relays
  /// are down; null otherwise. Never shown: it leads to the host's device and address (stage 5 asks the member first).
  final String? direct;

  /// Its host's hub id, where their offer was heard ('' where not); named on screens by who they are.
  final String host;

  /// What the grant accepted: disk in bytes, rates in bytes a second (0 no cap).
  final int disk, up, down;

  /// When the grant ends (ms), unless renewed, and who signed it.
  final int until;
  final String by;

  /// The grant as signed, for the relay to show the official relays (stage 3).
  final Map<String, Object?> grant;
}
