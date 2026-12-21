import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Human check (GMFB-23) works only where a start-up path makes it: the phone's did, the computer's did not, so on
/// a Mac, Windows or Linux nobody new was ever held or asked its question. Every path that starts the other networks
/// starts it too, after them.
void main() {
  for (final (f, launch) in [('lib/main.dart', 'void startPhoneServices('), ('lib/desktop/main.dart', 'Future<VoidCallback> startDesktopServices(')]) {
    test('$f starts the Human check after it starts the networks', () {
      final src = File(f).readAsStringSync();
      final start = src.indexOf(launch);
      expect(start, greaterThanOrEqualTo(0));
      // Both service entry points now use startAppInbox. Start at the
      // service declaration so its import or definition cannot pass this check.
      final networks = src.indexOf('startAppInbox(', start);
      final check = src.indexOf('startHumanCheck(', start);
      expect(networks, greaterThan(start), reason: '$f starts the shared inbox');
      expect(check, greaterThan(networks), reason: '$f must start the Human check after the inbox');
    });
  }
}
