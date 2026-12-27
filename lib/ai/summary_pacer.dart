// The one queue for everything the on-device models write: summaries, the TL;DR dashboard and the chat map.
// It rests between runs, and on a computer waits while the processor is busy (lib/desktop/summary_cpu.dart).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../app/app_seen.dart';
import '../platform_info.dart';
import '../perf/profile.dart';
import 'summary_prompt.dart';
import 'summary_sync.dart';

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
    if (_probe != null) _visibility();
  }
  void _visibility() {
    if (!mayRunAutomatic && _queued > 0) ProfileSession.summaryEvent(SummaryEvent.backgroundPause);
    _probe?.visibilityChanged();
    if (identical(this, instance)) SummarySync.instance.visibilityChanged();
  }

  static const key = 'pace_summaries';
  static final maxBackgroundRest = Duration(milliseconds: core.recapLocalSettings().backgroundRest);
  bool Function() paced = () => true;

  // Desktop installs a machine-wide load check. No periodic timer runs
  // while idle. Phone and browser targets keep their own pacing.
  Duration? Function()? cpuDelay;
  final activity = ValueNotifier<SummaryActivity>((task: null, waitingForCpu: false, resting: false, queued: 0));
  ProfileTask? _task;
  bool _active = false;
  int _queued = 0;

  void show(ProfileTask? task, int queued, bool active, {bool waiting = false}) {
    _task = task;
    _queued = queued;
    _active = active;
    _waiting = waiting;
    _changed();
  }

  bool _waiting = false;
  final _preparing = <Object, ProfileTask>{};
  bool _scheduled = false;

  void _changed() {
    // A widget may enqueue work during build.
    if (_scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      final status = core.recapActivity(active: _active, waiting: _waiting, queued: _queued, preparing: _preparing.length);
      activity.value = (
        task: _task ?? _preparing.values.firstOrNull,
        waitingForCpu: status.waiting, resting: status.resting, queued: status.count,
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

  static Duration rest(Duration work, {bool background = false}) =>
      Duration(milliseconds: core.recapRest(work.inMilliseconds, background));

  // Isolate benchmark inputs from the account's answers and sharing settings.
  SummarySync? _probe;
  int _number = 0;

  void debugReset() {
    // The benchmark's feeds and timers belong to the clock that opened it.
    _probe?.dispose();
    _probe = null;
    _preparing.clear();
    _scheduled = false;
    show(null, 0, false);
  }

  Future<String?> run(ProfileTask task, Future<String?> Function() generate, {bool Function()? wanted}) {
    final probe = _probe ??= SummarySync(desktop: true, account: () => null, send: (_) async => false)..pacer = this;
    return probe.ask('request ${++_number}', SummaryKind.message, task,
        (_, live) => live() ? generate() : Future.value(null), refresh: true, wanted: wanted);
  }
}
