// Short helpers for tests of settings pages: draw one, press, go back, and check the page name usage tracking would
// see. Many tests outside Settings use press and keyed too.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/analytics/analytics.dart';
import 'package:ghost_messaging/app_state.dart';

import 'list_harness.dart';

Finder keyed(String key) => find.byKey(ValueKey(key));

/// Check what usage tracking would see without starting analytics. A route
/// name must identify the page without including names, numbers, or keys.
void expectPage(WidgetTester tester, Type widget, String page) {
  final context = tester.element(find.byType(widget));
  expect(Analytics.pageOf(ModalRoute.of(context)!), page);
}

Future<void> press(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pump();
  await tester.tap(target);
  await settle(tester);
}

Future<void> selectText(WidgetTester tester, String label) => press(tester, find.text(label).last);

Future<void> drawSettings(
  WidgetTester tester,
  Widget page, {
  AppState? app,
  bool desktop = false,
  Size size = const Size(560, 1250),
}) async {
  await pumpScreen(tester, await loadSheet(tester), page, app ?? AppState(), size: size, platform: desktop ? 'desktop' : 'mobile');
}

Future<void> popPage(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await settle(tester);
}
