// The feedback nudge over the compose box (lib/ui/settings/feedback_tab.dart): it comes after the fifth message sent, and once
// put away it stays away.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/analytics/analytics.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/feedback/feedback_api.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show HubCarrier, KeysSigner;
import 'package:ghost_messaging/net/net.dart' show Net;
import 'package:ghost_messaging/ui/chat/composer_box.dart';
import 'package:ghost_messaging/ui/settings/feedback_screen.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/voice.dart' show HubVoiceRoute;
import 'package:ghost_messaging/ui/settings/feedback_tab.dart';

import '../../support/space_call_harness.dart';

class _Offline extends Fake implements HttpClient {
  @override
  Duration? connectionTimeout;
  final requests = <Uri>[];
  bool closed = false;

  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    requests.add(url);
    throw const SocketException('offline');
  }

  @override
  void close({bool force = false}) => closed = true;
}

/// Share feedback over the compose box (lib/ui/settings/feedback_tab.dart): nothing until a few
/// messages have been sent, then a strip that is Share feedback's button and a cross, and once put away never again.
void main() {
  Future<SpaceHarness> load(WidgetTester tester) async {
    final h = await SpaceHarness.load(tester);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      return switch (call.method) {
        'update' => <String, Object?>{'phase': 'idle', 'current': '0.13.7'},
        'prefs' => <String, String>{},
        _ => null,
      };
    });
    return h;
  }

  setUp(() => FeedbackNudge.instance.debugReset());

  Widget page() => Column(children: [
        const Spacer(),
        ComposerBox(asksFeedback: true, field: const Text('Message'), typing: false),
        const SizedBox(height: 16),
      ]);

  final tab = find.byKey(const ValueKey('feedback-tab'));

  Future<void> send(WidgetTester tester, int n) async {
    for (var i = 0; i < n; i++) {
      Analytics.instance.capture(UsageEvent.messageSent, {'chat': 'thread'});
    }
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  test('a saved hexadecimal count reaches the same fifth-message threshold', () {
    final app = AppState()..keep('feedback_nudge_sent', '0x4');
    final nudge = FeedbackNudge.instance..attach(app);
    expect(nudge.due, isFalse);
    nudge.sent();
    expect(nudge.count, 5);
    expect(nudge.due, isTrue);
    expect(app.choice('feedback_nudge_sent', ''), '5');
  });

  testWidgets('shown after the fifth message sent, over the box, and put away for good by its cross', (tester) async {
    final h = await load(tester);
    addTearDown(tester.view.reset);
    await h.shoot(tester, page(), 'feedback-tab-none', size: SpaceHarness.phone);
    expect(tab, findsNothing);
    await send(tester, FeedbackNudge.after - 1);
    expect(tab, findsNothing, reason: 'four messages: not yet');
    await send(tester, 1);
    expect(tab, findsOneWidget);
    expect(find.text('Share feedback'), findsOneWidget);
    final strip = tester.getRect(tab), field = tester.getRect(find.text('Message'));
    expect(strip.top, lessThan(field.top - 30), reason: 'its strip stands above the box');
    expect(strip.bottom, greaterThan(field.top - 20), reason: 'and runs on under the box\'s top edge');
    // Each picture is a fresh app with nothing kept: five more messages, and the picture again.
    for (final (name, size, dark) in [('feedback-tab', SpaceHarness.phone, false), ('feedback-tab', SpaceHarness.phone, true), ('feedback-tab-computer', SpaceHarness.computer, false)]) {
      await h.shoot(tester, page(), name, size: size, dark: dark);
      await send(tester, FeedbackNudge.after);
      expect(tab, findsOneWidget, reason: name);
      if (autoUpdateGoldenFiles) await h.again(tester, name, dark: dark);
    }

    await tester.tap(find.byKey(const ValueKey('feedback-tab-close')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tab, findsNothing);
    expect(AppState.of(tester.element(find.byType(ComposerBox))).choice('feedback_nudge_done', ''), 'on');
    await send(tester, 20);
    expect(tab, findsNothing, reason: 'put away, it stays away');
  });

  testWidgets('Sharing from the nudge opens the feedback drawer and dismisses the prompt even after cancellation', (
    tester,
  ) async {
    final h = await load(tester);
    addTearDown(tester.view.reset);
    await h.shoot(tester, page(), 'feedback-tab-open', size: SpaceHarness.phone);
    await send(tester, FeedbackNudge.after);
    // The whole strip is the button, not the words in it alone.
    final strip = tester.getRect(find.byKey(const ValueKey('feedback-tab-open'))), words = tester.getRect(find.text('Share feedback'));
    expect(strip.width, greaterThan(tester.getRect(tab).width - 60));
    await tester.tapAt(Offset(strip.right - 8, words.center.dy));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('feedback-drawer')), findsOneWidget);
    expect(find.byKey(const ValueKey('feedback-send')), findsOneWidget);
    Navigator.of(tester.element(find.byType(FeedbackScreen))).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await send(tester, FeedbackNudge.after);
    expect(find.byType(FeedbackScreen), findsNothing);
    expect(tab, findsNothing);
    expect(AppState.of(tester.element(find.byType(ComposerBox))).choice('feedback_nudge_done', ''), 'on');
  });

  test(
    'The live feedback handler uses the space signer if the account is disconnected and stops on transport failure',
    () async {
      final voice = Voice.instance;
      final prior = voice.route;
      final offline = _Offline();
      voice.testRoute = HubVoiceRoute(
        HubCarrier(
          url: 'wss://offline.invalid/hub',
          signer: KeysSigner(NetKeys.generate()),
          dial: (_) => fail('Feedback must not open a socket'),
        ),
      );
      addTearDown(() => voice.testRoute = prior);
      const report = FeedbackReport(
        type: FeedbackType.bug,
        text: 'The editor lost its position.',
        version: '0.14.7',
        platform: 'android',
      );
      await HttpOverrides.runZoned(() async {
        await expectLater(
          sendFeedbackLive(report),
          throwsA(isA<FeedbackError>().having((e) => e.message, 'message', contains('Check your connection'))),
        );
      }, createHttpClient: (_) => offline);
      expect(offline.requests, [feedbackUrlFor(Net.defaultHub)]);
      expect(offline.closed, isTrue);
    },
  );

  testWidgets('counted whether or not usage is shared', (tester) async {
    final h = await load(tester);
    addTearDown(tester.view.reset);
    expect(Analytics.instance.enabled, isFalse, reason: 'no usage sharing in tests');
    await h.shoot(tester, page(), 'feedback-tab-none', size: SpaceHarness.phone);
    await send(tester, FeedbackNudge.after);
    expect(tab, findsOneWidget);
  });
}
