// The readers of CSS values (lib/src/tokens/css_value.dart, split.dart): lengths and sums, colours, easings, times.
import 'package:flutter/animation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart';

void main() {
  group('splitTop', () {
    test('splits outside brackets only', () {
      expect(splitTop('a, f(b, c), [d, e]', ','), ['a', 'f(b, c)', '[d, e]']);
    });
    test('runs of space are one separator, and empty pieces are dropped', () {
      expect(splitTop('  1px   solid\n rgb(0 0 0) ', ' '), ['1px', 'solid', 'rgb(0 0 0)']);
    });
    test('another separator keeps its empty pieces', () {
      expect(splitTop('a;;b', ';'), ['a', '', 'b']);
    });
  });

  group('evalNumber', () {
    const ctx = CssContext(rem: 16, em: 20, vw: 400, vh: 800);
    test('units', () {
      expect(evalNumber('12px', ctx), 12);
      expect(evalNumber('1.5rem', ctx), 24);
      expect(evalNumber('2em', ctx), 40);
      expect(evalNumber('2ch', ctx), 20);
      expect(evalNumber('10vw', ctx), 40);
      expect(evalNumber('10vh', ctx), 80);
      expect(evalNumber('0.2s', ctx), 200);
      expect(evalNumber('120ms', ctx), 120);
      expect(evalNumber('0.5turn', ctx), 180);
      expect(evalNumber('50%', ctx), 50);
      expect(evalNumber('.5', ctx), 0.5);
    });
    test('sums and products, in their order', () {
      expect(evalNumber('calc(1rem + 2px * 3)', ctx), 22);
      expect(evalNumber('calc((1rem + 2px) * 3)', ctx), 54);
      expect(evalNumber('calc(10px - -2px)', ctx), 12);
      expect(evalNumber('calc(1rem / 4)', ctx), 4);
    });
    test('min, max and clamp', () {
      expect(evalNumber('min(10px, 1rem, 30px)', ctx), 10);
      expect(evalNumber('max(10px, 1rem)', ctx), 16);
      expect(evalNumber('clamp(10px, 4px, 20px)', ctx), 10);
      expect(evalNumber('clamp(10px, 40px, 20px)', ctx), 20);
      expect(evalNumber('clamp(10px, 1rem, 20px)', ctx), 16);
    });
    test('what is not a number says so', () {
      expect(() => evalNumber('12furlongs', ctx), throwsA(isA<CssFormatException>()));
      expect(() => evalNumber('clamp(1px, 2px)', ctx), throwsA(isA<CssFormatException>()));
      expect(() => evalNumber('sin(1)', ctx), throwsA(isA<CssFormatException>()));
      expect(() => evalNumber('calc(1px', ctx), throwsA(isA<CssFormatException>()));
    });
  });

  group('CssContext', () {
    test('a border is a whole number of device pixels, and never less than one', () {
      expect(const CssContext(dpr: 2.625).border(1), closeTo(2 / 2.625, 1e-9));
      expect(const CssContext(dpr: 1).border(0.5), 1);
      expect(const CssContext(dpr: 2).border(1.4), 1);
      expect(const CssContext(dpr: 2).border(0), 0);
    });
    test('withEm changes the em alone', () {
      const ctx = CssContext(rem: 16, em: 16, vw: 300, vh: 600, dpr: 2);
      expect(ctx.withEm(24), const CssContext(rem: 16, em: 24, vw: 300, vh: 600, dpr: 2));
      expect(ctx.withEm(16), ctx);
      expect(ctx.withEm(16).hashCode, ctx.hashCode);
    });
  });

  group('evalColor', () {
    test('the named ones', () {
      expect(evalColor('transparent').alpha, 0);
      expect(evalColor('White').l, 1);
      expect(evalColor('black').l, 0);
      const ink = Oklch(0.3, 0.1, 200);
      expect(evalColor('currentColor', current: ink), ink);
    });
    test('hex, short and long, with and without alpha', () {
      final long = evalColor('#ff0000'), short = evalColor('#f00');
      expect(short.l, long.l);
      expect(short.h, long.h);
      expect(long.h, closeTo(29.23, 0.05));
      expect(evalColor('#ff000080').alpha, closeTo(128 / 255, 1e-9));
      expect(evalColor('#f008').alpha, closeTo(136 / 255, 1e-9));
      expect(() => evalColor('#ff00'.padRight(6, 'z').substring(0, 6)), throwsA(anything));
      expect(() => evalColor('#12345'), throwsA(isA<CssFormatException>()));
    });
    test('oklch(), with numbers and with percentages', () {
      final plain = evalColor('oklch(0.6 0.2 30)');
      expect([plain.l, plain.c, plain.h, plain.alpha], [0.6, 0.2, 30, 1]);
      final percent = evalColor('oklch(60% 50% 30 / 50%)');
      expect(percent.l, closeTo(0.6, 1e-9));
      expect(percent.c, closeTo(0.2, 1e-9));
      expect(percent.alpha, closeTo(0.5, 1e-9));
      expect(evalColor('oklch(0.6 0.2 none / 0.25)').h, 0);
      expect(() => evalColor('oklch(0.6 0.2)'), throwsA(isA<CssFormatException>()));
    });
    test('oklch(from ...) works from the colour named', () {
      final lighter = evalColor('oklch(from oklch(0.5 0.1 200) calc(l + 0.2) c h / 0.5)');
      expect(lighter.l, closeTo(0.7, 1e-9));
      expect(lighter.c, closeTo(0.1, 1e-9));
      expect(lighter.h, closeTo(200, 1e-9));
      expect(lighter.alpha, 0.5);
    });
    test('rgb() is the same colour as its hex', () {
      final hex = evalColor('#336699'), rgb = evalColor('rgb(51 102 153)'), commas = evalColor('rgba(51, 102, 153, 0.5)');
      expect(rgb.l, closeTo(hex.l, 1e-9));
      expect(rgb.c, closeTo(hex.c, 1e-9));
      expect(commas.l, closeTo(hex.l, 1e-9));
      expect(commas.alpha, 0.5);
    });
    test('color-mix(in oklch, ...) with shares given, half each where none is', () {
      final half = evalColor('color-mix(in oklch, oklch(0.6 0.2 30), oklch(0.4 0.1 60))');
      expect(half.l, closeTo(0.5, 1e-9));
      expect(half.h, closeTo(45, 1e-9));
      final quarter = evalColor('color-mix(in oklch, oklch(0.6 0.2 30) 25%, oklch(0.4 0.1 60))');
      expect(quarter.l, closeTo(0.45, 1e-9));
      final thin = evalColor('color-mix(in oklch, oklch(0.6 0.2 30) 40%, transparent)');
      expect(thin.alpha, closeTo(0.4, 1e-9));
      expect(thin.l, closeTo(0.6, 1e-9));
    });
    test('what is not a colour says so', () {
      expect(() => evalColor('tomato'), throwsA(isA<CssFormatException>()));
      expect(() => evalColor('hsl(0 100% 50%)'), throwsA(isA<CssFormatException>()));
    });
  });

  group('motion', () {
    test('times', () {
      expect(evalDuration('120ms'), const Duration(milliseconds: 120));
      expect(evalDuration('0.2s'), const Duration(milliseconds: 200));
      expect(evalDuration('0.0005s'), const Duration(microseconds: 500));
    });
    test('easings, named and written out', () {
      expect(evalCurve('linear'), Curves.linear);
      expect(evalCurve('ease-out').transform(0.5), closeTo(const Cubic(0, 0, 0.58, 1).transform(0.5), 1e-9));
      final own = evalCurve('cubic-bezier(0.3, 1.4, 0.5, 1)') as Cubic;
      expect([own.a, own.b, own.c, own.d], [0.3, 1.4, 0.5, 1]);
      expect(() => evalCurve('steps(4)'), throwsA(isA<CssFormatException>()));
      expect(() => evalCurve('cubic-bezier(0, 1)'), throwsA(isA<CssFormatException>()));
    });
    test('a time and the easing after it', () {
      final t = evalTransition('420ms cubic-bezier(0.3, 1.4, 0.5, 1)');
      expect(t.duration, const Duration(milliseconds: 420));
      expect((t.curve as Cubic).b, 1.4);
      expect(evalTransition('90ms').curve, Curves.linear);
    });
  });

  group('shadows and gradients', () {
    test('each layer of a shadow is read, and none is no shadow', () {
      final shadows = evalShadows('0 1px 2px rgb(0 0 0 / 0.2), inset 0 0 0 1px #fff');
      expect(shadows.length, 2);
      expect(evalShadows('none'), isEmpty);
    });
    test('a linear gradient has its colours, and what is none is not one', () {
      final gradient = evalGradient('linear-gradient(to right, #000, #fff)');
      expect(gradient, isNotNull);
      expect(gradient!.toGradient().colors.length, greaterThanOrEqualTo(2));
      expect(evalGradient('none'), isNull);
      expect(() => evalGradient('#fff'), throwsA(isA<CssFormatException>()));
    });
  });
}
