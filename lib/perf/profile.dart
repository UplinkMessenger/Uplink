import 'dart:async';
import 'dart:convert';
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
    _initialCpu = _previousCpu = _boundaryCpu = source.used();
    startMiB = peakMiB = _memory();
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
  Duration? _boundaryCpu;
  Duration? _duringCpu = Duration.zero;
  int _accounted = 0, _summaryMs = 0, _intervalSummary = 0;

  // Measure the whole process at each summary boundary. This includes
  // concurrent UI and other app work and must not be read as model-only CPU.
  void _accountSummary(int now, Duration? cpu) {
    if (_summarizing != null) {
      final ms = math.max(0, now - _accounted);
      _summaryMs += ms;
      _intervalSummary += ms;
      final before = _boundaryCpu;
      if (cpu == null || before == null || cpu < before) {
        _duringCpu = null;
      } else if (_duringCpu != null) {
        _duringCpu = _duringCpu! + (cpu - before);
      }
    }
    _boundaryCpu = cpu;
    _accounted = now;
  }

  final bool benchmark, paced, ollama;
  final QwenModel? model;
  final int refreshHz;
  final CpuSource _source;
  final DateTime Function() _now;
  final DateTime _start;
  final String Function() _screen;
  int get limitSeconds => benchmark ? 120 : 60;
  static const beat = Duration(milliseconds: 100);
  static const trials = 3;

  ProfileEnd? _end;
  ProfileEnd? get end => _end;
  final _finished = Completer<ProfileEnd>();
  Future<ProfileEnd> get finished => _finished.future;
  bool get running => _end == null;
  int _lastBeat = 0, _lastSample = 0;
  int get elapsedMs => running ? math.max(0, _now().difference(_start).inMilliseconds) : _lastSample;
  Duration? _initialCpu, _previousCpu;
  int? startMiB, peakMiB;
  int? get averageCpu => _cpu(_previousCpu, _initialCpu, _lastSample);
  int? get _withSummaries => _summaryMs < 100 ? null : _cpu(_duringCpu, Duration.zero, _summaryMs);
  int? get _withoutSummaries {
    final ms = _lastSample - _summaryMs;
    if (ms < 100 || _initialCpu == null || _duringCpu == null) return null;
    return _cpu(_previousCpu, _initialCpu! + _duringCpu!, ms);
  }

  int? _peakCpu;
  int _hits = 0, _slow = 0, _stalls = 0, _maxLag = 0;
  final _build = <int>[], _raster = <int>[], _span = <int>[];
  final _tasks = <ProfileTask, _Work>{};
  final _loads = <QwenModel, _Work>{};
  QwenModel? _lastModel;
  int _switches = 0;
  final _trials = <int?>[];
  final _samples = <ProfileSample>[];
  List<ProfileSample> get samples => List.unmodifiable(_samples);
  final _slowFrames = <int>[];

  int? _memory() {
    final bytes = _source.memory();
    return bytes == null ? null : (bytes / 1048576).round();
  }

  static int? _cpu(Duration? after, Duration? before, int ms) =>
      after == null || before == null || after < before || ms <= 0 ? null : ((after - before).inMicroseconds / (10 * ms)).round();

  void frame(FrameTiming frame) {
    if (!running || _span.length >= 24000) return;
    final finish = frame.timestampInMicroseconds(FramePhase.rasterFinishWallTime);
    final at = finish == 0 ? elapsedMs : (finish - _start.microsecondsSinceEpoch) ~/ 1000;
    if (at < 0 || at > limitSeconds * 1000) return;
    final ui = frame.buildDuration.inMicroseconds;
    final paint = frame.rasterDuration.inMicroseconds;
    _build.add(ui);
    _raster.add(paint);
    _span.add(frame.totalSpan.inMicroseconds);
    if (math.max(ui, paint) * refreshHz > 1000000) {
      _slow++;
      _slowFrames.add(at);
    }
  }

  void _record(ProfileTask task, int start, bool empty, QwenModel? engine) {
    final end = elapsedMs;
    final ms = math.max(0, end - start);
    _tasks.putIfAbsent(task, _Work.new).add(ms, empty);
    // A warm engine can generate before the first load in this recording.
    // Count changes between observed engines, ignoring failed loads.
    if (engine != null) {
      if (task == ProfileTask.load) _loads.putIfAbsent(engine, _Work.new).add(ms, empty);
      if (task == ProfileTask.generate || (task == ProfileTask.load && !empty)) {
        if (_lastModel != null && _lastModel != engine) _switches++;
        _lastModel = engine;
      }
    }
    if (task == ProfileTask.trial) _trials.add(empty ? null : ms);
  }

  /// Record a sample once a second. Only the heartbeat runs at 10 Hz.
  void tick({bool last = false}) {
    if (!running) return;
    final now = elapsedMs;
    final lag = now - _lastBeat - beat.inMilliseconds;
    _lastBeat = now;
    if (lag >= 50) _stalls++;
    _maxLag = math.max(_maxLag, lag);
    _intervalLag = math.max(_intervalLag, lag);
    final ms = now - _lastSample;
    if (!last && ms < 1000 || ms <= 0) return;
    final used = _source.used();
    final cpu = _cpu(used, _previousCpu, ms);
    if (cpu != null && ms >= 100) _peakCpu = math.max(_peakCpu ?? 0, cpu);
    final memory = _memory();
    if (memory != null) peakMiB = math.max(peakMiB ?? 0, memory);
    final group = _screen().split('/').first;
    final area = const {'settings', 'conversation', 'circle', 'inbox', 'call', 'plugins', 'tldr', 'home', 'shop', 'profile', 'files'}.contains(group)
        ? group
        : 'other';
    _accountSummary(now, used);
    _samples.add(ProfileSample._(now, area, cpu, memory, _intervalLag, _intervalSummary));
    _intervalSummary = 0;
    _intervalLag = 0;
    _lastSample = now;
    _previousCpu = used;
  }

  int _intervalLag = 0;

  void finish(ProfileEnd reason) {
    if (!running) return;
    tick(last: true);
    _atEnd = _summarizing;
    _end = reason;
    if (identical(_active, this)) _active = null;
    for (final times in [_build, _raster, _span]) {
      times.sort();
    }
    _slowFrames.sort();
    var i = 0;
    for (final sample in _samples) {
      while (i < _slowFrames.length && _slowFrames[i] <= sample.at) {
        sample._slow++;
        i++;
      }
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
    'Summary work  $_summaryMs ms · $_hits cache hits',
    if (_tasks[ProfileTask.desktopWait] case final wait?)
      'Desktop matches while waiting  ${wait.count - wait.empty} of ${wait.count} · ${wait.total} ms total',
    if (_tasks[ProfileTask.systemSummary] case final native?)
      'Built-in summaries  ${native.total} ms across ${native.count} requests · ${native.empty} empty',
    if (_withSummaries != null && _withoutSummaries != null)
      'App CPU averaged $_withSummaries% during summaries and $_withoutSummaries% otherwise. 100% represents one core.',
    if (_tasks[ProfileTask.summaryWait] case final wait?) 'Time waiting for summaries  ${wait.total} ms across ${wait.count} requests',
    if (_span.isNotEmpty) '95th percentile  ${_distribution(_build)[1]} ms build · ${_distribution(_raster)[1]} ms raster',
    'Longest timer delay  $_maxLag ms',
  ].join('\n');

  // Nearest-rank percentiles in milliseconds.
  List<num> _distribution(List<int> sorted) => [
    for (final p in [50, 95, 99, 100]) (sorted[(p * sorted.length / 100).ceil() - 1] / 100).round() / 10,
  ];

  FeedbackReport report(String version) {
    if (running) throw StateError('Stop recording before reviewing a profile.');
    final platform = FeedbackReport.thisPlatform;
    final title = benchmark ? 'Summary benchmark' : 'Performance profile';
    final fields = <String, Object?>{
      'schema': 1,
      'test': benchmark ? 'summary-v1' : 'app',
      'version': FeedbackReport.thisVersion(version),
      'platform': platform,
      'build': kReleaseMode
          ? 'release'
          : kProfileMode
          ? 'profile'
          : 'debug',
      'cores': PlatformInfo.numberOfProcessors,
      'durationMs': elapsedMs,
      'end': _end!.name,
      'summaryModelAtStart': model?.label ?? 'system',
      'pacedAtStart': paced,
      'ollamaAtStart': ollama,
      'cpuPctOfOneCore': {'mean': averageCpu, 'peak': _peakCpu},
      'appCpuPctDuringSummaries': _withSummaries,
      'appCpuPctOutsideSummaries': _withoutSummaries,
      'rssMiB': {'start': startMiB, 'peak': peakMiB, 'end': _samples.lastOrNull?.memory},
      'refreshHz': refreshHz,
      'frames': _span.length,
      'overBudget': _slow,
      if (_span.isNotEmpty)
        'frameMs_p50_p95_p99_max': {'build': _distribution(_build), 'raster': _distribution(_raster), 'span': _distribution(_span)},
      'timerLag': {'over50ms': _stalls, 'maxMs': _maxLag},
      'summaryCacheHits': _hits,
      if (_summaryEvents.isNotEmpty) 'summaryEvents': {for (final e in _summaryEvents.entries) e.key.name: e.value},
      'summaryBusyMs': _summaryMs,
      'modelSwitches': _switches,
      if (_loads.isNotEmpty) 'loads_count_totalMs_maxMs_failed': {for (final e in _loads.entries) e.key.label: e.value.row},
      if (_atStart != null) 'summaryInProgressAtStart': _atStart!.name,
      if (_atEnd != null) 'summaryInProgressAtEnd': _atEnd!.name,
      if (benchmark) 'trialMs': _trials,
      'work_count_totalMs_maxMs_empty': {for (final e in _tasks.entries) e.key.name: e.value.row},
    };
    final rows = <List<Object?>>[];
    fields['sampleCount'] = _samples.length;
    fields['samples_endMs_area_cpuPct_rssMiB_lagMs_slowFrames_summaryMs'] = rows;
    // A newline per field keeps the raw ticket legible. Keep valid JSON even
    // on long benchmarks, preferring intervals with stalls and slow frames.
    String encode() => '{\n${fields.entries.map((e) => '"${e.key}": ${jsonEncode(e.value)}').join(',\n')}\n}';
    final ranked = [..._samples]..sort((a, b) => b.score.compareTo(a.score));
    var room = FeedbackReport.textMost - encode().length;
    for (final sample in ranked) {
      final row = sample.row;
      room -= jsonEncode(row).length + 1;
      if (room < 0) break;
      rows.add(row);
    }
    rows.sort((a, b) => (a.first as int).compareTo(b.first as int));
    return FeedbackReport(type: FeedbackType.bug, title: title, text: encode(), platform: platform, version: FeedbackReport.thisVersion(version));
  }
}

class _Work {
  int count = 0, total = 0, longest = 0, empty = 0;
  void add(int ms, bool failed) {
    count++;
    total += ms;
    longest = math.max(longest, ms);
    if (failed) empty++;
  }

  List<int> get row => [count, total, longest, empty];
}

class ProfileSample {
  ProfileSample._(this.at, this.area, this.cpu, this.memory, this.lag, this.summaryMs);
  final int at, lag, summaryMs;
  final String area;
  final int? cpu, memory;
  int _slow = 0;
  int get slow => _slow;
  int get score => lag + slow * 100 + (cpu ?? 0);
  List<Object?> get row => [at, area, cpu, memory, lag, slow, summaryMs];
}
