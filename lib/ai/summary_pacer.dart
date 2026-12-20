import 'dart:async';
import 'dart:collection';

import 'package:clock/clock.dart';

import '../perf/profile.dart';

/// One lane for the unread list, dashboard and chat map, including system
/// models. A user pressing Summarize can take the next turn during a rest.
class SummaryPacer {
  static final instance = SummaryPacer();
  static const key = 'pace_summaries';
  static const maxBackgroundRest = Duration(seconds: 20);
  bool Function() paced = () => true;

  final _pending = Queue<_Request>();
  bool _running = false;
  Timer? _wake;
  Stopwatch? _idle;
  Duration _rest = Duration.zero;

  // No tail timer. Time between requests already counts toward the break.
  // Background generation targets about a third of the available time.
  static Duration rest(Duration work, {bool background = false}) {
    if (work < const Duration(milliseconds: 32)) return Duration.zero;
    if (background) return Duration(milliseconds: (work.inMilliseconds * 2).clamp(1000, maxBackgroundRest.inMilliseconds));
    return Duration(milliseconds: (work.inMilliseconds ~/ 2).clamp(50, 2000));
  }

  Future<String?> run(ProfileTask task, Future<String?> Function() generate, {bool Function()? wanted}) {
    final request = _Request(task, generate, wanted);
    if (task == ProfileTask.manual) {
      _pending.addFirst(request);
    } else {
      _pending.addLast(request);
    }
    _pump();
    return request.result.future;
  }

  void _pump() {
    if (_running || _pending.isEmpty) return;
    _wake?.cancel();
    final wait = _rest - (_idle?.elapsed ?? Duration.zero);
    if (_pending.first.task != ProfileTask.manual && paced() && wait > Duration.zero) {
      // The timer itself completes the break. Don't re-arm it on clock
      // rounding differences or when a test advances timers independently.
      _wake = Timer(wait, () {
        _rest = Duration.zero;
        _idle = null;
        _pump();
      });
      return;
    }
    _running = true;
    unawaited(_run(_pending.removeFirst()));
  }

  Future<void> _run(_Request request) async {
    request.wait?.end();
    try {
      if (request.wanted?.call() == false) {
        request.result.complete(null);
        return;
      }
      // Use monotonic time on a device. Where a zone supplies a clock,
      // measure the request and the break on the same timeline as its timers.
      final watch = (clock == const Clock() ? Stopwatch() : clock.stopwatch())..start();
      ProfileSession.summaryChanged(request.task);
      final span = ProfileSession.begin(request.task);
      String? answer;
      try {
        answer = await request.generate();
        request.result.complete(answer);
      } finally {
        ProfileSession.summaryChanged(null);
        span?.end(empty: answer == null);
        final background = request.task == ProfileTask.dashboard || request.task == ProfileTask.prefetch || request.task == ProfileTask.week;
        _rest = paced() ? rest(watch.elapsed, background: background) : Duration.zero;
        _idle = _rest == Duration.zero ? null : (watch..reset());
      }
    } catch (error, stack) {
      request.result.completeError(error, stack);
    } finally {
      _running = false;
      _pump();
    }
  }
}

class _Request {
  _Request(this.task, this.generate, this.wanted);
  final ProfileTask task;
  final Future<String?> Function() generate;
  final bool Function()? wanted;
  final result = Completer<String?>();
  final wait = ProfileSession.begin(ProfileTask.summaryWait);
}
