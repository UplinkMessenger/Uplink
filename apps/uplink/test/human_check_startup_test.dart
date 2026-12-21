import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Human check (GMFB-23) works only where a start-up path makes it: the phone's did, the computer's did not, so on
/// a Mac, Windows or Linux nobody new was ever held or asked its question. Every path that starts the other networks
/// starts it too, after them.
void main() {
  final phone = File('lib/main.dart').readAsStringSync();
  final desktop = File('lib/desktop/main.dart').readAsStringSync();

  // Look inside each caller, so a helper's position in the file cannot satisfy the ordering check.
  String body(String source, String declaration) {
    final start = source.indexOf(declaration);
    expect(start, isNonNegative, reason: declaration);
    final indent = declaration.startsWith('  ') ? '  ' : '';
    final end = source.indexOf('\n$indent}\n', start);
    expect(end, greaterThan(start), reason: declaration);
    return source.substring(start, end);
  }

  void expectAfterInbox(String start, String inbox, String next) {
    final networks = start.indexOf(inbox);
    expect(networks, isNonNegative, reason: 'Startup must call $inbox');
    expect(start.indexOf(next), greaterThan(networks), reason: '$next must follow $inbox');
  }

  test('the shared inbox launcher starts the networks', () {
    final launch = body(phone, 'Future<void> startAppInbox(');
    expect(launch, contains('return Inbox.instance.start(app,'));
  });

  test('phone starts the Human check through alerts after launching the inbox', () {
    final start = body(phone, '  void _startServices(AppState app)');
    expectAfterInbox(start, 'startAppInbox(app,', 'watchPhoneAlerts(app,');
    final alerts = body(phone, 'StreamSubscription<CircleJoin> watchPhoneAlerts(');
    expect(alerts, contains('startHumanCheck(app);'));
  });

  test('desktop starts the Human check after launching the inbox', () {
    final start = body(desktop, 'Future<VoidCallback> _startServices(DesktopLaunch launch)');
    expectAfterInbox(start, 'startAppInbox(state,', 'startHumanCheck(state);');
  });
}
