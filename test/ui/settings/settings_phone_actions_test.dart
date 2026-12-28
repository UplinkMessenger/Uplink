// The settings that need the phone: paired computers, Android's permissions, RCS setup, notifications and app updates.
// The phone is a stand-in that can refuse, and each row must then show what really happened.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/account/computers.dart';
import 'package:ghost_messaging/ui/inbox/gm_guide_screen.dart';
import 'package:ghost_messaging/ui/inbox/gm_web_screen.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/inbox/rcs_setup.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/settings/settings_panes.dart';
import 'package:glacier/glacier.dart' show GlacierSwitch;

import '../../support/list_harness.dart';
import '../../support/settings_actions.dart';

class _Computer extends Fake implements SmsCalls {}

void main() {
  late AppState app;
  late SettingsModel model;
  late ListPhone device;
  late List<MethodCall> calls;
  late bool defaultApp;
  late List<Map<String, Object?>> computerList;
  String? refusal;
  final original = Sms.calls;
  const permissionless = SmsStatus(
    isDefault: false,
    contacts: false,
    notifications: false,
    phone: false,
    gmInstalled: true,
    bubbles: 'selected',
  );
  const beside = SmsStatus(isDefault: false, contacts: true, notifications: false, phone: true, gmInstalled: true, bridge: true, sms: true);
  setUp(() {
    app = AppState();
    model = SettingsModel(app)..status = permissionless;
    device = ListPhone([])..install();
    calls = [];
    defaultApp = false;
    computerList = [];
    refusal = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (
      call,
    ) async {
      calls.add(call);
      if (call.method == refusal) throw PlatformException(code: 'unavailable');
      switch (call.method) {
        case 'status':
        case 'requestPermissions':
          return {
            'isDefault': defaultApp,
            'contacts': false,
            'notifications': false,
            'phone': false,
            'gmInstalled': true,
            'bubbles': 'selected',
          };
        case 'requestDefault':
          defaultApp = true;
          return true;
        case 'devLogRead':
          return {'report': 'Clean log', 'lines': []};
        case 'mmsRetry':
          return 3;
        case 'e2eMine':
          return 'Replacement';
        case 'arriving':
          return <String, Object?>{};
        case 'deskList':
          return computerList;
        case 'update':
          return {'phase': 'idle', 'auto': false};
        default:
          return null;
      }
    });
  });
  tearDown(() {
    Sms.calls = original;
    Sms.textsOff = false;
    model.dispose();
    resetVersionTaps();
  });
  Iterable<MethodCall> called(String what) => calls.where((c) => c.method == what);
  Future<void> show(WidgetTester tester, String id) async {
    final section = settingsSectionsOn(SettingsWhere.phone).firstWhere((s) => s.id == id);
    await drawSettings(
      tester,
      ListenableBuilder(
        listenable: model,
        builder: (context, _) => SingleChildScrollView(child: Column(children: section.page(context, model))),
      ),
      app: app,
    );
  }

  Future<void> toggle(WidgetTester tester, String label) =>
      press(tester, find.byWidgetPredicate((w) => w is GlacierSwitch && w.ariaLabel == label));

  const laptop = Computer(id: 'one', name: 'Test laptop', relay: 'https://relay.example', via: 'local');

  for (final denied in [true, false]) {
    testWidgets('changing how a computer connects refreshes the saved choice (denied: $denied)', (t) async {
      model.computers = [laptop];
      computerList = [
        {'id': 'one', 'name': 'Test laptop', 'mode': denied ? 'both' : 'relay', 'relay': laptop.relay},
      ];
      if (denied) refusal = 'deskSetMode';
      await show(t, 'computers');
      await selectText(t, 'Test laptop');
      expect(find.text('Local network only'), findsOneWidget);
      await selectText(t, 'Relay only');
      expect(called('deskSetMode').single.arguments, {'id': 'one', 'mode': 'relay'});
      expect(called('deskList'), isNotEmpty);
      expect(model.computers.single.mode, denied ? 'both' : 'relay');
      expect(find.textContaining("Couldn't change it"), denied ? findsOneWidget : findsNothing);
    });

    testWidgets('removing a paired computer needs confirmation and reports the actual result (denied: $denied)', (
      t,
    ) async {
      model.computers = [laptop];
      if (denied) {
        refusal = 'deskUnpair';
        computerList = [
          {'id': 'one', 'name': 'Test laptop'},
        ];
      }
      await show(t, 'computers');
      await selectText(t, 'Test laptop');
      await selectText(t, 'Unpair');
      expect(find.textContaining('Unpair Test laptop?'), findsOneWidget);
      expect(called('deskUnpair'), isEmpty);
      await selectText(t, 'Unpair');
      expect(called('deskUnpair').single.arguments, {'id': 'one'});
      expect(model.computers, hasLength(denied ? 1 : 0));
      expect(find.text('Test laptop is unpaired'), denied ? findsNothing : findsOneWidget);
      expect(find.textContaining("Couldn't unpair"), denied ? findsOneWidget : findsNothing);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('a local-only computer offers local connection and links to both Android settings', (t) async {
    model.computers = [const Computer(id: 'local', name: 'Offline laptop', mode: 'local')];
    await show(t, 'computers');
    await selectText(t, 'The "Paired with…" notification');
    await selectText(t, 'Battery use');
    expect(called('deskNotificationSettings'), hasLength(1));
    expect(called('openAppInfo'), hasLength(1));
    await selectText(t, 'Offline laptop');
    expect(find.textContaining('Local network only'), findsOneWidget);
    expect(find.text('Relay only'), findsNothing);
    expect(find.text('Local network, then relay'), findsNothing);
  });

  testWidgets('returning from pairing checks the current list again', (t) async {
    await show(t, 'computers');
    await selectText(t, 'Pair a computer');
    expect(find.byType(PairComputerScreen), findsOneWidget);
    computerList = [
      {'id': 'new', 'name': 'New laptop'},
    ];
    await popPage(t);
    expect(find.text('New laptop'), findsOneWidget);
    expect(called('deskList'), isNotEmpty);
  });

  testWidgets('the default app, contacts and number permission controls refresh what Android granted', (tester) async {
    await show(tester, 'android');
    await selectText(tester, 'Contacts');
    await selectText(tester, 'Phone number');
    await selectText(tester, 'Default SMS app');
    expect(called('requestPermissions'), hasLength(2));
    expect(called('requestDefault'), hasLength(1));
    expect(called('status'), hasLength(3));
    expect(model.status?.isDefault, isTrue);
  });

  testWidgets('Android diagnostics lead to the right settings, retry MMS and copy a report without sharing', (tester) async {
    model.arriving = const Arriving(
      oldInstalled: true,
      oldHasRcs: true,
      oldLabel: 'Previous app',
      recentTexts: 3,
      texts: 10,
      sideloaded: true,
    );
    model.mms = const MmsStatus(sim: false, waiting: 3, carrier: 'Mobile test');
    await show(tester, 'android');
    expect(find.textContaining('Few of your recent messages'), findsOneWidget);
    for (final label in [
      'Notification access is off',
      'Make Uplink the default instead',
      'Turn RCS off with a code',
      'Or turn it off in Previous app',
      'Allow restricted settings',
    ]) {
      await selectText(tester, label);
    }
    expect(called('bridgeAccess'), hasLength(1));
    expect(called('openDefaultApps'), hasLength(2));
    expect(called('openRcsOff'), hasLength(1));
    expect(called('openAppInfo'), hasLength(1));
    await selectText(tester, '3 waiting to be fetched');
    expect(called('mmsRetry'), hasLength(1));
    expect(find.text('Asking for 3 again'), findsOneWidget);
    await selectText(tester, 'Copy a report');
    expect(device.copied.single, contains('Mobile test'));
    expect(called('shareText'), isEmpty);
  });

  testWidgets('enabling texts from Settings finishes the setup and reads fresh phone preferences', (tester) async {
    Sms.textsOff = true;
    await show(tester, 'texts');
    await selectText(tester, 'Set as default SMS app');
    expect(Sms.textsOff, isFalse);
    expect(model.status?.isDefault, isTrue);
    expect(find.text('Texts are on'), findsOneWidget);
  });

  testWidgets('RCS options reach setup, the Google Messages helper and desktop guidance', (tester) async {
    await show(tester, 'rcs');
    for (final target in {
      'Set up RCS': RcsSetupScreen,
      'Google Messages connection': GmWebScreen,
      'On a Mac or PC': GmGuideScreen,
    }.entries) {
      await selectText(tester, target.key);
      expect(find.byType(target.value), findsOneWidget);
      await popPage(tester);
    }
    expect(called('requestDefault'), isEmpty);
  });

  testWidgets('Android call preferences show the sleep restriction only while closed-app calls are enabled', (tester) async {
    final previous = NativeClient.overrideForTest;
    addTearDown(() => NativeClient.overrideForTest = previous);
    NativeClient.overrideForTest = NativeClient.android;
    model.status = const SmsStatus(isDefault: true, contacts: true, notifications: true, phone: true, battery: false);
    await show(tester, 'notifications');
    expect(keyed('stay-reachable-sleep'), findsNothing);
    await toggle(tester, 'Ring when the app is closed');
    expect(app.choice('stay_reachable', ''), 'on');
    expect(find.descendant(of: keyed('stay-reachable-sleep'), matching: find.text('Not allowed')), findsOneWidget);
    await toggle(tester, 'Ring when the app is closed');
    expect(app.choice('stay_reachable', ''), 'off');
    expect(keyed('stay-reachable-sleep'), findsNothing);
  });

  testWidgets('when beside Google Messages, notification settings reach Android and can silence duplicate notifications', (tester) async {
    model.status = beside;
    await show(tester, 'notifications');
    await selectText(tester, 'Open Android settings');
    expect(called('notificationSettings'), hasLength(1));
    await toggle(tester, "Uplink's notifications in place of Google Messages'");
    expect(app.flag('gm_proxy', fallback: true), isFalse);
    await selectText(tester, "Make Google Messages' silent");
    expect(find.byType(RcsSetupScreen), findsOneWidget);
    await popPage(tester);
    await selectText(tester, 'Android alerts');
    expect(find.text('Sound and vibration'), findsOneWidget);
  });

  testWidgets('notification permission, app bubble preferences and Android bubble policy are independent', (tester) async {
    await show(tester, 'android-alerts');
    await selectText(tester, 'Notifications');
    expect(called('requestPermissions'), hasLength(1));
    await selectText(tester, 'Sound and vibration');
    await selectText(tester, "Android's bubble setting");
    expect(called('notificationSettings'), hasLength(1));
    expect(called('bubbleSettings'), hasLength(1));
    final original = app.flag(bubblesKey);
    await toggle(tester, 'Conversation bubbles');
    expect(app.flag(bubblesKey), !original);
    expect(model.status?.bubbles, 'selected');
  });

  testWidgets('the pending encryption row opens its actions and resetting the local key needs confirmation', (tester) async {
    model.e2e = const [
      E2eState(
        address: '+15550100100',
        state: 'offered',
        person: Person(address: '+15550100100', name: 'Robin'),
      ),
    ];
    model.myKey = 'Original';
    await show(tester, 'encryption');
    expect(find.textContaining('waiting for them'), findsOneWidget);
    await selectText(tester, 'Robin');
    expect(find.text('Send the key again'), findsOneWidget);
    await popPage(tester);
    await selectText(tester, 'New key for this phone');
    expect(called('e2eReset'), isEmpty);
    await selectText(tester, 'Make a new key');
    expect(called('e2eReset'), hasLength(1));
    expect(model.myKey, 'Replacement');
    expect(find.text('This phone has a new key'), findsOneWidget);
  });

  testWidgets('a paired computer directs key ownership to the phone', (tester) async {
    Sms.calls = _Computer();
    await show(tester, 'encryption');
    expect(find.text('Your phone holds the key'), findsOneWidget);
    expect(find.text('New key for this phone'), findsNothing);
  });

  testWidgets('ready updates distinguish install permission, installation and automatic checks', (tester) async {
    model.update = const UpdateState(phase: 'ready', current: '1.0', available: '1.1', canInstall: false);
    await show(tester, 'updates');
    expect(updateLine(model.update), contains('Allow Uplink'));
    expect(updateLine(const UpdateState(phase: 'ready', available: '1.1')), contains('downloaded and ready'));
    await selectText(tester, 'Allow installing updates');
    await selectText(tester, 'Update now');
    expect(called('allowInstalls'), hasLength(1));
    expect(called('updateInstall'), hasLength(1));
    await toggle(tester, 'Automatic updates');
    expect(called('setAutoUpdate').single.arguments, {'on': false});
    expect(model.update.auto, isFalse);
  });

  testWidgets('developer settings keep the navigation preference, copy, share, then clear the log', (tester) async {
    app.setFlag('dev_mode', true);
    model.devLines = ['First line', 'Second line'];
    model.devReport = 'Diagnostic report';
    await show(tester, 'developer');
    expect(find.text('First line'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Second line')).dy, lessThan(tester.getTopLeft(find.text('First line')).dy));
    await press(tester, keyed('nav-style-classic'));
    expect(NavStyle.of(app), NavStyle.classic);
    await selectText(tester, 'Copy the report');
    expect(device.copied, ['Diagnostic report']);
    expect(called('shareText'), isEmpty);
    await selectText(tester, 'Share the report');
    expect(called('shareText').single.arguments['text'], 'Diagnostic report');
    await selectText(tester, 'Clear the log');
    expect(called('devLogClear'), hasLength(1));
    expect(model.devLines, isEmpty);
    expect(model.devReport, 'Clean log');
  });

  testWidgets('the version tap leaves an already enabled developer mode alone', (tester) async {
    app.setFlag('dev_mode', true);
    await show(tester, 'about');
    await selectText(tester, 'Version');
    expect(app.flag('dev_mode'), isTrue);
    expect(find.textContaining('Developer mode is already on'), findsOneWidget);
  });
}
