import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';

/// A core for a test of screens: its time begins at [start], and goes by as the test pumps.
AppCore pumpedCore([DateTime? start]) {
  final from = start ?? DateTime.now(), binding = TestWidgetsFlutterBinding.instance;
  DateTime? began;
  DateTime now() {
    if (!binding.inTest) return from;
    final at = binding.clock.now();
    return from.add(at.difference(began ??= at));
  }

  return AppCore(now: now, timer: Timer.new);
}

/// A clock that stands still until a test lets time [pass], for the cores that go by it ([core]).
class StillClock {
  StillClock([DateTime? start]) : _now = start ?? DateTime.now();

  DateTime _now;
  DateTime now() => _now;

  final _due = <_Due>[];
  Timer _timer(Duration after, void Function() then) {
    if (after <= Duration.zero) return Timer(after, then);
    final it = _Due(_due, now().add(after), then);
    _due.add(it);
    return it;
  }

  /// A core of its own for one more install.
  AppCore core() => AppCore(now: now, timer: _timer);

  /// Lets [time] go by. What is due meanwhile is done as its moment comes, once what came before it has had its effect.
  Future<void> pass(Duration time) async {
    final until = now().add(time);
    await _settle();
    while (true) {
      final next = _due.where((it) => !it.at.isAfter(until)).fold<_Due?>(null, (first, it) => first == null || it.at.isBefore(first.at) ? it : first);
      if (next == null) break;
      _due.remove(next);
      _goTo(next.at);
      next.then();
      await _settle();
    }
    _goTo(until);
  }

  void _goTo(DateTime at) => _now = at.isAfter(_now) ? at : _now;

  /// Goes [time] on at once, and does what came due then: what would have been done again and again on the way is done once.
  Future<void> jump(Duration time) async {
    _goTo(now().add(time));
    await pass(Duration.zero);
  }

  static Future<void> _settle() => Future.delayed(const Duration(milliseconds: 5));
}

/// A clock that goes on by itself, and is put ahead by letting time [pass]: for one install whose connections need the
/// real time, and whose friends are told things far apart.
class GoingClock extends StillClock {
  GoingClock([this._base = DateTime.now]);
  final DateTime Function() _base;
  var _ahead = Duration.zero;

  @override
  DateTime now() => _base().add(_ahead);

  @override
  Timer _timer(Duration after, void Function() then) {
    final it = super._timer(after, then);
    if (it is _Due) it.real = Timer(after, () => _due.remove(it) ? then() : null);
    return it;
  }

  @override
  void _goTo(DateTime at) {
    final left = at.difference(now());
    if (left > Duration.zero) _ahead += left;
  }
}

class _Due implements Timer {
  _Due(this._all, this.at, this.then);
  final List<_Due> _all;
  final DateTime at;
  final void Function() then;

  @override
  void cancel() {
    _all.remove(this);
    real?.cancel();
  }

  /// What does it by itself, where the clock goes on.
  Timer? real;
  @override
  bool get isActive => _all.contains(this);
  @override
  int get tick => 0;
}
