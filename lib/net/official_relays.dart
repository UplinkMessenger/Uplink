/// Uplink's own relays, and how all the relays that this app knows of stand (native/core/src/net/using.rs). They are asked
/// only while someone looks, each answer timed; and the app moves to a nearer one of Uplink's by itself, unless the person
/// chose one.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';

import '../app/app_seen.dart';
import '../app_core.dart';
import '../app_state.dart';
import '../platform_info.dart';
import 'added_relays.dart';
import 'net.dart';
import 'official_relays_io.dart' if (dart.library.js_interop) 'official_relays_web.dart' as io;

/// One of Uplink's own relays: a short code (the airport's), the city and the country it is in, and where that is.
extension type const OfficialRelay(OfficialIs _it) {
  String get code => _it.code;
  String get city => _it.city;

  /// By its two letters ("FR").
  String get country => _it.country;
  double get lon => _it.lon;
  double get lat => _it.lat;
  String get hub => _it.hub;
  String get host => Uri.parse(hub).host;
  Uri get meshUrl => Uri.parse(_it.mesh);

  /// The box itself, which keeps the rooms, the files and the names of them all.
  bool get home => code == homeCode;

  /// Whether [hubUrl] is this relay, under any of its names.
  bool isAt(String hubUrl) => relayOfficial(hubUrl) == code;
}

const homeCode = 'sea';

/// Uplink's own relays, west to east.
final List<OfficialRelay> officialRelays = [for (final it in relaysOfficial()) OfficialRelay(it)];

/// The flag of the country whose two-letter ISO code is [iso] ("FR" → 🇫🇷), as its two regional indicator letters; empty
/// where [iso] isn't two letters.
String countryFlag(String iso) {
  final up = iso.toUpperCase();
  if (!RegExp(r'^[A-Z]{2}$').hasMatch(up)) return '';
  return String.fromCharCodes([for (final c in up.codeUnits) 0x1F1E6 + c - 0x41]);
}

/// The official relay whose code is [code], or null.
OfficialRelay? officialRelayByCode(String code) => officialRelays.where((r) => r.code == code).firstOrNull;

/// The official relay at [hubUrl], or null where it is none of them (a relay of someone's own).
OfficialRelay? officialRelayAt(String hubUrl) => switch (relayOfficial(hubUrl)) {
      final code? => officialRelayByCode(code),
      null => null,
    };

/// Where what is kept for everyone goes when the relay in use is [hubUrl]: the box's hub on any of Uplink's relays,
/// since only the box keeps Files spaces, circle pictures and souls, and [hubUrl] itself on a relay of someone's own.
String sharedHubFor(String hubUrl) => officialRelayAt(hubUrl) != null ? officialRelays.first.hub : hubUrl;

/// Where this app sends what the box keeps (Files, souls, Stardust, feedback) from the relay [hubUrl]: [sharedHubFor],
/// except in a browser, where a page may speak only to its own relay at the address it came from (its policy's
/// connect-src; the box at deepspaceshipping.co is not that address for the page at satellite.im/app/, and lets no
/// other page read its answers: test/live/files_live_test.dart).
String sharedHubHere(String hubUrl) => (sharedHubAsPage ?? PlatformInfo.isWeb) ? hubUrl : sharedHubFor(hubUrl);

/// A test's word that this is a page in a browser (true), a phone or computer (false), or as it runs (null), for
/// [sharedHubHere].
@visibleForTesting
bool? sharedHubAsPage;

/// Whether the app at [hubUrl] is on one of Uplink's relays other than the box: the one nearest to it, since 0.13.26.
/// Each relay counts Stardust apart, and an account's is kept by the box (its wallet, its badges, the shop): asked of it
/// over HTTP there (`POST /stardust/souls`, lib/me/me.dart), not taken from the relay the app is on.
bool soulsKeptElsewhere(String hubUrl) => officialRelayAt(hubUrl)?.home == false;

/// How a relay stood when it was last asked: whether it answered, and how long that took in milliseconds.
@immutable
class RelayStatus {
  const RelayStatus({required this.up, this.ms, this.links = const {}, this.talks = false, this.place});
  RelayStatus.of(RelayStands it) : this(up: it.up, ms: it.ms, links: {for (final link in it.links) link.to: (up: link.up, ms: link.ms)}, talks: it.talks, place: it.place);

  final bool up;
  final int? ms;

  /// The links of one of Uplink's own to the others, by their codes.
  final Map<String, ({bool up, int? ms})> links;

  /// Whether one that the person added passes messages to other relays, and where it says it is.
  final bool talks;
  final RelayAt? place;
}

/// Some of the relays there are, as the core last said, which asks them for as long as anyone listens here: the one in use, or
/// all of them while anyone listens [closely].
abstract class RelaysShown extends ChangeNotifier {
  AppCore? _core;
  StreamSubscription<RelaysNow>? _said;
  int _close = 0;

  /// The same news, for what shows every relay as it stands.
  late final Listenable closely = _Closely(this);

  /// Shows what [core] says from now on.
  void follow(AppCore core) {
    unawaited(_said?.cancel());
    _core?._isShown(this, Shown.none);
    _core = core;
    _said = core.running.relays().listen(heard);
    _tell();
  }

  @protected
  AppCore? get core => _core;

  /// What the core said changed.
  @protected
  void heard(RelaysNow now);

  void _tell() => _core?._isShown(this, _close > 0 ? Shown.all : hasListeners ? Shown.inUse : Shown.none);

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _tell();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    _tell();
  }

  @override
  void dispose() {
    unawaited(_said?.cancel());
    _core?._isShown(this, Shown.none);
    super.dispose();
  }
}

/// How Uplink's own relays stand.
class OfficialRelays extends RelaysShown {
  OfficialRelays([AppCore? core]) {
    if (core != null) follow(core);
  }

  /// The app's own, which follows the device's core.
  static final OfficialRelays instance = OfficialRelays();

  /// Where it is kept whether the app picks the relay itself: on unless someone chose one (Settings › Routes › Relay
  /// server turns it on again).
  static const picksKey = 'net_hub_auto';

  /// Whether the app picks the nearest relay itself, where [app] keeps it. Never in a browser, which can't time them.
  static bool picksIn(AppState? app) => !PlatformInfo.isWeb && (app?.flag(picksKey) ?? true);

  final Map<String, RelayStatus> _status = {};

  @override
  void heard(RelaysNow now) {
    var changed = false;
    for (final it in now.relays) {
      final code = relayOfficial(it.hub);
      if (code == null) continue;
      it.known ? _status[code] = RelayStatus.of(it) : _status.remove(code);
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// How [relay] answered last; null before it has been asked.
  RelayStatus? statusOf(OfficialRelay relay) => _status[relay.code];

  /// The links between relays as the relays said them, each pair once (by code, in [officialRelays] order): up where
  /// either end said its link was up, with the ping one of them said.
  List<({String a, String b, bool up, int? ms})> get links {
    final out = <({String a, String b, bool up, int? ms})>[];
    for (var i = 0; i < officialRelays.length; i++) {
      for (var j = i + 1; j < officialRelays.length; j++) {
        final a = officialRelays[i].code, b = officialRelays[j].code;
        final ab = _status[a]?.links[b], ba = _status[b]?.links[a];
        if (ab == null && ba == null) continue;
        out.add((a: a, b: b, up: (ab?.up ?? false) || (ba?.up ?? false), ms: ab?.ms ?? ba?.ms));
      }
    }
    return out;
  }

  /// Asks the relay in use now, where anyone sees how it stands.
  void askInUse() => unawaited(core?.running.relaysAsk());

  /// Looks for a nearer relay now, as the app does by itself now and then.
  void look() => unawaited(core?.running.relaysLook());
}

/// [RelaysShown.closely]: its listeners are the relays' own, counted while they listen.
class _Closely implements Listenable {
  _Closely(this._relays);
  final RelaysShown _relays;

  @override
  void addListener(VoidCallback listener) {
    _relays._close++;
    _relays.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    _relays._close--;
    _relays.removeListener(listener);
  }
}

/// What came of asking a relay how it stands with the others: how long that took in milliseconds, and what it said. Null
/// where it did not answer.
typedef RelayAnswer = ({int ms, String mesh});

/// What the app's core asks and says of the relays there are (native/core/src/net/using.rs, fallback.rs).
mixin RelaysHost implements Host {
  Core get running;
  Net get network;

  /// How one of Uplink's own is asked, where a test says; the app asks them all in one go (official_relays_io.dart).
  Future<RelayAnswer?> Function(OfficialRelay relay)? askRelay;

  /// Whether a call is going on: the app stays on its relay until that is over.
  bool Function() inCall = () => false;

  /// Begins with the relays that were kept as [added]; a change of them is given to [keep]. With [picks] the app looks for
  /// a nearer one of Uplink's by itself from now on.
  void beginRelays({String added = '', void Function(String added) keep = _nowhere, bool picks = false}) {
    running.add(
      CorePart(
        kept: {AddedRelays.keptAs: added},
        keep: (_, value) => keep(value),
        begin: (core) {
          unawaited(core.relaysBegin(picks));
          restoreRelayViews(core);
        },
      ),
    );
  }

  void restoreRelayViews(Core core) {
    if (_shown != Shown.none) unawaited(core.relaysShown(_shown));
    if (!AppSeen.now.value) unawaited(core.relaysSight(false));
    _adding.keys.toList().forEach((number) => relayAdded(number: number, no: RelayNotAdded.noAnswer, why: RelayWhy.closed));
  }

  static void _nowhere(String _) {}

  // Who looks at them.

  final _looks = <RelaysShown, Shown>{};
  Shown _shown = Shown.none;

  void _isShown(RelaysShown by, Shown shown) {
    shown == Shown.none ? _looks.remove(by) : _looks[by] = shown;
    final all = _looks.values.fold(Shown.none, (most, it) => it.index > most.index ? it : most), was = _shown;
    if (all == was) return;
    _shown = all;
    if (was == Shown.none) {
      AppSeen.follow();
      AppSeen.now.addListener(_sight);
      _sight();
    } else if (all == Shown.none) {
      AppSeen.now.removeListener(_sight);
    }
    unawaited(running.relaysShown(all));
  }

  void _sight() => unawaited(running.relaysSight(AppSeen.now.value));

  // Asking them.

  @override
  void relaysMeasure(List<String> hubs) => unawaited(_measure(hubs));

  /// How long a whole round is given; and how long answers gather before they are told together, since each redraws the map.
  static const _round = Duration(seconds: 12), _gather = Duration(milliseconds: 80);

  /// How long each took the last time.
  final _ms = <String, int?>{};

  Future<void> _measure(List<String> hubs) async {
    final asked = [for (final hub in hubs) officialRelayAt(hub)!], open = {...hubs};
    final current = asked.indexWhere((it) => it.isAt(network.hubUrl));
    var said = <RelayMeasured>[];
    Timer? soon;
    void tell() {
      soon?.cancel();
      soon = null;
      if (said.isNotEmpty) unawaited(running.relaysMeasured(said));
      said = [];
    }

    void took(int index, RelayAnswer? it) {
      final hub = hubs[index];
      if (!open.remove(hub)) return;
      _ms[hub] = it?.ms;
      said.add((hub: hub, how: it == null ? RelayMeasure.silent : RelayMeasure.took, ms: it?.ms ?? 0, mesh: it?.mesh ?? ''));
      index == current ? tell() : soon ??= Timer(_gather, tell);
    }

    try {
      await switch (askRelay) {
        final ask? => Future.wait([for (final (i, it) in asked.indexed) ask(it).then((answer) => took(i, answer), onError: (_) => took(i, null))]),
        null => io.askRelays([for (final it in asked) it.meshUrl], current: current, onAnswer: took),
      }.timeout(_round);
    } catch (_) {}
    // The end of the round says nothing of those that are still being asked.
    said.addAll([for (final hub in open) (hub: hub, how: RelayMeasure.unknown, ms: 0, mesh: '')]);
    open.clear();
    tell();
  }

  // Adding one.

  final _adding = <int, Completer<String?>>{};
  int _asks = 0;

  /// Adds the relay at the address [typed], once one answers there. Says why it wasn't added, or null where it is there.
  Future<String?> addRelay(String typed) {
    final number = ++_asks, done = _adding[number] = Completer();
    unawaited(running.relayAdd(number, typed));
    return done.future;
  }

  @override
  void relayAdded({required int number, RelayNotAdded? no, RelayWhy? why, String? said}) => _adding.remove(number)?.complete(no == null ? null : notAddedWords(no, why, said));

  // Moving by itself.

  @override
  Future<MayMove> mayMove() async => (picks: OfficialRelays.picksIn(network.app) && network.hub != null, inCall: inCall());

  @override
  Future<bool> relayUse({required String hub, required RelayUse why, required String circle}) async {
    final net = network, to = officialRelayAt(hub), from = officialRelayAt(net.hubUrl);
    String ms(OfficialRelay? it) => '${_ms[it?.hub] ?? '–'} ms';
    final words = switch (why) {
      RelayUse.nearer => 'Moved to the relay in ${to?.city}, the fastest from here (${ms(to)}${from == null ? '' : ', ${from.city} ${ms(from)}'})',
      RelayUse.overHop => 'Uplink\'s relays didn\'t answer for 30 s: on $circle\'s relays, through a hop',
      RelayUse.straight => 'Uplink\'s relays didn\'t answer for 30 s: on $circle\'s relays, directly',
      RelayUse.back => 'Back on Uplink\'s relays${to == null ? '' : ', in ${to.city}'}',
    };
    await net.setHub(hub == Net.homeHub ? '' : hub, temporary: why != RelayUse.nearer);
    net.noted(words);
    return true;
  }
}
