import 'dart:async';

/// When a list that changes with every envelope is written: [soon] after the first change, once for all that come
/// meanwhile. A change that may wait ([arm]'s slow) is written with the next one that may not, [later] after it at most.
class SaveTimer {
  SaveTimer(this._save);

  /// Writes whatever waits.
  final Future<void> Function() _save;

  static const soon = Duration(seconds: 2);
  static const later = Duration(minutes: 5);

  Timer? _timer;
  bool _slow = false;
  bool _closed = false;

  /// Something changed. A slow change never holds up one that isn't.
  void arm({bool slow = false}) {
    if (_closed || (_timer != null && (slow || !_slow))) return;
    _timer?.cancel();
    _slow = slow;
    _timer = Timer(slow ? later : soon, () => unawaited(now()));
  }

  /// Writes what waits now, ahead of its time; nothing where nothing waits.
  Future<void> now() async {
    if (_timer == null) return;
    cancel();
    await _save();
  }

  /// Nothing waits any more: it is being written, or it was forgotten.
  void cancel() {
    _timer?.cancel();
    _timer = null;
  }

  /// Writes what waits now, and nothing that changes after.
  Future<void> close() {
    final last = now();
    _closed = true;
    return last;
  }
}
