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
  StreamSubscription<List<core.FaceBadges>>? _feed;
  final _shown = <core.BadgeFace, core.FaceBadges>{};
  final _drawn = <core.BadgeFace>{};

  /// The screen batches the people drawn in this frame. Rust decides whether anything
  /// needs asking and when an old answer expires or a failed read can be retried.
  bool? of(String id, {String? username}) => face(id, username)?.verified;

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
      _feed = engine.faceBadges().listen((rows) {
        if (rows.isEmpty || _shown.length + rows.length > 4096) _shown.clear();
        for (final one in rows) {
          _shown[one.face] = one;
        }
        if (rows.isNotEmpty) notifyListeners();
      });
    }
    await engine.profileBadges(batch);
  }

  @visibleForTesting
  void reset() {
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
