import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/account/secure_reminder.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';

import '../../support/list_harness.dart';

/// No recovery words at sign-up: the conversations list reminds an account with neither,
/// 15 days after it is made and then at most every 15 days, until one is done.
Future<void> _fonts() async {
  final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
  await loader.load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_fonts);
  var noPassword = true;
  setUp(() {
    noPassword = true;
    accountWithoutPassword = () => noPassword;
  });

  final made = DateTime(2026, 12, 12, 10);

  test('a stored hexadecimal reminder date is honored', () {
    final app = AppState()..set(secureRemindAtKey, '0x64');
    expect(secureReminderDue(app, now: DateTime.fromMillisecondsSinceEpoch(99)), isFalse);
    expect(secureReminderDue(app, now: DateTime.fromMillisecondsSinceEpoch(100)), isTrue);
  });

  test('15 days after sign-up, not before; Later waits 15 days more; never once backed up or a password set', () {
    final app = AppState();
    startSecureReminder(app, now: made);
    expect(secureReminderDue(app, now: made), isFalse, reason: 'not at sign-up');
    expect(secureReminderDue(app, now: made.add(const Duration(days: 14, hours: 23))), isFalse);
    final due = made.add(remindEvery);
    expect(secureReminderDue(app, now: due), isTrue);
    secureReminderLater(app, now: due);
    expect(secureReminderDue(app, now: due.add(const Duration(days: 1))), isFalse, reason: 'not again within 15 days of Later');
    expect(secureReminderDue(app, now: due.add(const Duration(days: 14))), isFalse);
    expect(secureReminderDue(app, now: due.add(remindEvery)), isTrue);
    // A password set: never again.
    noPassword = false;
    expect(secureReminderDue(app, now: due.add(const Duration(days: 400))), isFalse);
    // The words backed up: never again either.
    noPassword = true;
    wordsBackedUp(app);
    expect(secureReminderDue(app, now: due.add(const Duration(days: 400))), isFalse);
  });

  test('an account from before, with no date kept and no record of its words seen, is reminded at once', () {
    expect(secureReminderDue(AppState()), isTrue);
    noPassword = false;
    expect(secureReminderDue(AppState()), isFalse, reason: 'one with a password, or no account, is never reminded');
  });

  testWidgets('due: the list offers the words, a password and Later; Later puts it away for 15 days', (tester) async {
    ListPhone([ListPhone.conversation(1, '+15550001', 'hey', name: 'Maya')]).install();
    final sheet = await loadSheet(tester);
    final app = AppState()
      ..set(NavStyle.pref, NavStyle.dock.name)
      ..set(secureRemindAtKey, '${DateTime.now().subtract(const Duration(minutes: 1)).millisecondsSinceEpoch}');
    await pumpScreen(tester, sheet, const AppShell(), app);
    await settle(tester);
    expect(find.byKey(const ValueKey('secure-notice')), findsOneWidget);
    expect(find.text('Back up your recovery words'), findsOneWidget);
    expect(find.text('Set a password'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await settle(tester);
    expect(find.byKey(const ValueKey('secure-notice')), findsNothing);
    final next = DateTime.fromMillisecondsSinceEpoch(int.parse(app.choice(secureRemindAtKey, '')));
    expect(next.difference(DateTime.now()).inDays, 14, reason: 'asked again in 15 days');
    expect(tester.takeException(), isNull);
  });

  testWidgets('not due yet, or backed up: no reminder', (tester) async {
    ListPhone([ListPhone.conversation(1, '+15550001', 'hey', name: 'Maya')]).install();
    final sheet = await loadSheet(tester);
    final app = AppState()..set(NavStyle.pref, NavStyle.dock.name);
    startSecureReminder(app);
    await pumpScreen(tester, sheet, const AppShell(), app);
    await settle(tester);
    expect(find.byKey(const ValueKey('secure-notice')), findsNothing);
    app
      ..set(secureRemindAtKey, '0')
      ..setFlag(wordsBackedUpKey, true);
    await settle(tester);
    expect(find.byKey(const ValueKey('secure-notice')), findsNothing);
  });
}
