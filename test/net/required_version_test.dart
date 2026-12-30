import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/updates.dart';
import 'package:ghost_messaging/net/required_version.dart';
import 'package:ghost_messaging/desktop/ui/windows_caption.dart';
import 'package:ghost_messaging/site.dart';
import 'package:ghost_messaging/sms.dart' show UpdateState;
import 'package:ghost_messaging/ui/shell/required_version_gate.dart';
import 'package:ghost_messaging/ui/shell/update_banner.dart' show UpdateNotice;
import 'package:ghost_messaging/ui/shell/window_chrome.dart';

import '../support/space_call_harness.dart';

/// The least version let on (lib/net/required_version.dart): what a feed's minVersion makes of this copy, and the
/// cover over the app while it is too old
/// (lib/ui/shell/required_version_gate.dart).
void main() {
  group('RequiredVersion', () {
    test('older than a least version the feed offers: behind', () {
      final v = RequiredVersion(installed: '0.13.35');
      var told = 0;
      v.addListener(() => told++);
      v.heard('0.13.36', offers: '0.13.36');
      expect(v.behind, isTrue);
      expect(v.minimum, '0.13.36');
      expect(told, 1);
      // Heard again the same: nothing said.
      v.heard('0.13.36', offers: '0.13.37');
      expect(told, 1);
      // Taken back from the feed: let on again.
      v.heard(null, offers: '0.13.37');
      expect(v.behind, isFalse);
      expect(told, 2);
    });

    test('at or past it, never behind; parts are numbers, not letters', () {
      final v = RequiredVersion(installed: '0.13.10');
      v.heard('0.13.10', offers: '0.13.10');
      expect(v.behind, isFalse);
      v.heard('0.13.9', offers: '0.13.12');
      expect(v.behind, isFalse);
      v.heard('0.13.11', offers: '0.13.12');
      expect(v.behind, isTrue);
    });

    test('a least version the feed does not offer yet, or one that is not a version, is not taken', () {
      final v = RequiredVersion(installed: '0.13.35');
      v.heard('0.13.36', offers: '0.13.35');
      expect(v.behind, isFalse);
      expect(v.minimum, isNull);
      v.heard('0.13', offers: '0.13.36');
      expect(v.behind, isFalse);
      v.heard('lots', offers: '0.13.36');
      expect(v.behind, isFalse);
      v.heard('0.13.36', offers: null);
      expect(v.behind, isFalse);
    });

    test('a description\'s minVersion is read where it is a version', () {
      final feed = Uri.parse('https://satellite.im/mac.json');
      String said(Object? min) => '{"version":"0.13.36","versionCode":9,"sha256":"${'ab' * 32}","bytes":${2 << 20},"url":"u.zip"${min == null ? '' : ',"minVersion":"$min"'}}';
      expect(MacRelease.parse(said('0.13.36'), feed)!.minVersion, '0.13.36');
      expect(MacRelease.parse(said(null), feed)!.minVersion, isNull);
      expect(MacRelease.parse(said('soon'), feed)!.minVersion, isNull);
    });
  });

  group('RequiredVersionGate', () {
    Future<SpaceHarness> load(WidgetTester tester) async {
      final h = await SpaceHarness.load(tester);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
        return switch (call.method) {
          'update' => <String, Object?>{'phase': 'idle', 'current': '0.13.35'},
          'prefs' => <String, String>{},
          _ => null,
        };
      });
      return h;
    }

    const installed = InstalledMac(version: '0.13.35', build: 400, dir: '/tmp/none');
    Widget app() => const Center(child: Text('The app', key: ValueKey('the-app')));

    testWidgets('the phone asks once, tracks progress and can recover or relaunch without exposing the app', (t) async {
      final h = await load(t);
      final calls = <MethodCall>[];
      final notice = UpdateNotice.instance;
      addTearDown(() => notice.debugSet(const UpdateState()));
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (
        call,
      ) async {
        if (call.method == 'update') return {'phase': 'idle'};
        calls.add(call);
        if (call.method == 'openLink') return true;
        return null;
      });
      final floor = RequiredVersion(installed: '0.13.35')..heard('0.13.36', offers: '0.13.36');
      await h.shoot(
        t,
        RequiredVersionGate(floor: floor, child: app()),
        'required-phone',
        size: SpaceHarness.phone,
      );
      final checks = calls.where((call) => call.method == 'updateCheck');
      expect(checks.single.arguments, {'install': true});
      expect(find.byKey(const ValueKey('the-app')).hitTestable(), findsNothing);
      await t.tap(find.text('Update now'));
      await t.pump();
      expect(checks, hasLength(2));
      notice.debugSet(const UpdateState(phase: 'checking'));
      await t.pump();
      expect(find.text('Update now'), findsNothing);
      notice.debugSet(const UpdateState(phase: 'downloading', progress: .4));
      await t.pump();
      expect(find.text('Downloading the update'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is FractionallySizedBox && w.widthFactor == .4), findsOneWidget);
      notice.debugSet(const UpdateState(phase: 'failed'));
      await t.pump();
      await t.tap(find.text('Download'));
      await t.pump();
      expect(calls.singleWhere((c) => c.method == 'openLink').arguments, {'url': siteUrl});
      await t.tap(find.text('Try again'));
      await t.pump();
      expect(checks, hasLength(3));
      notice.debugSet(const UpdateState(phase: 'ready', canInstall: false));
      await t.pump();
      await t.tap(find.text('Allow installing updates'));
      await t.pump();
      expect(calls.where((c) => c.method == 'allowInstalls'), hasLength(1));
      expect(calls.where((c) => c.method == 'updateInstall'), isEmpty);
      notice.debugSet(const UpdateState(phase: 'ready'));
      await t.pump();
      await t.tap(find.text('Relaunch now'));
      await t.pump();
      expect(calls.where((c) => c.method == 'updateInstall'), hasLength(1));
      notice.debugSet(const UpdateState(phase: 'installing'));
      await t.pump();
      expect(find.text('Relaunch now'), findsNothing);
      expect(find.byKey(const ValueKey('the-app')).hitTestable(), findsNothing);
      expect(checks, hasLength(3));
    });

    testWidgets('the Windows update cover keeps its caption controls', (t) async {
      final h = await load(t);
      final strip = MacChrome.stripEnabled, buttons = MacChrome.windowsButtons;
      addTearDown(() {
        MacChrome.stripEnabled = strip;
        MacChrome.windowsButtons = buttons;
      });
      MacChrome.stripEnabled = MacChrome.windowsButtons = true;
      final floor = RequiredVersion(installed: '0.13.35')..heard('0.13.36', offers: '0.13.36');
      final desk = MacUpdates.standing(installed: installed, phase: MacUpdatePhase.idle);
      await h.shoot(
        t,
        RequiredVersionGate(floor: floor, desk: desk, dragStrip: true, child: app()),
        'required-windows',
        size: SpaceHarness.computer,
      );
      expect(find.byType(WindowsCaptionButtons), findsOneWidget);
      expect(find.byType(WindowsTopEdge), findsOneWidget);
      await t.tap(find.text('Update now'));
      await t.pump();
      expect(find.byKey(const ValueKey('the-app')).hitTestable(), findsNothing);
    });

    testWidgets('a failed installation request keeps a fallback download link visible', (t) async {
      final h = await load(t);
      final notice = UpdateNotice.instance;
      addTearDown(() => notice.debugSet(const UpdateState()));
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (
        call,
      ) async {
        if (call.method == 'update') return {'phase': 'ready'};
        if (call.method == 'updateInstall') throw PlatformException(code: 'unavailable');
        if (call.method == 'openLink') return false;
        return null;
      });
      final floor = RequiredVersion(installed: '0.13.35');
      await h.shoot(
        t,
        RequiredVersionGate(floor: floor, child: app()),
        'required-unavailable',
        size: SpaceHarness.phone,
      );
      floor.heard('0.13.36', offers: '0.13.36');
      await t.pump();
      await t.tap(find.text('Relaunch now'));
      await t.pump();
      expect(find.text('Try again'), findsOneWidget);
      await t.tap(find.text('Download'));
      await t.pump();
      expect(find.textContaining(siteUrl), findsOneWidget);
      expect(find.byKey(const ValueKey('the-app')).hitTestable(), findsNothing);
    });

    testWidgets('let on: the app alone', (tester) async {
      final h = await load(tester);
      addTearDown(tester.view.reset);
      final floor = RequiredVersion(installed: '0.13.35');
      final desk = MacUpdates.standing(installed: installed, phase: MacUpdatePhase.idle);
      await h.shoot(tester, RequiredVersionGate(floor: floor, desk: desk, child: app()), 'required-version-none', size: SpaceHarness.computer);
      expect(find.byKey(const ValueKey('required-version-cover')), findsNothing);
      expect(find.byKey(const ValueKey('the-app')).hitTestable(), findsOneWidget);
    });

    testWidgets('too old: the cover over the app, and Relaunch now once the update is in place', (tester) async {
      final h = await load(tester);
      addTearDown(tester.view.reset);
      final floor = RequiredVersion(installed: '0.13.35')..heard('0.13.36', offers: '0.13.36');
      for (final dark in [false, true]) {
        final desk = MacUpdates.standing(installed: installed, phase: MacUpdatePhase.ready);
        await h.shoot(tester, RequiredVersionGate(floor: floor, desk: desk, child: app()), 'required-version-ready', size: SpaceHarness.computer, dark: dark);
        expect(find.byKey(const ValueKey('required-version-cover')), findsOneWidget);
        expect(find.text('Update Uplink to keep going'), findsOneWidget);
        expect(find.text('Relaunch now'), findsOneWidget);
        expect(find.byKey(const ValueKey('the-app')).hitTestable(), findsNothing);
      }
    });

    testWidgets('too old and the update failed: Try again, and Download for the site', (tester) async {
      final h = await load(tester);
      addTearDown(tester.view.reset);
      final floor = RequiredVersion(installed: '0.13.35')..heard('0.13.36', offers: '0.13.36');
      final desk = MacUpdates.standing(installed: installed, phase: MacUpdatePhase.failed, problem: 'The update could not be reached');
      await h.shoot(tester, RequiredVersionGate(floor: floor, desk: desk, child: app()), 'required-version-failed', size: SpaceHarness.phone);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Download'), findsOneWidget);
      expect(find.text('The update could not be reached'), findsOneWidget);
    });

    testWidgets('the cover goes once the least version is taken back, and the app is as it was', (tester) async {
      final h = await load(tester);
      addTearDown(tester.view.reset);
      final floor = RequiredVersion(installed: '0.13.35')..heard('0.13.36', offers: '0.13.36');
      final desk = MacUpdates.standing(installed: installed, phase: MacUpdatePhase.idle);
      await h.shoot(tester, RequiredVersionGate(floor: floor, desk: desk, child: app()), 'required-version-idle', size: SpaceHarness.computer);
      expect(find.text('Update now'), findsOneWidget);
      floor.heard(null, offers: '0.13.36');
      await tester.pump();
      expect(find.byKey(const ValueKey('required-version-cover')), findsNothing);
      expect(find.byKey(const ValueKey('the-app')).hitTestable(), findsOneWidget);
    });
  });
}
