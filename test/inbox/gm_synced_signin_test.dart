import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/synced_sign_in.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/gm/google_signin.dart';
import 'package:ghost_messaging/gm/google_signin_flow.dart';
import 'package:ghost_messaging/inbox/sign_in_page.dart';
import 'package:ghost_messaging/ui/inbox/sign_in_page.dart';

import '../support/list_harness.dart';

/// GMFB-10 (@kevin, Android 0.11.4: "Getting rcs is annoying due to the workaround we are using so maybe making a
/// chrome extension to automate is a better solution"): the browser extension signs in to Google in a private window
/// and syncs that sign-in to the account; Google Messages' setup pairs with it in one press, no copying.
Future<void> _fonts() async {
  final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
  await loader.load();
}

const _google = {'SID': 's', 'HSID': 'h', 'SSID': 'ss', 'OSID': 'o', 'APISID': 'a', 'SAPISID': 'sa', '__Secure-1PSIDTS': 't'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_fonts);

  Future<void> showFlow(WidgetTester t, GoogleSignInFlow flow) async {
    ListPhone(const []).install();
    await pumpScreen(
      t,
      await loadSheet(t),
      SingleChildScrollView(child: flow),
      AppState(),
      size: const Size(760, 2400),
    );
    await settle(t);
  }

  testWidgets('where the app can show Google\'s own page, it comes first and pairs with what the page ends with', (t) async {
    SignInPage.here = true;
    addTearDown(() {
      SignInPage.here = false;
      SignInPageView.viewForTest = null;
    });
    Map<String, Object?>? asked;
    SignInPageView.viewForTest = (a, created) => Builder(
      builder: (context) {
        if (asked == null) created(7);
        asked = a;
        return const SizedBox.expand();
      },
    );
    final paired = <Map<String, String>>[];
    await showFlow(
      t,
      GoogleSignInFlow(
        synced: () async => null,
        onPair: (c) async {
          paired.add(c);
          return 'Google said no';
        },
      ),
    );
    await t.tap(find.text('Sign in to Google'));
    await settle(t);
    await settle(t);
    expect(asked?['url'], googleSignInUrl);
    expect(asked?.containsKey('verifyGoogleMessages'), isFalse);
    expect(asked?['needed'], googleCookiesNeeded);
    final sent = const StandardMethodCodec().encodeMethodCall(const MethodCall('signedIn', {'cookies': _google, 'values': <String, String>{}, 'agent': 'x'}));
    await t.binding.defaultBinaryMessenger.handlePlatformMessage('${SignInPageView.viewType}/7', sent, (_) {});
    await settle(t);
    await settle(t);
    expect(paired, [_google]);
    expect(find.byKey(const ValueKey('sign-in-page-host')), findsNothing, reason: 'the window is closed');
    expect(find.text('Google said no'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('gm-page')), matching: find.text('Google said no')), findsOneWidget);

    await t.tap(find.text('Sign in to Google'));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('sign-in-page-other-way')));
    await settle(t);
    expect(find.byKey(const ValueKey('sign-in-page-host')), findsNothing);
    expect(paired, [_google], reason: 'Switching methods leaves the sign-in window without pairing again.');

    // On the phone there is no such page, and no word of an extension for a computer's browser, unless what it signed in
    // to is there already.
    expect(find.byKey(const ValueKey('gm-synced')), findsOneWidget);
    await showFlow(t, GoogleSignInFlow(onPhone: true, synced: () async => null, onPair: (_) async => null));
    await settle(t);
    expect(find.byKey(const ValueKey('gm-page')), findsNothing);
    expect(find.byKey(const ValueKey('gm-synced')), findsNothing);
    expect(find.textContaining('extension'), findsNothing);
    await showFlow(t, GoogleSignInFlow(key: UniqueKey(), onPhone: true, synced: () async => const SyncedSignIn(_google, at: 1), onPair: (_) async => null));
    await settle(t);
    expect(find.text('Use the Google sign-in from your browser'), findsOneWidget);
  });

  for (final outcome in ['accepted', 'error', 'missing', 'cancelled']) {
    testWidgets('Google browser check $outcome keeps the regular pairing path separate', (t) async {
      SignInPage.here = true;
      addTearDown(() {
        SignInPage.here = false;
        SignInPageView.viewForTest = null;
      });
      var opened = false;
      SignInPageView.viewForTest = (args, created) => Builder(
        builder: (context) {
          expect(args['verifyGoogleMessages'], isTrue);
          if (!opened) created(19);
          opened = true;
          return const SizedBox.expand();
        },
      );
      var attempts = 0;
      await showFlow(
        t,
        GoogleSignInFlow(
          synced: () async => null,
          onPair: (_) => fail('must never silently retry using cookies alone'),
          onVerifiedPair: (cookies, check) async {
            expect(cookies, _google);
            expect(check, 'synthetic');
            attempts++;
            return null;
          },
        ),
      );
      await t.tap(find.text('Sign in to Google'));
      await settle(t);
      await settle(t);
      Future<void> send(MethodCall event) async {
        final data = const StandardMethodCodec().encodeMethodCall(event);
        await t.binding.defaultBinaryMessenger.handlePlatformMessage('${SignInPageView.viewType}/19', data, (_) {});
        await settle(t);
      }
      expect(opened, isTrue);
      await send(const MethodCall('checkingGoogle'));
      expect(find.text('Google is verifying this sign-in…'), findsOneWidget);
      expect(attempts, 0);
      if (outcome == 'cancelled') {
        await t.tap(find.byKey(const ValueKey('sign-in-page-other-way')));
        await settle(t);
      } else if (outcome == 'error') {
        await send(const MethodCall('googleCheckFailed'));
      } else {
        await send(MethodCall('signedIn', {
          'cookies': _google,
          'values': {if (outcome == 'accepted') 'verification': 'synthetic'},
        }));
      }
      await settle(t);
      expect(attempts, outcome == 'accepted' ? 1 : 0);
      expect(find.textContaining('No pairing request'), ['missing', 'error'].contains(outcome) ? findsOneWidget : findsNothing);
      expect(find.textContaining('synthetic'), findsNothing);
      expect(find.byKey(const ValueKey('sign-in-page-host')), findsNothing);
    });
  }

  for (final phone in [false, true]) {
    testWidgets('delayed Google denial stays by the submitted request (phone: $phone)', (t) async {
      SignInPage.here = true;
      addTearDown(() => SignInPage.here = false);
      const denied = 'Google needs an extra security check for this sign-in.';
      final result = ValueNotifier<String?>(null);
      addTearDown(result.dispose);
      ListPhone(const []).install();
      await pumpScreen(
        t,
        await loadSheet(t),
        SingleChildScrollView(
          child: ValueListenableBuilder<String?>(
            valueListenable: result,
            builder: (context, problem, _) => GoogleSignInFlow(
              onPhone: phone,
              synced: () async => null,
              onPair: (cookies) async {
                expect(cookies, _google);
                return null;
              },
              problem: problem,
            ),
          ),
        ),
        AppState(),
        size: const Size(760, 2400),
      );
      await settle(t);
      final field = find.byType(EditableText);
      await t.enterText(field, _google.entries.map((e) => '${e.key}=${e.value}').join('; '));
      await t.pump();
      await t.tap(find.text('Pair'));
      await settle(t);
      result.value = denied;
      await settle(t);
      expect(find.text(denied), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('gm-page')), matching: find.text(denied)), findsNothing);
      expect(t.widget<EditableText>(field).controller.text, isEmpty);
    });
  }

  testWidgets('a challenge appears only for the current pairing and goes away on denial', (t) async {
    final challenge = ValueNotifier<String?>(null);
    addTearDown(challenge.dispose);
    const blocked = 'Google requires a security check before it can show a pairing emoji.';
    ListPhone(const []).install();
    await pumpScreen(
      t,
      await loadSheet(t),
      SingleChildScrollView(
        child: ValueListenableBuilder<String?>(
          valueListenable: challenge,
          builder: (context, emoji, _) => GoogleSignInFlow(
            synced: () async => null,
            onPair: (_) async => null,
            emoji: emoji,
            problem: emoji == null ? blocked : null,
          ),
        ),
      ),
      AppState(),
      size: const Size(760, 2400),
    );
    await settle(t);
    expect(find.text(blocked), findsOneWidget);
    expect(find.text('🦊'), findsNothing);
    challenge.value = '🦊';
    await settle(t);
    expect(find.text('🦊'), findsOneWidget);
    expect(find.text(blocked), findsNothing);
    expect(find.text('Pair'), findsNothing);
    challenge.value = null;
    await settle(t);
    expect(find.text('🦊'), findsNothing);
    expect(find.text(blocked), findsOneWidget);
  });

  testWidgets('a failed helper call lets the user try again and keeps exception details out of the form', (t) async {
    var calls = 0;
    await showFlow(
      t,
      GoogleSignInFlow(
        synced: () async => const SyncedSignIn(_google, at: 1),
        onPair: (_) async {
          if (++calls == 1) throw StateError('internal details');
          return null;
        },
      ),
    );
    final start = find.text('Use the Google sign-in from your browser');
    await t.tap(start);
    await settle(t);
    expect(find.textContaining("Couldn't start pairing"), findsOneWidget);
    expect(find.textContaining('internal details'), findsNothing);
    await t.tap(start);
    await settle(t);
    expect(calls, 2);
    expect(find.textContaining("Couldn't start pairing"), findsNothing);
  });

  testWidgets('no browser uses the clipboard once and a refused copy stays on the current step', (t) async {
    await showFlow(
      t,
      GoogleSignInFlow(onOpenPrivate: () async => false, onPair: (_) async => null, synced: () async => null),
    );
    var copies = 0;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData' && ++copies == 1) throw PlatformException(code: 'denied');
      return null;
    });
    await t.tap(find.text('Copy the link'));
    await settle(t);
    expect(find.textContaining("Couldn't copy the link"), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await t.tap(find.text('Open in a private window'));
    await settle(t);
    expect(copies, 2);
    expect(find.textContaining('No browser could be opened'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    await settle(t);
  });

  testWidgets('closing the phone setup during a slow copy never updates a disposed page', (t) async {
    await showFlow(t, GoogleSignInFlow(onPhone: true, onPair: (_) async => null, synced: () async => null));
    final copy = Completer<void>();
    var started = false;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        started = true;
        await copy.future;
      }
      return null;
    });
    await t.tap(find.text('Copy the link'));
    await t.pump();
    expect(started, isTrue);
    await t.pumpWidget(const SizedBox());
    copy.complete();
    await t.pump();
    expect(t.takeException(), isNull);
  });

  testWidgets('a rejected synced entry keeps the manual option available and handles keyboard submission', (t) async {
    var calls = 0, windows = 0;
    await showFlow(
      t,
      GoogleSignInFlow(
        synced: () async => const SyncedSignIn(_google, at: 1),
        onOpenPrivate: () async {
          windows++;
          return true;
        },
        onPair: (data) async {
          calls++;
          expect(data, _google);
          return calls == 1 ? 'Expired' : null;
        },
      ),
    );
    await t.tap(find.text('Use the Google sign-in from your browser'));
    await settle(t);
    expect(find.textContaining('sign-in may have ended'), findsOneWidget);
    await t.tap(find.text('Open in a private window'));
    await settle(t);
    expect(windows, 1);
    final field = find.byType(EditableText);
    Future<void> submit(Map<String, String> fixture) async {
      final text = fixture.entries.map((item) => '${item.key}=${item.value}').join('; ');
      await t.enterText(field, text);
      await t.pump();
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settle(t);
    }

    await submit({..._google}..remove('HSID'));
    expect(find.textContaining('missing HSID'), findsOneWidget);
    expect(calls, 1);
    await submit(_google);
    expect(t.widget<EditableText>(field).obscureText, isTrue);
    expect(t.widget<EditableText>(field).controller.text, isEmpty);
    expect(calls, 2);
    expect(find.textContaining('missing HSID'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('an invalid entry explains the problem without handing anything to the helper', (t) async {
    var requests = 0;
    await showFlow(
      t,
      GoogleSignInFlow(
        synced: () async => null,
        onPair: (_) async {
          requests++;
          return null;
        },
      ),
    );
    await t.enterText(find.byType(EditableText), 'not a request');
    await t.pump();
    await t.tap(find.text('Pair'));
    await settle(t);
    expect(find.textContaining("doesn't look like"), findsOneWidget);
    expect(requests, 0);
  });

  testWidgets('a synced sign-in pairs in one press, with exactly its cookies', (tester) async {
    ListPhone(const []).install();
    final sheet = await loadSheet(tester);
    Map<String, String>? paired;
    await pumpScreen(
      tester,
      sheet,
      SingleChildScrollView(
        child: GoogleSignInFlow(
          onPair: (c) async {
            paired = c;
            return null;
          },
          synced: () async => const SyncedSignIn(_google, at: 1),
        ),
      ),
      AppState(),
    );
    await settle(tester);
    expect(find.text('Your browser has signed in for you'), findsOneWidget);
    await tester.tap(find.text('Use the Google sign-in from your browser'));
    await settle(tester);
    expect(paired, _google);
    expect(tester.takeException(), isNull);
  });

  testWidgets('with none synced (or one missing a cookie), it says where to get the extension, and the steps stay', (tester) async {
    ListPhone(const []).install();
    final sheet = await loadSheet(tester);
    await pumpScreen(
      tester,
      sheet,
      SingleChildScrollView(child: GoogleSignInFlow(onPair: (_) async => null, synced: () async => const SyncedSignIn({'SID': 's'}, at: 1))),
      AppState(),
    );
    await settle(tester);
    expect(find.text('Or let your browser do steps 1 to 3'), findsOneWidget);
    expect(find.text('Use the Google sign-in from your browser'), findsNothing);
    expect(find.text('Sign in to Google in a private window'), findsOneWidget, reason: 'the steps by hand are still there');
  });
}
