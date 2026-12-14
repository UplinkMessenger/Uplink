// Colours in OKLCH (lib/src/tokens/oklch.dart): to sRGB and back, and mixed as `color-mix(in oklch, ...)` mixes.
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart';

void main() {
  test('white, black and the primaries are where OKLCH has them', () {
    final white = Oklch.fromSrgb(1, 1, 1);
    expect(white.l, closeTo(1, 1e-4));
    expect(white.achromatic, isTrue);
    final black = Oklch.fromSrgb(0, 0, 0);
    expect(black.l, closeTo(0, 1e-6));
    expect(black.achromatic, isTrue);
    final red = Oklch.fromSrgb(1, 0, 0);
    expect(red.l, closeTo(0.628, 0.001));
    expect(red.c, closeTo(0.2577, 0.001));
    expect(red.h, closeTo(29.23, 0.05));
    final blue = Oklch.fromSrgb(0, 0, 1);
    expect(blue.l, closeTo(0.452, 0.001));
    expect(blue.h, closeTo(264.05, 0.05));
  });

  test('a colour a screen can show comes back as itself', () {
    for (final argb in [0xFF000000, 0xFFFFFFFF, 0xFF7C5CF5, 0xFFA78BFA, 0x80336699, 0xFF0D0B14, 0xFFFF8800]) {
      final colour = Color(argb);
      final back = Oklch.fromColor(colour).toColor();
      expect(back.a, closeTo(colour.a, 1e-6));
      expect(back.r, closeTo(colour.r, 1 / 510), reason: argb.toRadixString(16));
      expect(back.g, closeTo(colour.g, 1 / 510), reason: argb.toRadixString(16));
      expect(back.b, closeTo(colour.b, 1 / 510), reason: argb.toRadixString(16));
    }
  });

  test('a colour outside sRGB is clipped to what a screen draws', () {
    final colour = const Oklch(0.7, 0.4, 150).toColor();
    for (final channel in [colour.r, colour.g, colour.b, colour.a]) {
      expect(channel, inInclusiveRange(0, 1));
    }
    expect(const Oklch(0.5, 0.1, 20, 3).toColor().a, 1);
  });

  group('mix', () {
    const red = Oklch(0.6, 0.2, 30), blue = Oklch(0.4, 0.1, 260);

    test('halves of two colours meet in the middle, hue by the shorter way round', () {
      final mid = Oklch.mix(red, 0.5, blue, 0.5);
      expect(mid.l, closeTo(0.5, 1e-9));
      expect(mid.c, closeTo(0.15, 1e-9));
      // From 30 to 260 the shorter way is back through 0: 130 degrees, so half of it is 325.
      expect(mid.h, closeTo(325, 1e-9));
      expect(mid.alpha, 1);
    });

    test('all of one colour is that colour', () {
      final all = Oklch.mix(red, 1, blue, 0);
      expect(all.l, closeTo(red.l, 1e-9));
      expect(all.c, closeTo(red.c, 1e-9));
      expect(all.h, closeTo(red.h, 1e-9));
    });

    test('a grey takes the hue of the colour it is mixed with', () {
      final mixed = Oklch.mix(const Oklch(1, 0, 0), 0.5, blue, 0.5);
      expect(mixed.h, blue.h);
      expect(mixed.l, closeTo(0.7, 1e-9));
    });

    test('mixing with transparent thins the colour and leaves it what it was', () {
      final thin = Oklch.mix(red, 0.25, Oklch.transparent, 0.75);
      expect(thin.alpha, closeTo(0.25, 1e-9));
      expect(thin.l, red.l);
      expect(thin.c, red.c);
      expect(thin.h, red.h);
      expect(Oklch.mix(Oklch.transparent, 0.5, Oklch.transparent, 0.5).alpha, 0);
    });

    test('a thinner colour weighs less in the mix', () {
      final mixed = Oklch.mix(red.withAlpha(0.5), 0.5, blue, 0.5);
      expect(mixed.alpha, closeTo(0.75, 1e-9));
      // Premultiplied: red counts for 0.25 and blue for 0.5 of the 0.75.
      expect(mixed.l, closeTo((0.6 * 0.25 + 0.4 * 0.5) / 0.75, 1e-9));
    });
  });
}
