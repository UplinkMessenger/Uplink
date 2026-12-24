import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/people/add_friend_drawer.dart';
import 'package:ghost_messaging/ui/people/username_friends.dart';

import '../../tool/ci/journey_step.dart';
import 'list_harness.dart';

/// Network callbacks use wall time. Flutter's debounce, animation and toast
/// timers advance on the test clock. Give both a chance to finish each step.
Future<void> waitForUi(WidgetTester tester, String step, bool Function() ready, {Duration within = const Duration(seconds: 35)}) async {
  final timer = Stopwatch()..start();
  while (!ready()) {
    if (timer.elapsed > within) fail('Timed out waiting for $step');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 40));
  }
}

/// Both apps use their own real Buddies instance. Only the account preference
/// normally read from the device is seeded here.
Future<void> requestThroughUi(
  WidgetTester tester, {
  required Buddies a,
  required Buddies b,
  required String from,
  required String to,
  required String address,
  required String receivedAs,
  bool decline = false,
  void Function(JourneyStep)? recordStep,
  TextDirection direction = TextDirection.ltr,
  Size size = const Size(390, 844),
}) async {
  final sheet = await loadSheet(tester);
  Future<Me> profile(String username) async {
    final me = Me.forTest();
    await tester.runAsync(() => me.start(MemoryMeStore()..set('me_username', username), ValueNotifier(0), () => null));
    return me;
  }

  final add = find.byKey(const ValueKey('add-found'));
  await pumpScreen(
    tester,
    sheet,
    AddFriendDrawer(buddies: a, me: await profile(from)),
    AppState(),
    size: size,
    direction: direction,
  );
  await tester.enterText(find.byType(EditableText), '@$address');
  await tester.pump(const Duration(milliseconds: 400));
  await waitForUi(tester, 'lookup of @$address', () => add.hitTestable().evaluate().isNotEmpty);
  recordStep?.call(JourneyStep.sendRequest);
  await tester.tap(add);
  await waitForUi(
    tester,
    'request on both installs',
    () => b.requests.isNotEmpty && a.asked.isNotEmpty && find.text('Friend request sent').evaluate().isNotEmpty,
  );
  expect(a.asked.single.username, address);
  expect(b.requests.single.username, receivedAs);
  expect(add, findsNothing);

  await pumpScreen(
    tester,
    sheet,
    UsernameFriends(buddies: b, me: await profile(to)),
    AppState()..setTheme('dark'),
    size: size,
    direction: direction,
  );
  recordStep?.call(JourneyStep.acceptRequest);
  final row = find.byKey(ValueKey('request-$receivedAs'));
  expect(row, findsOneWidget);
  final action = find.byKey(ValueKey('${decline ? 'decline' : 'accept'}-$receivedAs'));
  expect(action.hitTestable(), findsOneWidget);
  await tester.tap(action);
  await waitForUi(
    tester,
    'decision on both installs',
    () =>
        b.requests.isEmpty &&
        a.asked.isEmpty &&
        row.evaluate().isEmpty &&
        (decline ? a.all.isEmpty && b.all.isEmpty : a.friends.length == 1 && b.friends.length == 1),
  );
  expect(tester.takeException(), isNull);
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}
