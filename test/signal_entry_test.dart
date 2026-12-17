import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/welcome.dart';
import 'package:ghost_messaging/ui/account_screens.dart';
import 'package:ghost_messaging/ui/signal_wave.dart';

import 'support/list_harness.dart';
import 'support/space_call_harness.dart' show SpaceHarness;

void main() {
  final wave = find.byType(SignalWave);
  final play = find.byKey(const ValueKey('signal-play'));
  const shots = '../build/test-shots';

  testWidgets('Signal opens both entry pages with reachable actions in light and dark', (tester) async {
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
      expect(wave, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('welcome-sign-in')));
      await h.again(tester, 'signal-sign-in', dark: dark, dir: shots);
      expect(find.text('Sign up').hitTestable(), findsOneWidget);
      expect(find.text('Sign in').last.hitTestable(), findsOneWidget);
      expect(find.textContaining('Signing in makes this device'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Sign up'));
      await settle(tester);
    }
  });

  testWidgets('tapping and dragging disturb a still signal, play runs continuously and pause stops it', (tester) async {
    await pumpScreen(tester, await loadSheet(tester), const SignInScreen(), AppState());
    expect(tester.hasRunningAnimations, isFalse);
    await tester.tap(wave);
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
    await tester.drag(wave, const Offset(80, -55));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
    await tester.tap(play);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.tap(play);
    await tester.pumpAndSettle();
    await tester.tap(wave);
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('username edits send a ripple, password edits and reduced motion do not', (tester) async {
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const SignInScreen(), AppState());
    final fields = find.byType(EditableText);
    final username = tester.widget<EditableText>(fields.first).controller;
    final password = tester.widget<EditableText>(fields.last).controller;
    password.text = 'example';
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    username.text = 'maya';
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
    username.selection = const TextSelection.collapsed(offset: 2);
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    await pumpScreen(tester, sheet, const MediaQuery(data: MediaQueryData(disableAnimations: true), child: SignInScreen()), AppState());
    tester.widget<EditableText>(fields.first).controller.text = 'maya';
    await tester.tap(wave);
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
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
      expect(tester.getSize(wave).width, lessThanOrEqualTo(560));
      expect(tester.getBottomLeft(find.text('Sign in').last).dy, lessThan(size.height - 24));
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
