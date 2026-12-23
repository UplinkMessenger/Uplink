import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

/// The page's text as a rule of settings.css sets it: the kit's `Tokens.textAt` at [px], with the line the page's
/// engine gives `line-height: normal` ([normalLineHeight]) unless the rule names one ([height], CSS's unitless
/// multiple). [tracking] is `letter-spacing` in logical pixels.
TextStyle pageText(Tokens t, double px, {String weight = 'regular', Color? color, double? height, double tracking = 0, bool mono = false}) {
  return t.textAt(px, weight: weight, color: color, height: height, tracking: tracking, mono: mono);
}

/// Words set large, in the person's own font at any [weight] from 100 to 900: a figure, a month, the start of a day.
/// The larger it is, the closer its letters stand. A font without that weight is drawn at the nearest it has.
TextStyle bigText(Tokens t, double px, double weight, Color color, {double height = 1.04}) => t.textAt(px, color: color, height: height).copyWith(
  fontWeight: FontWeight.values[(weight / 100).round().clamp(1, 9) - 1],
  fontVariations: [FontVariation('wght', weight), FontVariation('opsz', px.clamp(14, 32))],
  letterSpacing: px < 20 ? 0 : -px * .034,
);
