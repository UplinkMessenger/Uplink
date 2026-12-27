// Tells lib/ai/summary_pacer.dart to wait while the computer is busy with anything, other programs included.
// Set up by lib/desktop/main.dart. Phones pace themselves without it.
import 'package:uplink_core/uplink_core.dart' as core;
import '../perf/cpu_source.dart';

typedef CpuTicks = ({int busy, int total});

/// Sample only when a background job is about to start. Two nearby readings
/// measure actual machine utilization, including work in other processes.
class SummaryCpu {
  SummaryCpu({CpuTicks? Function()? read, Duration Function()? elapsed, Duration startup = Duration.zero})
      : _read = read ?? systemCpuTicks,
        _elapsed = elapsed ?? _time {
    _ready = _elapsed() + startup;
  }
  late final Duration _ready;
  static final _watch = Stopwatch()..start();
  static Duration _time() => _watch.elapsed;
  final CpuTicks? Function() _read;
  final Duration Function() _elapsed;
  core.DeskCpuState? _state;

  Duration? delay() {
    final now = _elapsed().inMicroseconds;
    final plan = core.deskCpuPoll(state: _state, now: now, ready: _ready.inMicroseconds);
    var delay = plan.delay;
    if (plan.read) {
      CpuTicks? ticks;
      try {
        ticks = _read();
      } catch (_) {
        // A failed OS read, like an unsupported machine, returns no counters.
      }
      final next = core.deskCpuSample(state: _state, now: now, ticks: ticks);
      _state = next;
      delay = next.retry;
    }
    return delay == null ? null : Duration(microseconds: delay);
  }
}
