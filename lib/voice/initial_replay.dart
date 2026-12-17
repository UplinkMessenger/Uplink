import 'dart:async';

/// A relay answers a join *before* replaying its packets, oldest first. Peers
/// can also answer in several parts. Neither sends a final packet. Only for
/// a cold view, wait for a pause in that first burst before showing it.
/// This never delays taking, storing or forwarding the data.
class InitialReplay {
  InitialReplay(this.onReady);

  final void Function() onReady;
  Timer? _pause, _limit;
  int _pending = 0;
  Completer<bool>? _refresh;

  /// Allow a round trip for the first reply, then a shorter gap between
  /// batches. A busy room must still become usable.
  static const firstReply = Duration(milliseconds: 800);
  static const quiet = Duration(milliseconds: 250);
  static const maximum = Duration(seconds: 4);

  void start({Duration wait = firstReply}) {
    _limit ??= Timer(maximum, _finish);
    _pause?.cancel();
    if (_pending == 0) _pause = Timer(wait, _finish);
  }

  void received() {
    if (_limit != null) start(wait: quiet);
  }

  /// A batch being verified is still arriving. Keep the overall deadline.
  Future<void> track(Future<void> work, {Duration wait = quiet}) {
    _pending++;
    _pause?.cancel();
    return work.whenComplete(() {
      if (--_pending == 0 && _limit != null) start(wait: wait);
    });
  }

  /// An explicit refresh also waits for the join. A failed or stalled
  /// request restores the saved view and reports the failure to its caller.
  Future<bool> refresh(Future<void> Function() request) {
    final done = _refresh = Completer<bool>();
    start();
    unawaited(
      track(Future.sync(request), wait: firstReply).catchError((_) {
        if (_limit != null) _finish(success: false);
      }),
    );
    return done.future;
  }

  void _finish({bool success = true}) {
    _refresh?.complete(success && _pending == 0);
    _refresh = null;
    cancel();
    onReady();
  }

  void cancel() {
    _refresh?.complete(false);
    _refresh = null;
    _pause?.cancel();
    _limit?.cancel();
    _pause = _limit = null;
  }
}
