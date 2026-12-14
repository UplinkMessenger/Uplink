// The path reader (lib/svg_path.dart): each command lands where SVG says, numbers written with nothing between
// them are told apart, and a path is parsed once for its string.
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_icons/svg_path.dart';

import 'support/drawn.dart';

Rect box(String d) => parseSvgPath(d).getBounds();

void main() {
  group('commands', () {
    test('absolute and relative lines reach the same place', () {
      expect(box('M2 3 L10 3 L10 9 Z'), const Rect.fromLTRB(2, 3, 10, 9));
      expect(box('m2 3 l8 0 l0 6 z'), const Rect.fromLTRB(2, 3, 10, 9));
    });

    test('pairs after a move are lines, relative after a relative move', () {
      expect(box('M2 3 10 3 10 9'), const Rect.fromLTRB(2, 3, 10, 9));
      expect(box('m2 3 8 0 0 6'), const Rect.fromLTRB(2, 3, 10, 9));
    });

    test('H and V move along one axis, absolute and relative', () {
      expect(box('M1 1 H9 V5'), const Rect.fromLTRB(1, 1, 9, 5));
      expect(box('M1 1 h8 v4'), const Rect.fromLTRB(1, 1, 9, 5));
    });

    test('a closed path goes on from where it began', () {
      // After Z the pen is back at 2,2, so the relative line ends at 4,2 and not at 12,10.
      expect(box('M2 2 L10 2 L10 10 Z l2 0'), const Rect.fromLTRB(2, 2, 10, 10));
    });

    test('curves stay inside their control points', () {
      final cubic = drawn('M0 0 C0 10 10 10 10 0');
      expect(cubic.left, closeTo(0, 0.01));
      expect(cubic.right, closeTo(10, 0.01));
      expect(cubic.bottom, closeTo(7.5, 0.01));
      final quad = drawn('M0 0 Q5 10 10 0');
      expect(quad.bottom, closeTo(5, 0.01));
    });

    test('a smooth curve mirrors the control point before it', () {
      // S after C mirrors 10,10 about 10,0 to 10,-10: the second half rises as far as the first fell.
      final smooth = drawn('M0 0 C0 10 10 10 10 0 S20 -10 20 0');
      expect(smooth.top, closeTo(-7.5, 0.01));
      expect(smooth.bottom, closeTo(7.5, 0.01));
      final t = drawn('M0 0 Q5 10 10 0 T20 0');
      expect(t.top, closeTo(-5, 0.01));
      expect(t.bottom, closeTo(5, 0.01));
    });

    test('an arc is a half circle between its ends, and a line where a radius is nothing', () {
      final arc = drawn('M0 0 A5 5 0 0 1 10 0');
      expect(arc.width, closeTo(10, 0.01));
      expect(arc.height, closeTo(5, 0.05));
      // Clockwise on a screen, whose y grows downward, is over the top.
      expect(arc.top, closeTo(-5, 0.05));
      expect(box('M0 0 A0 5 0 0 1 10 4'), const Rect.fromLTRB(0, 0, 10, 4));
    });
  });

  group('numbers', () {
    test('a second point or a sign starts the next number', () {
      expect(box('M1.5.5L3-2'), const Rect.fromLTRB(1.5, -2, 3, 0.5));
    });

    test('an exponent belongs to its number, and e is not a command', () {
      expect(box('M1e1 2E0 L0 0'), const Rect.fromLTRB(0, 0, 10, 2));
    });

    test("an arc's flags are one character each, with nothing after them", () {
      expect(drawn('M0 0a5 5 0 0110 0').width, closeTo(10, 0.01));
      expect(box('M0 0a5 5 0 0110 0'), box('M0 0 a 5 5 0 0 1 10 0'));
    });

    test('commas, tabs and line ends stand between numbers as spaces do', () {
      expect(box('M2,3\tL10,3\nL10,9'), const Rect.fromLTRB(2, 3, 10, 9));
    });
  });

  group('what is not a path', () {
    test('numbers before any command', () => expect(() => parseSvgPath('1 2 3'), throwsFormatException));
    test('a letter that is no command', () => expect(() => parseSvgPath('M0 0 X1 1'), throwsFormatException));
    test('a command without its numbers', () => expect(() => parseSvgPath('M0 0 L5'), throwsFormatException));
    test('nothing at all is an empty path', () => expect(parseSvgPath('').getBounds(), Rect.zero));
  });

  group('the kept paths', () {
    test('one string is parsed once, and its even-odd self is another path kept too', () {
      const d = 'M0 0 L7 0 L7 7 Z';
      final plain = svgPath(d);
      expect(identical(svgPath(d), plain), isTrue);
      final holed = svgPath(d, evenOdd: true);
      expect(identical(holed, plain), isFalse);
      expect(holed.fillType, PathFillType.evenOdd);
      expect(plain.fillType, PathFillType.nonZero);
      expect(identical(svgPath(d, evenOdd: true), holed), isTrue);
    });

    test('no more than 4,096 of a kind are kept, however many strings are drawn', () {
      for (var i = 0; i < 6000; i++) {
        svgPath('M0 0 L$i 1');
      }
      expect(debugSvgPathsKept, lessThanOrEqualTo(2 * 4096));
      // And a string that was let go is simply parsed again.
      expect(svgPath('M0 0 L0 1').getBounds(), const Rect.fromLTRB(0, 0, 0, 1));
    });
  });
}
