/// Coalesces overlapping thread read requests while preserving `markRead` intent
/// and allowing larger-window loads to supersede in-flight smaller reads.
class ThreadReadQueue {
  ThreadReadQueue({
    required this.canRun,
    required this.run,
  });

  final bool Function() canRun;
  final Future<void> Function(bool markRead) run;

  Future<void>? _reading;
  bool _again = false;
  bool _wantRead = false;

  /// Requests a read pass. Overlapping calls coalesce into a follow-up pass,
  /// carrying `markRead` forward if any coalesced caller requested it.
  Future<void> request({bool markRead = false}) {
    _again = true;
    _wantRead |= markRead;
    return _reading ??= _drain();
  }

  /// Returns true when a follow-up read is already queued for a larger message
  /// window than [askedLimit], deferring publication and keeping [markRead] for
  /// that follow-up. Same-size reads still publish to avoid starvation under
  /// continuous traffic.
  bool shouldDeferForLargerWindow({
    required int askedLimit,
    required int currentLimit,
    required bool markRead,
  }) {
    if (_again && askedLimit < currentLimit) {
      _wantRead |= markRead;
      return true;
    }
    return false;
  }

  Future<void> _drain() async {
    try {
      while (canRun() && _again) {
        _again = false;
        final mark = _wantRead;
        _wantRead = false;
        try {
          await run(mark);
        } catch (_) {
          if (!_again) rethrow;
          _wantRead |= mark;
        }
      }
    } finally {
      _reading = null;
    }
  }
}
