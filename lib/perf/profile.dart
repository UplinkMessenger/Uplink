import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/foundation.dart';

import '../ai/qwen.dart' show QwenModel;
import '../feedback/feedback_api.dart';
import '../platform_info.dart';
import 'cpu_reading.dart';

/// Only fixed categories and numbers enter the profile. In particular, never
/// use a route name, message, cache key, exception or thread name as a label.
enum SummaryEvent { savedUnread, savedMap, desktopMatch, shortInput, unreadFailure, mapFailure, backgroundPause, staleRequest }

enum ProfileTask { unread, dashboard, week, map, prefetch, manual, trial, summaryWait, replies, engineWait, load, generate, mapPrep, dashboardRefresh, desktopWait, systemSummary }

enum ProfileEnd { completed, stopped, hidden, timeout, unavailable, failed, changedModel }

class ProfileSpan {
  ProfileSpan._(this._session, this.task, this._model) : _start = _session.elapsedMs;
  final ProfileSession _session;
  final ProfileTask task;
  final QwenModel? _model;
  final int _start;

  void end({bool empty = false}) {
    if (!_session.running) return;
    _session._record(task, _start, empty, _model);
  }
}

/// Bounded foreground recording. Frame timings arrive in batches in release
/// builds. Place frames by raster completion time, not callback delivery.
class ProfileSession {
  ProfileSession({
    required this.benchmark,
    required this.model,
    this.ollama = false,
    required this.paced,
    required this.refreshHz,
    required CpuSource source,
    required DateTime Function() now,
    required String Function() screen,
  }) : _source = source,
       _now = now,
       _screen = screen,
       _start = now() {
    _window = core.profileWindow(source.used()?.inMicroseconds, _source.memory());
    _atStart = _summarizing;
    _active = this;
  }

  static ProfileSession? _active;
  static ProfileSpan? begin(ProfileTask task, {QwenModel? model}) {
    final session = _active;
    return session == null ? null : ProfileSpan._(session, task, model);
  }

  // Only fixed categories enter the report. No conversation or content IDs.
  static void summaryEvent(SummaryEvent event) {
    _active?._summaryEvents.update(event, (count) => count + 1, ifAbsent: () => 1);
  }

  final _summaryEvents = <SummaryEvent, int>{};
  static void cacheHit() => _active?._hits++;

  // The pacer only runs one summary at a time. Remember its category so a
  // recording can start in the middle of a slow generation.
  static ProfileTask? _summarizing;
  static void summaryChanged(ProfileTask? next) {
    final p = _active;
    if (p != null) p._accountSummary(p.elapsedMs, p._source.used());
    _summarizing = next;
  }

  ProfileTask? _atStart, _atEnd;
  late core.ProfileWindow _window;
  core.ProfilePulse? _pulse;

  // Includes all app work concurrent with the summary, not only the model.
  void _accountSummary(int now, Duration? cpu) {
    _window = core.profileBoundary(prior: _window, now: now, active: _summarizing != null, used: cpu?.inMicroseconds);
  }

  final bool benchmark, paced, ollama;
  final QwenModel? model;
  final int refreshHz;
  final CpuSource _source;
  final DateTime Function() _now;
  final DateTime _start;
  final String Function() _screen;
  int get limitSeconds => core.meterLimit(benchmark);
  static final beat = Duration(milliseconds: core.meterPolicy().beat);
  static final trials = core.meterPolicy().trials;

  ProfileEnd? _end;
  ProfileEnd? get end => _end;
  final _finished = Completer<ProfileEnd>();
  Future<ProfileEnd> get finished => _finished.future;
  bool get running => _end == null;
  int get _lastSample => _pulse?.sample ?? 0;
  int get elapsedMs => running ? math.max(0, _now().difference(_start).inMilliseconds) : _lastSample;
  int? get startMiB => _window.startMemory;
  int? get peakMiB => _window.peakMemory;
  core.ProfileCpus get _cpus => core.profileCpus(
    after: _window.previous, before: _window.initial, ms: _lastSample, busy: _window.busy, during: _window.during,
  );
  int? get averageCpu => _cpus.average;

  int _hits = 0, _slow = 0;
  final _build = <int>[], _raster = <int>[], _span = <int>[];
  final _tasks = <ProfileTask, core.ProfileCounts>{};
  final _loads = <QwenModel, core.ProfileCounts>{};
  String? _lastModel;
  int _switches = 0;
  final _trials = <int?>[];
  final _samples = <ProfileSample>[];
  List<ProfileSample> get samples => List.unmodifiable(_samples);
  final _slowFrames = <int>[];

  static core.MeterTiming timing(FrameTiming frame) => (
    build: frame.buildDuration.inMicroseconds,
    paint: frame.rasterDuration.inMicroseconds,
    finish: frame.timestampInMicroseconds(FramePhase.rasterFinishWallTime),
  );

  void frame(FrameTiming frame) => capture([frame], [timing(frame)]);

  void capture(List<FrameTiming> timings, List<core.MeterTiming> frames) {
    if (!running) return;
    final kept = core.meterFrames(
      frames: frames, count: _span.length, start: _start.microsecondsSinceEpoch,
      elapsed: elapsedMs, benchmark: benchmark, rate: refreshHz,
    );
    for (final row in kept) {
      _build.add(frames[row.index].build);
      _raster.add(frames[row.index].paint);
      _span.add(timings[row.index].totalSpan.inMicroseconds);
      if (row.lag case final at?) {
        _slow++;
        _slowFrames.add(at);
      }
    }
  }

  void _record(ProfileTask task, int start, bool empty, QwenModel? engine) {
    final update = core.profileAccumulate((
      task: task.name, start: start, end: elapsedMs, empty: empty, model: engine?.name,
      counts: _tasks[task], loads: engine == null ? null : _loads[engine], prior: _lastModel, switches: _switches,
    ));
    _tasks[task] = update.counts;
    if (update.loads case final counts?) _loads[engine!] = counts;
    _switches = update.switches;
    _lastModel = update.model;
    if (update.trial) _trials.add(update.trialMs);
  }

  /// Record a sample once a second. Only the heartbeat runs at 10 Hz.
  void tick({bool last = false}) {
    if (!running) return;
    final tick = _pulse = core.profileTick(prior: _pulse, now: elapsedMs, last: last);
    if (!tick.due) return;
    final sample = core.profileMeasure(
      prior: _window, now: tick.beat, elapsed: tick.elapsed, active: _summarizing != null,
      used: _source.used()?.inMicroseconds, bytes: _source.memory(), screen: _screen(),
    );
    _window = sample.window;
    _samples.add(ProfileSample._(tick.beat, sample.area, sample.cpu, sample.memory, tick.lag, sample.summary));
  }

  void finish(ProfileEnd reason) {
    if (!running) return;
    tick(last: true);
    _atEnd = _summarizing;
    _end = reason;
    if (identical(_active, this)) _active = null;
    final slow = core.profileSlow(_slowFrames, [for (final sample in _samples) sample.at]);
    for (final (i, sample) in _samples.indexed) {
      sample._slow = slow[i];
    }
    _finished.complete(reason);
  }

  String get summary {
    final trialsDone = _trials.whereType<int>().length;
    final frames = _span.isEmpty ? 'No frames yet' : '$_slow of ${_span.length} frames over budget';
    return [
      if (benchmark) '$trialsDone of $trials summaries returned',
      if (!running && _end != ProfileEnd.completed)
        switch (_end) {
          ProfileEnd.unavailable => 'No local summary model available',
          ProfileEnd.hidden => 'Stopped when the app was hidden',
          ProfileEnd.changedModel => 'Model changed',
          ProfileEnd.timeout => 'Time limit reached',
          ProfileEnd.failed => 'Benchmark failed',
          _ => 'Stopped early',
        },
      frames,
      if (averageCpu case final cpu?) '$cpu% CPU',
      if (peakMiB case final memory?) '$memory MiB peak',
    ].join(' · ');
  }

  String get details => [
    '${model?.label ?? 'System model'} · pacing ${paced ? 'on' : 'off'} · ${(elapsedMs / 1000).toStringAsFixed(1)} s recorded',
    if (_trials.isNotEmpty) 'Summary runs in ms  ${_trials.map((ms) => ms?.toString() ?? 'empty').join(' / ')}',
    if (_tasks[ProfileTask.load] case final loads?) 'Qwen loading  ${loads.total} ms across ${loads.count} ${loads.count == 1 ? 'load' : 'loads'}',
    if (_switches > 0) 'Qwen model switches  $_switches',
    for (final e in _loads.entries)
      '${e.key.label}  ${e.value.count} ${e.value.count == 1 ? 'attempt' : 'attempts'} · ${e.value.total} ms total · ${e.value.empty} failed',
    if (_tasks[ProfileTask.generate] case final runs?)
      'Qwen generation  ${runs.total} ms across ${runs.count} ${runs.count == 1 ? 'request' : 'requests'}',
    'Summary work  ${_window.busy} ms · $_hits cache hits',
    if (_tasks[ProfileTask.desktopWait] case final wait?)
      'Desktop matches while waiting  ${wait.count - wait.empty} of ${wait.count} · ${wait.total} ms total',
    if (_tasks[ProfileTask.systemSummary] case final native?)
      'Built-in summaries  ${native.total} ms across ${native.count} requests · ${native.empty} empty',
    if (_cpus case (average: _, during: final during?, outside: final outside?))
      'App CPU averaged $during% during summaries and $outside% otherwise. 100% represents one core.',
    if (_tasks[ProfileTask.summaryWait] case final wait?) 'Time waiting for summaries  ${wait.total} ms across ${wait.count} requests',
    if (_span.isNotEmpty) '95th percentile  ${_distribution(_build)[1]} ms build · ${_distribution(_raster)[1]} ms raster',
    'Longest timer delay  ${_pulse?.peak ?? 0} ms',
  ].join('\n');

  // Nearest-rank percentiles in milliseconds.
  List<num> _distribution(List<int> times) => core.profileDistribution(times);

  FeedbackReport report(String version) {
    if (running) throw StateError('Stop recording before reviewing a profile.');
    final platform = FeedbackReport.thisPlatform;
    final title = benchmark ? 'Summary benchmark' : 'Performance profile';
    final cpus = _cpus;
    final text = core.meterReport(
      report: (
        version: FeedbackReport.thisVersion(version), platform: platform, release: kReleaseMode, profile: kProfileMode,
        cores: PlatformInfo.numberOfProcessors, benchmark: benchmark, duration: elapsedMs, end: _end!.name,
        model: model?.label, paced: paced, ollama: ollama, average: cpus.average, peak: _window.peakCpu,
        during: cpus.during, outside: cpus.outside, startMemory: startMiB, peakMemory: peakMiB,
        refresh: refreshHz, over: _slow, build: _build, raster: _raster, span: _span, stalls: _pulse?.stalls ?? 0, lag: _pulse?.peak ?? 0,
        hits: _hits, events: [for (final e in _summaryEvents.entries) (name: e.key.name, count: e.value)],
        busy: _window.busy, switches: _switches, loads: [for (final e in _loads.entries) (name: e.key.label, row: e.value.row)],
        started: _atStart?.name, finished: _atEnd?.name, trials: _trials,
        work: [for (final e in _tasks.entries) (name: e.key.name, row: e.value.row)],
      ),
      samples: [for (final s in _samples)
        (at: s.at, area: s.area, cpu: s.cpu, memory: s.memory, lag: s.lag, slow: s.slow, summary: s.summaryMs)],
      limit: FeedbackReport.textMost,
    );
    return FeedbackReport(type: FeedbackType.bug, title: title, text: text, platform: platform, version: FeedbackReport.thisVersion(version));
  }
}

extension on core.ProfileCounts {
  List<int> get row => [count, total, longest, empty];
}

class ProfileSample {
  ProfileSample._(this.at, this.area, this.cpu, this.memory, this.lag, this.summaryMs);
  final int at, lag, summaryMs;
  final String area;
  final int? cpu, memory;
  int _slow = 0;
  int get slow => _slow;
  int get score => core.profileSampleScore(lag: lag, slow: slow, cpu: cpu);
  List<Object?> get row => [at, area, cpu, memory, lag, slow, summaryMs];
}
