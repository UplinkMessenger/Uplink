/// Where the relays the person's circles have taken in are, for the relay map. A
/// hosted relay has no address of its own to add by hand: it is reached through the official relay it stays linked to
/// (`ghost-relay://<name>?via=…`, the grant's `addr`), and that is where it is greeted. Its keeper says where it is
/// (GHOST_PLACE and GHOST_PLACE_AT, services/relay/lib/place.dart), and the greeting carries it; nothing is looked up.
///
/// Asked only while something listens (the map is open), every [CircleRelayPlaces.every], and at once as a circle takes
/// one in; one that says no place, or doesn't answer, is not on the map. The address is never shown: a relay is named
/// by its circle.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' show RelayAt, Turns, Core, CirclePlace, circleMapGrants, circleMapSighting, circleMapInterval, pageKeep;

import '../circles/circles.dart';
import '../app_core.dart';
import 'net.dart';
import '../platform_info.dart';
import 'relay_choice.dart';

/// One of the person's circles' relays that says where it is: its federation [name], the [circle] that took it in (the
/// first, where more than one did), its [place], and how it answered.
@immutable
class CircleRelayPlace {
  const CircleRelayPlace({required this.name, required this.circle, required this.place, required this.up, this.ms});
  final String name, circle;
  final RelayAt place;
  final bool up;
  final int? ms;
}

typedef CircleRelaysNow = List<({String name, String addr, String circle})> Function();

class CircleRelayPlaces extends ChangeNotifier {
  CircleRelayPlaces({CircleRelaysNow? relays, Future<RelayCheck> Function(String addr)? check, Duration? every})
    : every = every ?? Duration(milliseconds: circleMapInterval()),
      _relays = relays ?? _granted,
      _own = relays == null,
      _running = relays == null && check == null,
      _check = check ?? ((a) => checkRelay(a));

  /// The app's own. Under the tests it asks nothing (a test makes its own): no test dials out.
  static final CircleRelayPlaces instance = CircleRelayPlaces(
    check: PlatformInfo.environment.containsKey('FLUTTER_TEST') ? (_) async => const RelayCheck.failed('Not asked under the tests.') : null,
  );

  /// Every live grant in every circle, each relay once.
  static List<({String name, String addr, String circle})> _granted() {
    return circleMapGrants([
      for (final c in Circles.instance.all)
        for (final r in Circles.instance.relaysOf(c))
          (name: r.relay, addr: r.addr, circle: c.name),
    ]);
  }

  final CircleRelaysNow _relays;

  /// Whether they are the circles' own ([_granted]), followed while something listens ([_heard]).
  final bool _own, _running;
  Core? _core;
  StreamSubscription<List<CirclePlace>>? _watch;
  void _stop() {
    _watch?.cancel().ignore();
    _watch = null;
    _core?.circlePlacesFollow(false).ignore();
    _core = null;
  }

  final Future<RelayCheck> Function(String addr) _check;
  final Duration every;
  Timer? _timer;
  int _listeners = 0;
  bool _asking = false, _looking = false;
  final Map<String, CircleRelayPlace> _placed = {};

  /// Those that said where they are, as last heard; one that stopped answering keeps its place, said down.
  List<CircleRelayPlace> get placed {
    final places = _placed.values.toList();
    final show = pageKeep(_placed.keys.toList(), [for (final r in _relays()) r.name]);
    return [for (final i in show) places[i]];
  }

  /// Greets each relay once: its place and ping kept, where it says one.
  Future<void> refresh() async {
    if (_running) {
      await _core?.circlePlacesRefresh();
      return;
    }
    if (_asking) return;
    _asking = true;
    try {
      final list = _relays();
      final answers = await Future.wait(list.map((r) => _check(r.addr).catchError((Object _) => const RelayCheck.failed(''))));
      var changed = false;
      for (var i = 0; i < list.length; i++) {
        final r = list[i], a = answers[i];
        final next = circleMapSighting(grant: r, old: _placed[r.name]?.place, answered: a.ok, place: a.place, ms: a.took?.inMilliseconds);
        if (next == null) {
          changed |= _placed.remove(r.name) != null;
          continue;
        }
        _placed[r.name] = CircleRelayPlace(name: next.name, circle: next.circle, place: next.place, up: next.up, ms: next.ms);
        changed = true;
      }
      if (changed) notifyListeners();
    } finally {
      _asking = false;
    }
  }

  /// What is said of a circle's relay (offered, taken in, taken back) is kept without telling the whole app
  /// (CircleRelays._keep), so the map follows it here. Drawn again after a run of it, as one taken back is no longer
  /// [placed]; and asked again, for one just taken in.
  void _heard() {
    if (_looking) return;
    _looking = true;
    scheduleMicrotask(() {
      _looking = false;
      if (_listeners == 0) return;
      notifyListeners();
      unawaited(refresh());
    });
  }

  @visibleForTesting
  void debugSay(CircleRelayPlace p) {
    _placed[p.name] = p;
    notifyListeners();
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (_listeners++ == 0) {
      if (_own) Circles.instance.relays.addListener(_heard);
      if (_running) {
        final app = Net.instance.app;
        if (app == null) return;
        final core = _core = AppCore.of(app).running;
        _watch = core.circlePlaces().listen((places) {
          _placed
            ..clear()
            ..addEntries(places.map((it) => MapEntry(it.name, CircleRelayPlace(name: it.name, circle: it.circle, place: it.place, up: it.up, ms: it.ms))));
          notifyListeners();
        });
        core.circlePlacesFollow(true).ignore();
        return;
      }
      unawaited(refresh());
      _timer = Timer.periodic(every, (_) => unawaited(refresh()));
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (_listeners > 0 && --_listeners == 0) {
      if (_own) Circles.instance.relays.removeListener(_heard);
      _stop();
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    if (_own) Circles.instance.relays.removeListener(_heard);
    _stop();
    _listeners = 0;
    _timer?.cancel();
    super.dispose();
  }
}
