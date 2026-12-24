import 'package:uplink_routes/carrier.dart';

/// Sees that this computer slept, by its clock having run on while no timer of the app's did, and has the app come back
/// as the phone's does on coming back to the screen (Net.resume, lib/main.dart): the relay is asked whether the
/// connection held is there, and dialled at once where it isn't. Nothing did on a computer: a connection that died in
/// its sleep was found by its own pings alone, up to some fifty seconds after the lid was opened, and what had come
/// meanwhile showed only then.
///
/// [look] is called by a timer that runs already ([CircleFallback.onTick], every [every]) and as the window is shown
/// again. On time it does nothing, however often; a clock set back is passed over.
class WakeWatch {
  WakeWatch({required this.resume, required this.hub, this.every = const Duration(seconds: 10), DateTime Function()? now}) : _now = now ?? DateTime.now;

  /// Has the app come back after this long.
  final void Function(Duration away) resume;

  /// How the relay's connection stands; null where there is none.
  final CarrierState? Function() hub;

  /// How often [look] comes while the computer is awake.
  final Duration every;
  final DateTime Function() _now;

  /// How late a look comes where the computer slept: what a connection may be away for before it is asked whether it is
  /// there (HubCarrier.nudge).
  static const late = Duration(seconds: 45);

  /// For how many looks after it woke a connection that is down is dialled at each. The network is often not back yet
  /// as a computer wakes, and each dial that fails puts the next further off.
  static const looksAfter = 6;

  DateTime? _last;

  /// How long it slept, until the app has been told; and the looks left of [looksAfter].
  Duration? _slept;
  int _looks = 0;

  void look() {
    final now = _now(), gap = now.difference(_last ?? now);
    _last = now;
    if (gap > every + late) {
      _slept = gap;
      _looks = looksAfter;
    } else if (_looks > 0) {
      _looks--;
    } else if (_slept == null) {
      return;
    }
    final slept = _slept, state = hub();
    // A dial under way is waited for: another beside it would be a second connection.
    if (state == CarrierState.connecting) return;
    if (slept != null) {
      _slept = null;
      resume(slept);
    } else if (state == CarrierState.down) {
      resume(Duration.zero);
    }
  }
}
