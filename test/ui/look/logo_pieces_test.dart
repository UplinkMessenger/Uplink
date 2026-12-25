import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/account/desk_setup_steps.dart' show androidTexts, setupApps;
import 'package:ghost_messaging/ui/look/logo_pieces.dart';

/// Logos in lines and the way from one to the next (lib/ui/look/logo_pieces.dart).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ids = [for (final app in setupApps) if (app.id != androidTexts) app.id, 'matrix'];
  // Where the line really goes: a path's own bounds count the handles of its curves too.
  Rect bounds(Path p) {
    var box = Rect.fromCenter(center: p.computeMetrics().first.getTangentForOffset(0)!.position, width: 0, height: 0);
    for (final m in p.computeMetrics()) {
      for (var i = 0; i <= 40; i++) {
        final at = m.getTangentForOffset(m.length * i / 40)!.position;
        box = box.expandToInclude(at & Size.zero);
      }
    }
    return box;
  }

  double length(Path p) => p.computeMetrics().fold(0, (sum, m) => sum + m.length);

  test('every app the Connect window leads with has a logo in lines, inside the square', () {
    for (final id in ids) {
      expect(LogoLines.has(id), isTrue, reason: id);
      final box = bounds(LogoLines.of(id).path).inflate(LogoLines.thick / 2);
      expect(box.left >= 0 && box.top >= 0 && box.right <= LogoLines.side && box.bottom <= LogoLines.side, isTrue, reason: '$id: $box');
    }
    expect(LogoLines.has(androidTexts), isFalse, reason: 'a phone\'s texts are no app');
  });

  test('from any logo to any other: eight pieces that set out from the one and end in the other, with no jump on the way', () {
    for (final a in ids) {
      for (final b in ids) {
        if (a == b) continue;
        final change = LogoChange.of(a, b);
        expect(change.at(0), same(LogoLines.of(a).path));
        expect(change.at(1), same(LogoLines.of(b).path));
        // What is drawn at the very ends is what stands there at rest.
        for (final (t, id) in [(1e-6, a), (1 - 1e-6, b)]) {
          final drawn = change.at(t), whole = LogoLines.of(id).path;
          expect(length(drawn), closeTo(length(whole), length(whole) * .03), reason: '$a to $b at $t');
          expect((bounds(drawn).center - bounds(whole).center).distance, lessThan(3), reason: '$a to $b at $t');
        }
        var last = bounds(change.at(1e-6));
        for (var i = 1; i <= 60; i++) {
          final path = change.at(i / 60 - 1e-6), box = bounds(path);
          expect(path.computeMetrics().length, 8, reason: '$a to $b at $i');
          expect((box.topLeft - last.topLeft).distance + (box.bottomRight - last.bottomRight).distance, lessThan(48), reason: '$a to $b at $i');
          // It stays in its ring, which is nearly twice as wide as the logo.
          expect(box.width < 330 && box.height < 330, isTrue, reason: '$a to $b at $i: $box');
          last = box;
        }
      }
    }
  });
}
