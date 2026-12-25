// Which usage events the app records (lib/analytics/analytics.dart): the first frame, page changes, errors, and going
// to the background and back. test/analytics/analytics_transport_test.dart covers how they are sent.
import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/analytics/analytics.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:glacier/glacier.dart' show GlacierPressable;

import '../support/list_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final analytics = Analytics.instance;
  final sent = <Map>[];
  late AppState app;
  final launch = DateTime.utc(2026, 12, 25, 12);
  setUp(() {
    ListPhone([]).install();
    sent.clear();
    app = AppState()..setFlag(Analytics.shareKey, true);
    analytics.useForTest(app);
    analytics.sendWith = (_, body) async {
      final payload = jsonDecode(body) as Map;
      sent.addAll((payload['batch'] as List).cast<Map>());
    };
  });
  tearDown(() {
    analytics.useForTest(AppState());
    analytics.sendWith = null;
  });

  testWidgets('the first frame is timed at the next rendered frame, and errors only carry a type and source location', (tester) async {
    final prior = Analytics.launchedAt;
    Analytics.launchedAt = launch;
    addTearDown(() => Analytics.launchedAt = prior);
    var now = launch;
    analytics.now = () => now;
    analytics.measureFirstFrame();
    expect(sent, isEmpty);
    now = now.add(const Duration(milliseconds: 323));
    await tester.pumpWidget(const SizedBox.expand());
    analytics.failed(
      Exception('Never include my private chat'),
      StackTrace.fromString('#0 open (package:ghost_messaging/ui/settings/settings.dart:212:6)'),
    );
    await analytics.flush();
    final frame = sent.singleWhere((e) => e['event'] == UsageEvent.firstFrame);
    expect(frame['properties']['first_frame_ms'], 323);
    final problem = sent.singleWhere((e) => e['event'] == UsageEvent.appError);
    expect(problem['properties']['at'], 'lib/ui/settings/settings.dart:212');
    expect(problem['properties']['error'], isNotEmpty);
    expect(jsonEncode(sent), isNot(contains('private chat')));
    analytics.useForTest(app);
  });

  testWidgets('restoring an unreadable queue keeps new events, and opting out before flush discards unsent ones', (tester) async {
    app.keep('analytics_queue', '[damaged');
    analytics.begin();
    await analytics.flush();
    expect(sent.map((e) => e['event']), contains(UsageEvent.appOpened));
    sent.clear();
    analytics.capture(UsageEvent.messageSent);
    expect(app.choice('analytics_queue', ''), isNotEmpty);
    app.setFlag(Analytics.shareKey, false);
    await analytics.flush();
    expect(sent, isEmpty);
    expect(app.choice('analytics_queue', ''), isEmpty);
    analytics.useForTest(app);
  });

  testWidgets('navigation observes a replacement without its old route and removes the right entry on teardown', (tester) async {
    final watch = AnalyticsWatch();
    PageRoute<void> route(String title) => PageRouteBuilder(pageBuilder: (_, _, _) => Text(title));
    final base = route('Chats'), detail = route('Thread'), changed = route('Settings');
    expect(watch.top, isNull);
    watch.didPush(base, null);
    watch.didReplace(newRoute: detail);
    expect(watch.top, same(detail));
    watch.didReplace(oldRoute: detail, newRoute: changed);
    expect(watch.top, same(changed));
    watch.didReplace(oldRoute: base);
    expect(watch.top, same(changed));
    watch.didRemove(changed, null);
    expect(watch.top, isNull);
    await tester.pump();
  });

  testWidgets('a background wake stays silent until resumed and repeated background notifications count once', (tester) async {
    final framework = FlutterError.onError;
    final engine = PlatformDispatcher.instance.onError;
    final press = GlacierPressable.onAnyPress;
    try {
      analytics.start(app, appVersion: '1.0.0', opened: false);
      var now = launch;
      analytics.now = () => now;
      void lifecycle(AppLifecycleState state) => tester.binding.handleAppLifecycleStateChanged(state);
      lifecycle(AppLifecycleState.paused);
      await analytics.flush();
      expect(sent, isEmpty);
      lifecycle(AppLifecycleState.resumed);
      lifecycle(AppLifecycleState.inactive);
      now = now.add(const Duration(seconds: 8));
      lifecycle(AppLifecycleState.hidden);
      lifecycle(AppLifecycleState.paused);
      await tester.pump();
      now = now.add(const Duration(seconds: 11));
      lifecycle(AppLifecycleState.resumed);
      await analytics.flush();
      // Launch checks in GitHub Actions must never report usage, even on resume.
      if (!analytics.enabled) {
        expect(sent, isEmpty);
      } else {
        expect(sent.where((e) => e['event'] == UsageEvent.appOpened), hasLength(1));
        expect(sent.where((e) => e['event'] == UsageEvent.appBackgrounded), hasLength(1));
        expect(sent.singleWhere((e) => e['event'] == UsageEvent.appForegrounded)['properties']['away_s'], 11);
      }
    } finally {
      FlutterError.onError = framework;
      PlatformDispatcher.instance.onError = engine;
      GlacierPressable.onAnyPress = press;
      analytics.useForTest(AppState());
    }
  });
}
