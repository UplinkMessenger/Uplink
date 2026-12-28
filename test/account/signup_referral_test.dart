import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/standalone/welcome.dart';
import 'package:ghost_messaging/ui/account/entry_flow.dart';
import 'package:ghost_messaging/ui/inbox/signal_entry.dart' show EntryField;
import 'package:uplink_core/uplink_core.dart' as core;

import '../support/list_harness.dart';

/// A friend's invite code at sign-up (lib/standalone/welcome.dart).
void main() {
  test('nothing typed, nothing sent', () async {
    var asked = 0;
    expect(await sendSignupReferral('  ', (_) async {
      asked++;
      return {};
    }), isNull);
    expect(asked, 0);
  });

  test('a code taken is said so; one refused says why and where to enter it later', () async {
    final sent = <String>[];
    final ok = await sendSignupReferral(' K7PQ2MXR ', (code) async {
      sent.add(code);
      return {'claimed': true};
    });
    expect(sent, ['K7PQ2MXR']);
    expect(ok!.ok, isTrue);

    final no = await sendSignupReferral('NOPE', (_) async => {'claimed': false, 'err': 'code'});
    expect(no!.ok, isFalse);
    expect(no.words, contains('No one has that code'));
    expect(no.words, contains('Invite friends page'));

    final down = await sendSignupReferral('K7PQ2MXR', (_) async => throw StateError('no relay'));
    expect(down!.ok, isFalse);
    expect(down.words, contains('couldn\'t be sent just now'));
  });

  testWidgets('App Store sign-up offers terms and username without a reward or password', (tester) async {
    StoreBuild.testAs(true);
    addTearDown(() => StoreBuild.testAs(null));
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, StandaloneWelcome(onDone: () {}), AppState());
    expect(find.byKey(const ValueKey('welcome-username')), findsOneWidget);
    expect(find.byKey(const ValueKey('welcome-terms')), findsOneWidget);
    expect(find.byKey(const ValueKey('welcome-password')), findsNothing);
    expect(find.byKey(const ValueKey('welcome-add-referral')), findsNothing);
    expect(find.byKey(const ValueKey('welcome-referral')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new account page opened during keyboard submission cancels the old claim and restores editing', (tester) async {
    final app = AppState();
    await pumpScreen(tester, await loadSheet(tester), StandaloneWelcome(onDone: () => fail('Replaced sign-up completed')), app);
    final username = find.byKey(const ValueKey('welcome-username'));
    await tester.enterText(find.descendant(of: username, matching: find.byType(EditableText)), 'maya');
    final other = EntryFlow(app);
    addTearDown(other.close);
    tester.widget<EntryField>(username).onSubmitted!('maya');
    await other.begin(core.EntryPage.welcome);
    await settle(tester);
    expect(tester.widget<EntryField>(username).disabled, isFalse);
    expect(find.text('Checking…'), findsNothing);
    expect((await other.advance(core.EntryEvent.submit))?.action, core.EntryAction.claim);
    await tester.enterText(find.descendant(of: username, matching: find.byType(EditableText)), 'x');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.textContaining('A username is 3 to 20'), findsOneWidget);
  });

  for (final direction in TextDirection.values) {
    testWidgets('the welcome has the field under the username (${direction.name})', (tester) async {
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, StandaloneWelcome(onDone: () {}), AppState(), direction: direction);
      final username = find.byKey(const ValueKey('welcome-username'));
      final code = find.byKey(const ValueKey('welcome-referral'));
      expect(code, findsNothing);
      await tester.tap(find.byKey(const ValueKey('welcome-add-referral')));
      await tester.pump();
      expect(code, findsOneWidget);
      expect(tester.getTopLeft(code).dy, greaterThan(tester.getTopLeft(username).dy));
      // The two fields share one column, mirrored or not.
      expect(tester.getRect(code).left, moreOrLessEquals(tester.getRect(username).left, epsilon: 1));
      expect(find.text('Optional. If a friend invited you, their code thanks them with Stardust.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
