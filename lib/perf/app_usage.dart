/// What the app itself is spending, measured from inside it, for the Performance plugin (lib/plugins/performance.dart).
///
/// While it runs it reads, every two seconds (every ten with the app put away): how much processor time the whole app
/// used since the last reading, as a share of one core; how much memory it holds; how many frames it drew and how long
/// the slowest took. It writes a line to its log for each **spike**: the processor at half a core or more, a frame of
/// a tenth of a second or more, or the app's own thread held up for three tenths of a second (a reading that came
/// late: nothing else ran in the meantime, which is what a frozen window is). And once a minute it writes what the
/// minute came to, with the busiest threads by name where the system says them (Android and Linux), so that a log
/// copied from a phone says where its battery went.
///
/// The raw log stays local. Sharing a separate, bounded profile requires review and an explicit send.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../ai/qwen.dart';
import '../ai/summary_pacer.dart';
import '../app/app_seen.dart';
import '../ai/local_ai.dart';
import 'cpu_reading.dart';
import 'cpu_source.dart';
import 'profile.dart';

/// One reading.
@immutable
class UsageSample {
  const UsageSample({required this.at, this.cpu, this.memory, this.frames = 0, this.worstFrame = Duration.zero, this.seen = true});
  final DateTime at;

  /// The processor time used since the reading before, as a percentage of one core (200 is two cores flat out); null
  /// where the system can't say.
  final double? cpu;

  /// Memory held, in bytes; null where unknown.
  final int? memory;

  /// Frames drawn since the reading before, and how long the slowest took to build and paint.
  final int frames;
  final Duration worstFrame;

  /// Whether the app could be seen ([AppSeen]).
  final bool seen;
}

class AppUsage extends ChangeNotifier {
  AppUsage({CpuSource? source, DateTime Function()? now})
      : _source = source ?? makeCpuSource(),
        _now = now ?? DateTime.now;

  /// The app's own.
  static AppUsage instance = AppUsage();

  final CpuSource _source;
  final DateTime Function() _now;

  /// How often a reading is taken while the app can be seen, and while it is put away.
  static final _policy = core.meterPolicy();
  static final every = Duration(microseconds: _policy.seen);
  static final awayEvery = Duration(microseconds: _policy.away);
  static final _period = {true: every, false: awayEvery};

  /// How often the log is given a line of what the time since the last came to.
  static final summaryEvery = Duration(microseconds: _policy.summary);

  /// The processor's share of one core at which a reading is a spike.
  static final spikeAt = _policy.spike;

  /// A frame this long is a spike, and so is the app's thread held up this long past a reading's time.
  static final slowFrame = Duration(microseconds: _policy.slow);
  static final stallAt = Duration(microseconds: _policy.stall);

  /// A reading this late was not the app being busy: the device was asleep.
  static final asleepAt = Duration(microseconds: _policy.asleep);

  /// How many readings are kept for the row's little graph, and how many lines the log holds.
  static final historyMost = _policy.history;
  static final logMost = _policy.log;

  /// The readings, oldest first.
  final List<UsageSample> history = [];
  UsageSample? get last => history.isEmpty ? null : history.last;

  /// The log's lines, oldest first, each beginning with its time.
  final List<String> log = [];

  /// How many spikes since it was started.
  int spikes = 0;

  /// What a copied log begins with: the app, its version and the device, said by whoever starts it.
  String about = 'Uplink';

  Timer? _timer;
  bool get running => _timer != null;
  DateTime? _started;

  ProfileSession? _profile;
  ProfileSession? get profile => _profile;
  Timer? _heartbeat;

  void record({required bool benchmark, required int refreshHz, required String Function() screen}) {
    final rate = core.meterRecord(running: running, recording: _heartbeat != null, seen: AppSeen.now.value, rate: refreshHz);
    if (rate == null) return;
    final p = ProfileSession(
      benchmark: benchmark,
      model: Qwen.instance.summaryModel,
      ollama: Qwen.instance.usingOllama,
      paced: SummaryPacer.instance.paced(),
      refreshHz: rate,
      source: _source,
      now: _now,
      screen: screen,
    );
    _profile = p;
    _heartbeat = Timer.periodic(ProfileSession.beat, (timer) {
      p.tick();
      final end = core.meterHeartbeat(benchmark, timer.tick);
      if (end != null) finishProfile(ProfileEnd.values.byName(end));
    });
    if (benchmark) unawaited(_benchmark(p));
    notifyListeners();
  }

  Future<void> _benchmark(ProfileSession p) async {
    ProfileEnd reason;
    try {
      reason = await LocalAi.instance.benchmark(p);
    } catch (_) {
      reason = ProfileEnd.failed;
    }
    if (identical(_profile, p) && p.running) finishProfile(reason);
  }

  void finishProfile([ProfileEnd reason = ProfileEnd.stopped]) {
    if (_heartbeat == null) return;
    _heartbeat?.cancel();
    _heartbeat = null;
    _profile!.finish(reason);
    notifyListeners();
  }

  // Only the snapshot of OS thread counters stays here between minutes.
  core.UsageWindow? _window;
  core.UsageFrames? _counters;
  Map<String, Duration>? _summaryThreads;

  core.UsageControl _control(core.UsageControlEvent event, {DateTime? at, Duration? used}) {
    final next = core.usageControl(
      prior: _window, event: event, at: at?.microsecondsSinceEpoch,
      used: used?.inMicroseconds, seen: AppSeen.now.value,
    );
    _window = next.window;
    return next;
  }

  /// Begins reading. Safe to call again.
  void start() {
    if (_timer != null) return;
    final now = _now();
    _started = now;
    final used = _source.used();
    _summaryThreads = _source.threads();
    _control(core.UsageControlEvent.start, at: now, used: used);
    _say(now, 'Started. ${used == null ? 'This device does not say how much of the processor the app uses: frames, memory and stalls only.' : 'Reading every ${every.inSeconds} s, every ${awayEvery.inSeconds} s while put away.'}');
    try {
      SchedulerBinding.instance.addTimingsCallback(_drawn);
    } catch (_) {
      // No app to draw frames (a plain test).
    }
    AppSeen.follow();
    AppSeen.now.addListener(_seenChanged);
    _arm();
  }

  /// Stops reading. The log and the readings stay until it is started again.
  void stop() {
    if (_timer == null) return;
    finishProfile();
    _timer?.cancel();
    _timer = null;
    AppSeen.now.removeListener(_seenChanged);
    try {
      SchedulerBinding.instance.removeTimingsCallback(_drawn);
    } catch (_) {}
    _say(_now(), 'Stopped.');
    notifyListeners();
  }

  /// Forgets the log, the readings and the count of spikes.
  void clear() {
    finishProfile();
    _profile = null;
    log.clear();
    history.clear();
    spikes = 0;
    _control(core.UsageControlEvent.clear);
    notifyListeners();
  }

  void _arm() {
    _timer?.cancel();
    // Following the platform or notifying listeners may have changed visibility.
    _timer = Timer.periodic(_period[AppSeen.now.value]!, (_) => sample());
  }

  void _seenChanged() {
    if (_timer == null) return;
    final plan = _control(core.UsageControlEvent.visibility);
    if (plan.finish case final reason?) finishProfile(ProfileEnd.values.byName(reason));
    _say(_now(), AppSeen.now.value ? 'Brought back.' : 'Put away.');
    // A reading now, so that what was spent out of sight is not counted with what is spent in sight; and no stall is
    // read into the gap, since a phone holds a put-away app's timers back itself.
    sample(gap: true);
    _arm();
  }

  void _drawn(List<FrameTiming> timings) {
    final frames = [for (final t in timings) ProfileSession.timing(t)];
    _profile?.capture(timings, frames);
    final now = _now();
    final batch = core.usageDrawn(prior: _counters, frames: frames, now: now.microsecondsSinceEpoch);
    _counters = batch.counters;
    if (batch.spike case final i?) {
      final t = timings[i];
      final took = t.buildDuration + t.rasterDuration;
      _spike(now, 'A frame took ${took.inMilliseconds} ms (building ${t.buildDuration.inMilliseconds}, painting ${t.rasterDuration.inMilliseconds}).');
    }
  }

  /// One reading, now. [gap]: the time since the last was not this one's own period (the app was just put away or
  /// brought back), so being late says nothing.
  void sample({bool gap = false}) {
    final now = _now();
    final seen = AppSeen.now.value;
    final step = core.usageSample((
      window: _window, counters: _counters, at: now.microsecondsSinceEpoch,
      used: _source.used()?.inMicroseconds, gap: gap, seen: seen, history: history.length,
    ));
    final next = step.reading;
    if (next.sleep) {
      _say(now, 'Nothing was read for ${_span(Duration(microseconds: step.elapsed))}: the device slept, or the app was set aside.');
    } else if (next.stall) {
      _spike(now, 'The app was held up for ${Duration(microseconds: next.late).inMilliseconds} ms: nothing else on its thread ran in that time.');
    }
    _window = step.window;
    _counters = step.counters;
    final cpu = next.cpu;
    history.add(UsageSample(at: now, cpu: cpu, memory: _source.memory(), frames: step.frames,
        worstFrame: Duration(microseconds: step.worst), seen: seen));
    if (step.drop != 0) history.removeRange(0, step.drop);
    if (next.spike) _spike(now, 'The processor at ${cpu!.round()}% of a core.');
    if (next.mean case final mean?) {
      _say(now, 'Back to ${cpu!.round()}%, after ${_span(Duration(microseconds: next.lasted))} at ${mean.round()}% on average.');
    }
    if (next.sleep) _summaryThreads = _source.threads();
    if (step.minute case final minute?) _summary(now, minute);
    notifyListeners();
  }

  void _summary(DateTime now, core.UsageSummary minute) {
    final wall = Duration(microseconds: minute.wall);
    final bytes = _source.memory(), threads = _source.threads();
    List<core.ThreadReading>? counters(Map<String, Duration>? values) =>
        values == null ? null : [for (final e in values.entries) (name: e.key, micros: e.value.inMicroseconds)];
    final totals = core.usageMinute((
      wall: minute.wall, cpu: _window?.used, before: minute.before,
      memory: bytes, seen: minute.seen, away: minute.away,
      threads: counters(threads), earlier: counters(_summaryThreads),
    ));
    final parts = <String>[
      if (totals.cpu case final cpu?) 'processor ${_pct(cpu)} of a core on average, ${_pct(minute.peak)} at most',
      if (totals.memory case final memory?) 'memory $memory MB',
      if (minute.frames > 0) '${minute.frames} frames${minute.slow > 0 ? ' (${minute.slow} slow)' : ''}',
      if (totals.busy.isNotEmpty) 'threads: ${totals.busy.map((t) => '${t.name} ${_pct(t.percent)}').join(', ')}',
    ];
    final where = switch (totals.visibility) {
      'away' => 'Put away, ',
      'mixed' => 'Partly put away, ',
      _ => '',
    };
    if (parts.isNotEmpty) _say(now, '$where${_span(wall)}: ${parts.join('; ')}.');
    _summaryThreads = threads;
  }

  void _spike(DateTime at, String what) {
    spikes++;
    _say(at, 'Spike: $what');
    if (_timer != null) notifyListeners();
  }

  void _say(DateTime at, String what) {
    log.add('${_clock(at)}  $what');
    if (log.length > logMost) log.removeRange(0, log.length - logMost);
  }

  /// The log as words to copy: what it is of, when it began, how many spikes, then every line.
  String text() {
    final started = _started;
    return [
      '$about: performance log',
      if (started != null) 'Began ${started.year}-${_two(started.month)}-${_two(started.day)} ${_clock(started)}; $spikes ${spikes == 1 ? 'spike' : 'spikes'}.',
      '',
      ...log,
    ].join('\n');
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
  static String _clock(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';

  /// "3%", "0.4%" under one, "112%".
  static String _pct(double p) => p < 1 ? '${p.toStringAsFixed(1)}%' : '${p.round()}%';

  /// "58 s", "2 min 5 s".
  static String _span(Duration d) => d.inSeconds < 60 ? '${d.inSeconds} s' : '${d.inMinutes} min ${d.inSeconds % 60} s';

  /// A reading in a few words, for the row: "3%", or "–" where unknown.
  static String cpuWords(double? cpu) => cpu == null ? '–' : _pct(cpu);
}
