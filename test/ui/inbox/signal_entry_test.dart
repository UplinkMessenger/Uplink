// The first pages a new person sees: the Orbit artwork, signing in, signing up and typing the texted code.
// It has nothing to do with the Signal network, whatever the file's name suggests.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/welcome.dart';
import 'package:ghost_messaging/ui/account/account_screens.dart';
import 'package:ghost_messaging/ui/orbit/orbit_scene.dart';
import 'package:ghost_messaging/ui/account/computers.dart' show PairButton;
import 'package:ghost_messaging/ui/account/verification_code.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart' show SpaceHarness;

void main() {
  final sky = find.byType(OrbitScene);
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
      final form = tester.element(find.byType(PairButton).last).tokens;
      expect(form.attrs['theme-preset'], 'orbit');
      expect(form.color('app-paper').toARGB32(), 0xff121418);
      expect(find.text('Sign up').hitTestable(), findsOneWidget);
      expect(find.text('Sign in').last.hitTestable(), findsOneWidget);
      expect(find.textContaining('restarts Uplink'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Sign up'));
      await settle(tester);
    }
  });

  testWidgets('sign-in and system back keep the same Orbit clock, pause state and sign-up draft', (tester) async {
    final ready = Me.instance.ready;
    addTearDown(() => Me.instance.ready = ready);
    Me.instance.ready = true;
    await pumpScreen(tester, await loadSheet(tester), StandaloneWelcome(onDone: () {}), AppState(), size: const Size(684, 760));
    final scene = tester.state(sky);
    final island = find.image(const AssetImage('assets/art/orbit/island.webp'));
    final signupName = find.descendant(of: find.byKey(const ValueKey('welcome-username')), matching: find.byType(EditableText));
    await tester.enterText(signupName, 'maya');
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(play);
    await settle(tester);
    final paused = tester.getTopLeft(island);
    await tester.tap(find.byKey(const ValueKey('welcome-sign-in')));
    await settle(tester);
    expect(find.byType(SignInScreen), findsOneWidget);
    expect(tester.state(sky), same(scene));
    expect(tester.getTopLeft(island), paused);

    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(tester.widget<EditableText>(signupName).controller.text, 'maya');
    expect(tester.state(sky), same(scene));
    expect(tester.getTopLeft(island), paused);
    await tester.tap(play);
    await settle(tester);
    expect(tester.getTopLeft(island), isNot(paused));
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
      const size = Size(684, 760);
      await h.shoot(tester, StandaloneWelcome(onDone: () {}), 'orbit-desktop', size: size, dir: shots, dark: dark);
      expect(tester.getRect(sky), Offset.zero & size);
      if (autoUpdateGoldenFiles && dark) {
        await tester.pump(const Duration(milliseconds: 1850));
        await h.again(tester, 'orbit-desktop-motion', dir: shots, dark: dark);
      }
      expect(find.byKey(const ValueKey('welcome-continue')).hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('welcome-sign-in')));
      await h.again(tester, 'orbit-desktop-login', dir: shots, dark: dark);
      expect(tester.getRect(sky), Offset.zero & size);
      expect(tester.getBottomLeft(find.byType(PairButton).last).dy, lessThanOrEqualTo(size.height - 16));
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
    for (final size in const [Size(344, 690), Size(544, 780), Size(960, 680), Size(1280, 800)]) {
      await h.shoot(tester, const SignInScreen(fromWelcome: true), 'signal-width-${size.width.toInt()}', size: size, dark: true, dir: shots);
      expect(find.text('Sign up').hitTestable(), findsOneWidget);
      expect(tester.getRect(sky), Offset.zero & size);
      expect(tester.getSize(find.byType(PairButton).last).width, lessThanOrEqualTo(462));
      final lake = find.image(const AssetImage('assets/art/orbit/crystal-lake.webp'));
      expect(tester.getTopLeft(lake.first).distance, lessThan(.01));
      expect(tester.getBottomRight(lake.last).dx, closeTo(size.width, .01));
      expect(tester.getBottomRight(lake.last).dy, closeTo(size.height, .01));
      expect(tester.getBottomLeft(find.byType(PairButton).last).dy, lessThan(size.height - 16));
      await tester.tap(find.text('Recovery words'));
      await settle(tester);
      expect(find.byType(EditableText), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await h.shoot(tester, const SignInScreen(needsCode: true), 'signal-verify', size: const Size(320, 600), dir: shots);
    final send = find.text('Text me a code');
    expect(tester.element(send).tokens.attrs['theme-preset'], 'orbit');
    await tester.ensureVisible(send);
    await tester.pump();
    expect(send.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
