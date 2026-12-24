// The setup step that asks Android to let Uplink handle texts, and the RCS step after it (lib/ui/account/setup.dart,
// lib/ui/inbox/rcs_setup.dart). Covers a refusal, a missing answer, and coming back from Android's own settings.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/inbox/rcs_setup.dart';
import 'package:ghost_messaging/ui/account/setup.dart';

import '../../support/list_harness.dart';

void main() {
  late Map<String, bool> status;
  late AppState state;
  late List<String> requests;
  late int completed;
  late bool acceptDefault, grantSms, unavailable;
  Completer<void>? waiting;

  setUp(() {
    status = {'gmInstalled': true};
    state = AppState();
    requests = [];
    waiting = null;
    completed = 0;
    grantSms = true;
    acceptDefault = unavailable = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (
      call,
    ) async {
      requests.add(call.method);
      if (unavailable && (call.method == 'status' || call.method == 'arriving')) {
        throw PlatformException(code: 'not-ready');
      }
      switch (call.method) {
        case 'status':
        case 'requestPermissions':
          return status;
        case 'arriving':
          return {'sideloaded': true};
        case 'requestDefault':
          await waiting?.future;
          return status['isDefault'] = acceptDefault;
        case 'requestSms':
          status['sms'] = grantSms;
          return status;
        default:
          return null;
      }
    });
  });

  Future<void> open(WidgetTester tester, {bool rcs = false}) async {
    await pumpScreen(
      tester,
      await loadSheet(tester),
      rcs
          ? const RcsSetupScreen()
          : SingleChildScrollView(
              child: TextsStep(hue: const Color(0xff445566), onDone: () => completed++),
            ),
      state,
      size: const Size(760, 1250),
    );
  }

  Future<void> press(WidgetTester tester, String label) async {
    final target = find.text(label).last;
    await tester.ensureVisible(target);
    await tester.tap(target);
    await settle(tester);
  }

  Future<void> resume(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
  }

  testWidgets('declining the default request offers Android settings and a successful retry', (tester) async {
    status['gmInstalled'] = false;
    await open(tester);
    await press(tester, 'Set as default SMS app');
    expect(completed, 0);
    expect(find.text("Uplink isn't the default yet"), findsOneWidget);
    await press(tester, "Open Android's page for Uplink");
    expect(requests, contains('openAppInfo'));
    acceptDefault = true;
    await press(tester, 'Try again');
    expect(completed, 1);
    expect(find.text('Uplink is your texting app.'), findsOneWidget);
  });

  testWidgets('an Android response after leaving Settings cannot complete the disposed page', (tester) async {
    acceptDefault = true;
    waiting = Completer<void>();
    await open(tester);
    await press(tester, 'Set as default SMS app');
    expect(find.text('Waiting for Android…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    waiting!.complete();
    await settle(tester);
    expect(completed, 0);
  });

  testWidgets('permission to work beside Google Messages completes once even when notification access is already granted', (tester) async {
    status['bridge'] = true;
    await open(tester);
    await press(tester, 'Use beside Google Messages');
    expect(requests, containsAllInOrder(['requestSms', 'requestPermissions']));
    expect(find.text('Uplink is working beside Google Messages.'), findsOneWidget);
    expect(completed, 1);
    await resume(tester);
    expect(completed, 1);
  });

  testWidgets('notification access is requested only after SMS and checked again when Android returns', (tester) async {
    grantSms = false;
    await open(tester);
    await press(tester, 'Use beside Google Messages');
    expect(requests, isNot(contains('bridgeAccess')));
    expect(completed, 0);
    grantSms = true;
    await press(tester, 'Use beside Google Messages');
    expect(requests, contains('bridgeAccess'));
    expect(completed, 0);
    status['bridge'] = true;
    await resume(tester);
    expect(completed, 1);
  });

  testWidgets('setup recovers from unavailable platform status without falsely completing', (tester) async {
    unavailable = true;
    await open(tester);
    expect(find.text('Set as default SMS app'), findsOneWidget);
    unavailable = false;
    await resume(tester);
    expect(find.text('Use beside Google Messages'), findsOneWidget);
    expect(completed, 0);
  });

  testWidgets('returning from RCS permissions completes the embedded steps and the parent once', (tester) async {
    state.setFlag('rcs_setup', true);
    await open(tester);
    expect(find.text('Finish setting up RCS'), findsOneWidget);
    expect(find.byType(RcsSteps), findsOneWidget);
    status.addAll({'bridge': true, 'sms': true});
    await resume(tester);
    expect(completed, 1);
    expect(state.flag('rcs_setup'), isFalse);
  });

  testWidgets('RCS instructions record the Android settings handoff, SMS and silent notification choices', (tester) async {
    await open(tester, rcs: true);
    expect(tester.widget<RcsSetupScreen>(find.byType(RcsSetupScreen)).usagePage, 'settings/rcs-setup');
    await press(tester, 'Open Default apps');
    expect(requests, contains('openDefaultApps'));
    expect(state.flag('rcs_setup'), isTrue);
    await press(tester, 'Allow');
    expect(requests, contains('requestSms'));
    await press(tester, "They're silent");
    expect(state.flag('gm_silent_chosen'), isTrue);
  });
}
