import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// The clock of something that has left a picture of itself over what comes next ([Through], [Door], [Parting]). It
/// starts once what comes next is drawn, and never makes up for a frame that took long: a page built for the first time
/// or a microphone let go of holds it, and does not eat the way it was to go.
class SteadyClock {
  SteadyClock(TickerProvider by, this.ms, this.over) : _way = AnimationController(vsync: by) {
    _ticker = by.createTicker(_on);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_gone) _ticker.start();
    });
  }

  /// The most it goes on in one frame: milliseconds.
  static const step = 34;

  final int ms;
  final VoidCallback over;
  final AnimationController _way;
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  bool _gone = false;

  Animation<double> get way => _way;

  void _on(Duration now) {
    final by = math.min((now - _last).inMicroseconds, step * 1000);
    _last = now;
    _way.value += by / (ms * 1000);
    if (_way.value >= 1) over();
  }

  void dispose() {
    _gone = true;
    _ticker.dispose();
    _way.dispose();
  }
}
