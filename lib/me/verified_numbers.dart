import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import 'me.dart';

/// The verified-number badge: a mark beside
/// someone in a space or a circle who verified a phone number by a code texted to it. Only the relay knows who did
/// (services/relay/lib/handles.dart, `badges`), and it says yes or no, never the number; a person's app can't claim it for
/// them. Asked for in batches as faces come on screen, kept for a while, and asked again after.
///
/// Someone is known by their id on the hub and, where they said it, their username: a computer paired with a phone
/// has an id of its own, so the username is what carries the phone's badge to the computer's messages.
class VerifiedNumbers extends ChangeNotifier {
  VerifiedNumbers({Future<({Set<String> ids, Set<String> names})> Function(List<String> ids, List<String> names)? ask}) {
    if (ask != null) {
      final me = _test = Me.forTest();
      _ready = me.followPhone((what) async {
        if (what['dir'] == 'state') return {'ready': true};
        final answer = await ask((what['ids'] as List).cast<String>(), (what['names'] as List).cast<String>());
        return {'dir': 'badges', 'ids': answer.ids.toList(), 'names': answer.names.toList()};
      });
    }
  }

  static VerifiedNumbers instance = VerifiedNumbers();
  Me? _test;
  Future<void>? _ready;
  core.Core? _core;
  StreamSubscription<core.BadgeChanges>? _feed;
  final _shown = <core.BadgeFace, core.FaceBadges>{};
  final _drawn = <core.BadgeFace>{};

  /// The screen batches the people drawn in this frame. Rust decides whether anything
  /// needs asking and when an old answer expires or a failed read can be retried.
  bool? of(String id, {String? username}) => face(id, username)?.verified;

  // Unlike phone verification, a registration is for one exact alias on
  // one identity. Rust also invalidates its answer on expiry and disconnect.
  Timer? _refresh;
  int? _next;

  bool registered(String id, String username) {
    if (id.isEmpty || username.length < 3 || username.length > 20 || username.contains('@') ||
        username.contains('#') || username.codeUnits.any((c) => c > 127)) {
      return false;
    }
    final row = face(id, username);
    final until = row?.premiumUntil;
    if (row == null || !row.premium || until == null || row.face.id != id || row.face.username != username.toLowerCase()) return false;
    return _fresh(until);
  }

  /// A separate, public display choice. It cannot change who an address
  /// resolves to, and never confers a check on the original username.
  String? displayAs(String id, String? original) {
    if (id.isEmpty) return null;
    final row = face(id, original);
    final until = row?.displayUntil;
    if (row == null || row.face.id != id || until == null || !_fresh(until)) return null;
    return row.displayAs;
  }

  bool _fresh(int until) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (until <= now || until - now > Duration.millisecondsPerMinute) return false;
    // One wake-up for the earliest visible mark, including while the native
    // event loop was suspended. A redraw only requests still-visible faces.
    if (_next == null || _next! > until) {
      _refresh?.cancel();
      _next = until;
      _refresh = Timer(Duration(milliseconds: until - now), () {
        _next = null;
        if (hasListeners) notifyListeners();
      });
    }
    return true;
  }

  core.FaceBadges? face(String id, String? username) {
    final face = (id: id, username: username?.toLowerCase() ?? '');
    if (_drawn.isEmpty) scheduleMicrotask(_show);
    _drawn.add(face);
    return _shown[face];
  }

  bool knows(String id) => _shown.entries.any((entry) => entry.key.id == id && entry.value.verified != null);
  bool get mine => (Me.instance.number ?? '').isNotEmpty;

  Future<void> _show() async {
    if (_ready case final waiting?) await waiting;
    final batch = _drawn.toList();
    _drawn.clear();
    final me = _test ?? Me.instance;
    if (!me.started || batch.isEmpty) return;
    final engine = me.seat.running;
    if (!identical(engine, _core)) {
      reset();
      _core = engine;
      _feed = engine.faceBadges().listen((changes) {
        if (!identical(engine, _core)) return;
        if (changes.replace) _shown.clear();
        for (final one in changes.rows) {
          _shown[one.face] = one;
        }
        if (changes.rows.isNotEmpty || changes.replace) notifyListeners();
      });
    }
    await engine.profileBadges(batch);
  }

  @visibleForTesting
  void reset() {
    _refresh?.cancel();
    _next = null;
    _shown.clear();
    _drawn.clear();
    _core = null;
    unawaited(_feed?.cancel());
    _feed = null;
  }

  @override
  void dispose() {
    reset();
    unawaited(_test?.seat.end());
    super.dispose();
  }
}
