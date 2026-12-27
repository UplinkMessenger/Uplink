import 'package:uplink_core/uplink_core.dart' show WakeClock, WakeLink, pairTimers, wakeLook;
import 'package:uplink_routes/carrier.dart';

/// Sees that this computer slept, by its clock having run on while no timer of the app's did, and has the app come back
/// as the phone's does on coming back to the screen (Net.resume, lib/main.dart): the relay is asked whether the
/// connection held is there, and dialled at once where it isn't. Nothing did on a computer: a connection that died in
/// its sleep was found by its own pings alone, up to some fifty seconds after the lid was opened, and what had come
/// meanwhile showed only then.
///
/// [look] is called every [every] and as the window is shown again. On time it does nothing, however often; a clock set
/// back is passed over.
class WakeWatch {
  WakeWatch({required this.resume, required this.hub, Duration? every, DateTime Function()? now})
      : every = every ?? Duration(milliseconds: pairTimers().wake),
        _now = now ?? DateTime.now;

  /// Has the app come back after this long.
  final void Function(Duration away) resume;

  /// How the relay's connection stands; null where there is none.
  final CarrierState? Function() hub;

  /// How often [look] comes while the computer is awake.
  final Duration every;
  final DateTime Function() _now;

  WakeClock? _clock;

  void look() {
    final link = switch (hub()) {
      CarrierState.connecting => WakeLink.connecting,
      CarrierState.down => WakeLink.down,
      CarrierState.up => WakeLink.up,
      _ => WakeLink.absent,
    };
    final next = wakeLook(previous: _clock, now: _now().millisecondsSinceEpoch, every: every.inMilliseconds, link: link);
    _clock = next;
    if (next.resume case final ms?) resume(Duration(milliseconds: ms));
  }
}
