import 'dart:async';

import 'package:ghost_messaging/app_core.dart';

/// A clock that stands still until a test lets time [pass], for the cores that go by it ([core]).
class StillClock {
  StillClock([DateTime? start]) : _now = start ?? DateTime.now();

  DateTime _now;
  DateTime now() => _now;

  final _due = <_Due>[];
  Timer _timer(Duration after, void Function() then) {
    if (after <= Duration.zero) return Timer(after, then);
    final it = _Due(_due, _now.add(after), then);
    _due.add(it);
    return it;
  }

  /// A core of its own for one more install.
  AppCore core() => AppCore(now: now, timer: _timer);

  /// Lets [time] go by. What is due meanwhile is done as its moment comes, once what came before it has had its effect.
  Future<void> pass(Duration time) async {
    final until = _now.add(time);
    await _settle();
    while (true) {
      final next = _due.where((it) => !it.at.isAfter(until)).fold<_Due?>(null, (first, it) => first == null || it.at.isBefore(first.at) ? it : first);
      if (next == null) break;
      _due.remove(next);
      if (next.at.isAfter(_now)) _now = next.at;
      next.then();
      await _settle();
    }
    _now = until;
  }

  /// Goes [time] on at once, and does what came due then: what would have been done again and again on the way is done once.
  Future<void> jump(Duration time) async {
    _now = _now.add(time);
    await pass(Duration.zero);
  }

  static Future<void> _settle() => Future.delayed(const Duration(milliseconds: 5));
}

class _Due implements Timer {
  _Due(this._all, this.at, this.then);
  final List<_Due> _all;
  final DateTime at;
  final void Function() then;

  @override
  void cancel() => _all.remove(this);
  @override
  bool get isActive => _all.contains(this);
  @override
  int get tick => 0;
}
