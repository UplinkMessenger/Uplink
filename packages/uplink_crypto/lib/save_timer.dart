import 'dart:async';

/// When a list that changes with every envelope is written: [soon] after the first change, once for all that come
/// meanwhile.
class SaveTimer {
  SaveTimer(this._save);

  /// Writes whatever waits.
  final Future<void> Function() _save;

  static const soon = Duration(seconds: 2);

  Timer? _timer;

  /// Something changed.
  void arm() => _timer ??= Timer(soon, () {
        cancel();
        unawaited(_save());
      });

  /// Nothing waits any more: it is being written, or it was forgotten.
  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}
