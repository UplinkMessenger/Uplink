import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/welcome.dart';
import 'package:ghost_messaging/ui/account_screens.dart';
import 'package:ghost_messaging/ui/orbit_header.dart';
import 'package:ghost_messaging/ui/computers.dart' show PairButton;
import 'package:ghost_messaging/ui/verification_code.dart';

import 'support/list_harness.dart';
import 'support/space_call_harness.dart' show SpaceHarness;

void main() {
  final sky = find.byType(OrbitHeader);
  final play = find.byKey(const ValueKey('orbit-play'));
  const shots = '../build/test-shots';

  testWidgets('Orbit opens both entry pages with reachable actions in light and dark', (tester) async {
    final h = await SpaceHarness.load(tester);
    final ready = Me.instance.ready;
    addTearDown(() => Me.instance.ready = ready);
    Me.instance.ready = true;
    for (final dark in [true, false]) {
      await h.shoot(
        tester,
        StandaloneWelcome(onDone: () {}),
        'signal-sign-up',
        dark: dark,
        dir: shots,
      );
      expect(find.text('Create account').hitTestable(), findsOneWidget);
      expect(sky, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('welcome-sign-in')));
      await h.again(tester, 'signal-sign-in', dark: dark, dir: shots);
      expect(find.text('Sign up').hitTestable(), findsOneWidget);
      expect(find.text('Sign in').last.hitTestable(), findsOneWidget);
      expect(find.textContaining('restarts Uplink'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Sign up'));
      await settle(tester);
    }
  });

  testWidgets('the islands move automatically, pause and respect reduced motion', (tester) async {
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const SignInScreen(), AppState());
    expect(tester.hasRunningAnimations, isTrue);
    await tester.tap(play);
    await settle(tester);
    expect(tester.hasRunningAnimations, isFalse);
    await tester.tap(play);
    await settle(tester);
    expect(tester.hasRunningAnimations, isTrue);
    await pumpScreen(tester, sheet, const MediaQuery(data: MediaQueryData(disableAnimations: true), child: SignInScreen()), AppState());
    expect(tester.hasRunningAnimations, isFalse);
    expect(play, findsNothing);
    expect(sky, findsOneWidget);
  });

  testWidgets('the desktop sign-up window fits the artwork and the form above the fold', (tester) async {
    final h = await SpaceHarness.load(tester);
    final ready = Me.instance.ready;
    addTearDown(() => Me.instance.ready = ready);
    Me.instance.ready = true;
    for (final dark in [true, false]) {
      await h.shoot(tester, StandaloneWelcome(onDone: () {}), 'orbit-desktop', size: const Size(544, 780), dir: shots, dark: dark);
      expect(find.byKey(const ValueKey('welcome-continue')).hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('welcome-sign-in')));
      await h.again(tester, 'orbit-desktop-login', dir: shots, dark: dark);
      expect(tester.getBottomLeft(find.byType(PairButton).last).dy, lessThanOrEqualTo(764));
      await tester.tap(find.text('Sign up'));
      await settle(tester);
    }
  });

  testWidgets('the code is one autofill field, ordered left to right with paste, correction and backspace', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async => switch (call.method) {
      'Clipboard.hasStrings' => {'value': true},
      'Clipboard.getData' => {'text': '01 2-345'},
      _ => null,
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    var submitted = 0;
    await pumpScreen(tester, await loadSheet(tester), Center(
      child: VerificationCode(controller: controller, busy: false, invalid: false, onChanged: () {}, onSubmit: () => submitted++),
    ), AppState(), size: const Size(320, 600), direction: TextDirection.rtl);
    final input = find.byType(EditableText);
    final field = tester.widget<EditableText>(input);
    expect(field.autofillHints, contains(AutofillHints.oneTimeCode));
    expect(field.keyboardType, TextInputType.number);
    expect(field.focusNode.hasFocus, isTrue);
    Finder digit(int i) => find.byKey(ValueKey('otp-digit-$i'));
    expect(tester.getCenter(digit(0)).dx, lessThan(tester.getCenter(digit(5)).dx));

    await tester.longPress(digit(0));
    await settle(tester);
    await tester.tap(find.text('Paste'));
    await settle(tester);
    expect(controller.text, '012345');
    await tester.tap(digit(1));
    await tester.pump();
    expect(controller.selection.textInside(controller.text), '1');
    tester.testTextInput.updateEditingValue(controller.value.replaced(const TextRange(start: 1, end: 2), '9'));
    await tester.pump();
    expect(controller.text, '092345');
    controller.selection = const TextSelection.collapsed(offset: 6);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(controller.text, '09234');
    tester.testTextInput.enterText('12-3456-78');
    await tester.pump();
    expect(digit(7), findsOneWidget);
    expect(controller.text, '12345678');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(submitted, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('browser signup keeps its password and invite fields reachable above a keyboard', (tester) async {
    final h = await SpaceHarness.load(tester);
    final browser = Sms.browser;
    addTearDown(() => Sms.browser = browser);
    Sms.browser = true;
    await h.shoot(
      tester,
      StandaloneWelcome(onDone: () {}),
      'signal-browser',
      size: const Size(344, 690),
      dir: shots,
    );
    expect(find.byKey(const ValueKey('welcome-password')), findsOneWidget);
    expect(find.byKey(const ValueKey('welcome-continue')).hitTestable(), findsOneWidget);
    final invite = find.byKey(const ValueKey('welcome-add-referral'));
    await tester.ensureVisible(invite);
    await tester.tap(invite);
    await tester.pump();
    addTearDown(tester.view.resetViewInsets);
    tester.view.viewInsets = const FakeViewPadding(bottom: 560);
    await tester.pump();
    final code = find.byKey(const ValueKey('welcome-referral'));
    await tester.ensureVisible(code);
    await tester.pump();
    expect(code.hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(code).dy, lessThanOrEqualTo(410));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the form handles a compact phone, a wide window and a verification step', (tester) async {
    final h = await SpaceHarness.load(tester);
    for (final size in [const Size(344, 690), const Size(1280, 800)]) {
      await h.shoot(tester, const SignInScreen(fromWelcome: true), 'signal-width-${size.width.toInt()}', size: size, dark: true, dir: shots);
      expect(find.text('Sign up').hitTestable(), findsOneWidget);
      expect(tester.getSize(sky).width, lessThanOrEqualTo(560));
      expect(tester.getBottomLeft(find.byType(PairButton).last).dy, lessThan(size.height - 16));
      await tester.tap(find.text('Recovery words'));
      await settle(tester);
      expect(find.byType(EditableText), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await h.shoot(tester, const SignInScreen(needsCode: true), 'signal-verify', size: const Size(320, 600), dir: shots);
    final send = find.text('Text me a code');
    await tester.ensureVisible(send);
    await tester.pump();
    expect(send.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
