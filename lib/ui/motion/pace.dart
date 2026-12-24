import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../dialup/bevel.dart' show isBevelChrome;

/// Short feedback for direct interactions. Independent of message-content
/// effects, which are authored by the sender. Dial-Up keeps its static chrome.
enum UiMotion {
  off,
  subtle,
  playful;

  static UiMotion of(BuildContext context) {
    final t = GlacierTheme.maybeOf(context);
    if (MediaQuery.maybeDisableAnimationsOf(context) == true || (t != null && (t.reducedMotion || isBevelChrome(t)))) return off;
    return switch (AppState.maybeOf(context)?.motion) {
      'off' => off,
      'playful' => playful,
      _ => subtle,
    };
  }

  Duration time([int ms = 250]) => this == off ? Duration.zero : Duration(milliseconds: ms);
  Curve get curve => this == playful ? const Cubic(.34, 1.56, .64, 1) : const Cubic(.16, 1, .3, 1);
}

abstract final class Pace {
  /// A touch answered, something small, a row or a bar, a panel or a page: milliseconds.
  static const touch = 120, small = 200, medium = 280, large = 380;

  /// How long a thing takes to leave, of the time it took to arrive.
  static const leaving = 0.6;

  /// How far short of its place a thing arrives, in points.
  static const rise = 8.0;

  /// Between one of a run and the next, and how many of them are told apart.
  static const stagger = 28, staggered = 6;

  static const Curve arrive = Cubic(.16, 1, .3, 1);
  static const Curve leave = Cubic(.4, 0, 1, 1);

  /// The slower edge of something that travels.
  static const Curve follow = Cubic(.5, .05, .15, 1);

  /// From when on something on [arrive] is where it is going, as far as anyone can see: a thousandth of the way is left.
  static const landed = .8;

  /// The same for any [curve] over [far] points: less than a quarter of a point is left.
  static double landing(Curve curve, double far) {
    for (var t = .5; t < 1; t += .02) {
      if ((1 - curve.transform(t)) * far < .25) return t;
    }
    return 1;
  }

  /// How long [ms] is here: none where the person, the device or the look asks for stillness, or nothing may tick.
  static Duration time(BuildContext context, [int ms = medium]) =>
      TickerMode.valuesOf(context).enabled ? UiMotion.of(context).time(ms) : Duration.zero;

  static bool still(BuildContext context) => time(context) == Duration.zero;
}
