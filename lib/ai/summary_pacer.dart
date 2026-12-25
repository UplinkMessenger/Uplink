// The one queue for everything the on-device models write: summaries, the TL;DR dashboard and the chat map.
// It rests between runs, and on a computer waits while the processor is busy (lib/desktop/summary_cpu.dart).
import 'dart:async';
import 'dart:collection';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../app/app_seen.dart';
import '../platform_info.dart';
import '../perf/profile.dart';

typedef SummaryActivity = ({ProfileTask? task, bool waitingForCpu, bool resting, int queued});

/// One lane for the unread list, dashboard and chat map, including system
/// models. A user pressing Summarize can take the next turn during a rest.
class SummaryPacer {
  static final instance = SummaryPacer().._followPhone();
  ValueListenable<bool>? _foreground;
  bool get mayRunAutomatic => _foreground?.value ?? true;

  void _followPhone() {
    if (!PlatformInfo.isAndroid && !PlatformInfo.isIOS) return;
    AppSeen.follow();
    followForeground(AppSeen.front);
  }

  @visibleForTesting
  void followForeground(ValueListenable<bool>? front) {
    _foreground?.removeListener(_visibility);
    _foreground = front;
    _foreground?.addListener(_visibility);
    if (_pending.isNotEmpty) _pump();
  }
  void _visibility() {
    if (!mayRunAutomatic && _pending.isNotEmpty) ProfileSession.summaryEvent(SummaryEvent.backgroundPause);
    _pump();
  }

  static const key = 'pace_summaries';
  static const maxBackgroundRest = Duration(seconds: 20);
  bool Function() paced = () => true;

  // Desktop installs a machine-wide load check. No periodic timer runs
  // while idle. Phone and browser targets keep their own pacing.
  Duration? Function()? cpuDelay;
  final activity = ValueNotifier<SummaryActivity>((task: null, waitingForCpu: false, resting: false, queued: 0));
  ProfileTask? _active;
  bool _waiting = false;
  final _preparing = <Object, ProfileTask>{};
  bool _scheduled = false;

  void _changed() {
    // A widget may enqueue work during build.
    if (_scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      activity.value = (
        task: _active ?? _pending.firstOrNull?.task ?? _preparing.values.firstOrNull,
        waitingForCpu: _active == null && (_waiting || (_pending.isEmpty && _preparing.isNotEmpty)),
        resting: _active == null && !_waiting && _pending.isNotEmpty,
        queued: _pending.length + _preparing.length,
      );
    });
  }

  /// Share CPU checks with history readers so even a cache-only pass yields.
  Future<bool> mayPrepare(ProfileTask task, bool Function() wanted) async {
    final key = Object();
    try {
      while (wanted()) {
        final delay = cpuDelay?.call();
        if (delay == null) return true;
        _preparing[key] = task;
        _changed();
        await Future<void>.delayed(delay);
      }
      return false;
    } finally {
      if (_preparing.remove(key) != null) _changed();
    }
  }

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
    if (task == ProfileTask.manual || task == ProfileTask.trial) {
      _pending.addFirst(request);
    } else {
      _pending.addLast(request);
    }
    _changed();
    _pump();
    return request.result.future;
  }

  void _pump() {
    if (_running) return;
    _wake?.cancel();
    _wake = null;
    _waiting = false;
    _changed();
    while (_pending.isNotEmpty && _pending.first.wanted?.call() == false) {
      final stale = _pending.removeFirst();
      ProfileSession.summaryEvent(SummaryEvent.staleRequest);
      stale.wait?.end(empty: true);
      stale.result.complete(null);
    }
    if (_pending.isEmpty) return;
    // Keep one pending request per producer. Resuming wakes the lane,
    // without repeated background polls or recording a failed generation.
    if (!mayRunAutomatic && _pending.first.task != ProfileTask.manual && _pending.first.task != ProfileTask.trial) return;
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
    final task = _pending.first.task;
    if (task != ProfileTask.manual && task != ProfileTask.trial) {
      final delay = cpuDelay?.call();
      if (delay != null) {
        _waiting = true;
        _wake = Timer(delay, _pump);
        return;
      }
    }
    _running = true;
    _active = task;
    unawaited(_run(_pending.removeFirst()));
  }

  Future<void> _run(_Request request) async {
    request.wait?.end();
    try {
      if (request.wanted?.call() == false) {
        request.result.complete(null);
        return;
      }
      // Preserve any unfinished rest from an earlier (e.g. background) request
      // when a manual/trial request preempts the break.
      final remaining = _idle == null ? Duration.zero : _rest - _idle!.elapsed;
      final carried = remaining > Duration.zero ? remaining : Duration.zero;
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
        final next = paced() ? rest(watch.elapsed, background: background) : Duration.zero;
        _rest = paced() && carried > next ? carried : next;
        _idle = _rest == Duration.zero ? null : (watch..reset());
      }
    } catch (error, stack) {
      request.result.completeError(error, stack);
    } finally {
      _running = false;
      _active = null;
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
