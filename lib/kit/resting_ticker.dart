import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../app/app_seen.dart';

/// As [SingleTickerProviderStateMixin], for something small that moves for a long time: the ticker rests after each step,
/// so it takes about thirty steps a second whatever the screen's rate, and asks for no frame in between. A plain ticker
/// asks for one at every refresh, 60 or 120 a second, and each is the whole window drawn again.
///
/// A step is a whole number of refreshes: thirty a second at 60, 90 or 120 Hz, but 25 at 75 or 100. Where there are thirty
/// it steps in the same frames as the clock of the names and plates (IonClock), elsewhere in many of them. It keeps a
/// ticker's own time, so an animation is at each step where it would have been.
mixin RestingTicker<T extends StatefulWidget> on State<T> implements TickerProvider {
  _RestingTicker? _ticker;
  ValueListenable<TickerModeData>? _mode;

  /// Whether it stands while nobody sees what it moves: a list builds its rows up to 250 points past its edge and paints
  /// none of those. A step that was not [painted] is then the last until something is, and it goes on from there.
  bool get standsUnseen => false;

  /// Decorative motion can rest while another app has the keyboard. Status
  /// indicators, such as the typing indicator, remain live.
  bool get restsWithoutFocus => false;

  /// What it moves is being painted, for one that [standsUnseen].
  void painted() => _ticker?.painted();

  /// Something else that takes thirty steps a second has taken one in this frame: those resting fall in with it.
  static void stepped() => _RestingTicker._step = SchedulerBinding.instance.currentFrameTimeStamp;

  @override
  Ticker createTicker(TickerCallback onTick) {
    assert(_ticker == null, 'One ticker for one state.');
    final ticker = _ticker = _RestingTicker(onTick, standsUnseen: standsUnseen);
    if (restsWithoutFocus) {
      AppSeen.follow();
      AppSeen.front.addListener(_mute);
    }
    _follow();
    return ticker;
  }

  /// Muted with the page it is on.
  void _follow() {
    final mode = TickerMode.getValuesNotifier(context);
    if (mode != _mode) {
      _mode?.removeListener(_mute);
      _mode = mode..addListener(_mute);
    }
    _mute();
  }

  void _mute() => _ticker
    ?..muted = !_mode!.value.enabled || (restsWithoutFocus && !AppSeen.front.value)
    ..forceFrames = _mode!.value.forceFrames;

  @override
  void activate() {
    super.activate();
    // Put elsewhere, on another page perhaps.
    if (_ticker != null) _follow();
  }

  @override
  void dispose() {
    assert(!(_ticker?.isActive ?? false), 'Its animation is disposed of first.');
    if (restsWithoutFocus && _ticker != null) AppSeen.front.removeListener(_mute);
    _mode?.removeListener(_mute);
    super.dispose();
  }
}

/// An animation on such a ticker for a state that has other tickers too, and stops this one with its page. It stands while
/// nobody asks for its [value] in a paint ([RestingTicker.standsUnseen]).
class RestingController extends AnimationController {
  RestingController({Duration? duration}) : this._(_RestingTickers(), duration);
  RestingController._(this._from, Duration? duration) : super(vsync: _from, duration: duration);

  final _RestingTickers _from;

  @override
  double get value {
    _from.ticker.painted();
    return super.value;
  }
}

class _RestingTickers implements TickerProvider {
  late final _RestingTicker ticker;

  @override
  Ticker createTicker(TickerCallback onTick) => ticker = _RestingTicker(onTick, standsUnseen: true);
}

class _RestingTicker extends Ticker {
  factory _RestingTicker(TickerCallback onTick, {required bool standsUnseen}) {
    late final _RestingTicker ticker;
    return ticker = _RestingTicker._((elapsed) => onTick(elapsed - ticker._stood), standsUnseen);
  }
  _RestingTicker._(super.onTick, this._standsUnseen);

  final bool _standsUnseen;

  /// The frame of the last step they take together, IonClock among them. One that begins between two such steps falls in
  /// with them, or two would ask for twice the frames.
  static Duration _step = Duration.zero;

  Timer? _next;

  /// The frame of its own last step, whether that was painted, and whether it stands because it was not; and how long it
  /// has stood in all, which is no part of its animation's time.
  Duration _last = Duration.zero, _stood = Duration.zero;
  bool _painted = false, _stands = false;

  /// From a step to where the frame of the next is asked for: a quarter of a refresh past the one before it, as IonClock
  /// does, for a timer is some milliseconds late. By the slowest of the screens, or, where none says how fast it is, as at
  /// 120 a second, which does at 60 too.
  static Duration get _rest {
    final rates = [
      for (final screen in SchedulerBinding.instance.platformDispatcher.displays)
        if (screen.refreshRate.isFinite && screen.refreshRate >= 1) screen.refreshRate,
    ];
    final rate = rates.isEmpty ? 120.0 : rates.reduce(math.min);
    final refreshes = math.max(1, ((1 / 30 - 0.002) * rate - 0.1).ceil());
    return Duration(microseconds: ((refreshes - 0.75) / rate * 1e6).round());
  }

  @override
  TickerFuture start() {
    _stood = Duration.zero;
    return super.start();
  }

  @override
  void scheduleTick({bool rescheduling = false}) {
    if (!rescheduling) return super.scheduleTick();
    _last = SchedulerBinding.instance.currentFrameTimeStamp;
    _painted = false;
    _askLater(_last);
  }

  /// The step's frame is being painted, or a later one that brings what it moves into view. (A paint outside of a frame,
  /// into a picture of its own, is nobody looking.)
  void painted() {
    if (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.persistentCallbacks) return;
    _painted = true;
    if (!_stands) return;
    _stands = false;
    final now = SchedulerBinding.instance.currentFrameTimeStamp;
    _stood += now - _last;
    _askLater(now);
  }

  void _askLater(Duration now) {
    final rest = _rest;
    var left = _step + rest - now;
    if (left <= Duration.zero || left > rest) {
      _step = now;
      left = rest;
    }
    _next = Timer(left, () {
      _next = null;
      if (_standsUnseen && !_painted) {
        _stands = true;
      } else if (shouldScheduleTick) {
        super.scheduleTick();
      }
    });
  }

  @override
  void unscheduleTick() {
    _next?.cancel();
    _next = null;
    _stands = false;
    super.unscheduleTick();
  }
}
