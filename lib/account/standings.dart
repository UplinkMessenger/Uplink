/// When each thing on a list was left: a circle, a space. A copy of the list made before (the account's kept one, another
/// device's) still has it, and is told by the time that it is out of date ([leftSince]).
library;

import 'dart:convert';
import 'dart:math' as math;

import '../app_state.dart';

class Standings {
  Standings(this.key);

  /// Where they are kept, among the device's choices.
  final String key;
  static const _most = 400;
  AppState? _app;

  /// ms since 1970 by the thing's id; below 0 where nobody chose it on this device ([left]'s `mine`): counted here as
  /// any other, and never told to the account's other devices.
  final Map<String, int> _left = {};

  /// Reads what was kept. [undated] are those left before times were kept: as left now, by nobody that can be named, so
  /// they stay left here and are taken from no other device.
  void load(AppState app, Iterable<String> undated) {
    _app = app;
    _left.clear();
    try {
      for (final e in (jsonDecode(app.choice(key, '{}')) as Map).entries) {
        if (e.value is int) _left['${e.key}'] = e.value as int;
      }
    } catch (_) {}
    final now = DateTime.now().millisecondsSinceEpoch;
    final fresh = [for (final id in undated) if (!_left.containsKey(id)) id];
    if (fresh.isEmpty) return;
    for (final id in fresh) {
      _left[id] = -now;
    }
    _keep();
  }

  void clear() => _left.clear();

  /// [id] left, now or [at]; [came] is when it was come to. [mine] is false where the app did it of itself, or another
  /// device had the say.
  void left(String id, {int? at, int came = 0, bool mine = true}) {
    final when = at ?? math.max(DateTime.now().millisecondsSinceEpoch, came + 1), had = _left[id];
    if (had != null && had.abs() > when) return;
    _left[id] = mine ? when : -when;
    _keep();
  }

  /// Whether [id] was left since [at], when a copy of the list says it was come to.
  bool leftSince(String id, int at) => (_left[id]?.abs() ?? -1) >= at;

  /// Now, for coming to [id]: later than it was last left, whichever device's clock said when.
  int after(String id) => math.max(DateTime.now().millisecondsSinceEpoch, (_left[id]?.abs() ?? 0) + 1);

  /// Those left by the person, for the account's other devices.
  Map<String, int> get said => {for (final e in _left.entries) if (e.value > 0) e.key: e.value};

  void _keep() {
    if (_left.length > _most) {
      final old = _left.keys.toList()..sort((a, b) => _left[a]!.abs().compareTo(_left[b]!.abs()));
      old.take(_left.length - _most).forEach(_left.remove);
    }
    _app?.set(key, jsonEncode(_left));
  }
}
