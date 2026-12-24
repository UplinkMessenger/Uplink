// Tells lib/ai/summary_pacer.dart to wait while the computer is busy with anything, other programs included.
// Set up by lib/desktop/main.dart. Phones pace themselves without it.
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
  CpuTicks? _previous;
  Duration _at = Duration.zero;
  bool _busy = false;
  Duration? _retry;

  Duration? delay() {
    final now = _elapsed();
    if (now < _ready) return _ready - now;
    final age = now - _at;
    if (_previous != null && age < const Duration(seconds: 2)) {
      return _retry == null ? null : _retry! - age;
    }
    final previous = _previous;
    _at = now;
    try {
      final next = _previous = _read();
      // Unsupported or restricted machines retain ordinary pacing.
      if (next == null) return _retry = null;
      if (previous == null || age > const Duration(seconds: 15)) {
        return _retry = const Duration(seconds: 2);
      }
      final total = next.total - previous.total;
      final busy = next.busy - previous.busy;
      if (total <= 0 || busy < 0 || busy > total) return _retry = const Duration(seconds: 2);
      // Hysteresis avoids rapid stop/start near the threshold.
      _busy = busy / total >= (_busy ? .30 : .40);
      return _retry = _busy ? const Duration(seconds: 8) : null;
    } catch (_) {
      _previous = null;
      return _retry = null;
    }
  }
}
