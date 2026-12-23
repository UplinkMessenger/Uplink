import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/island_notice.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/sounds.dart';
import 'package:ghost_messaging/ui/add_me.dart';
import 'package:ghost_messaging/ui/call_sign.dart';
import 'package:ghost_messaging/ui/message_banner.dart';
import 'package:ghost_messaging/ui/your_callsign.dart';

import 'support/list_harness.dart';

void main() {
  setUp(() {
    ListPhone([]).install();
  });

  testWidgets('a rename keeps the same score, and muted playback is visual', (tester) async {
    final store = MemoryMeStore()..set('acct_address', 'ACCOUNT-One')..set('me_username', 'maya');
    Account.instance.store = store;
    addTearDown(() => Account.instance = null);
    await tester.runAsync(() => Me.instance.start(store, ValueNotifier(0), () => null));
    addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
    final app = AppState()..setFlag('sounds', false);
    Sounds.instance.start(app);
    addTearDown(() => Sounds.instance.start(AppState()));
    final before = CallSign(myCallsignKey);
    store.set('me_username', 'newname');
    Me.instance.setProfile(displayName: 'Maya Chen');
    expect(myCallsignKey, 'account-one');
    expect(CallSign(myCallsignKey).notes, before.notes);
    await pumpScreen(tester, await loadSheet(tester), const Center(child: YourCallsign()), app);
    final tile = find.byType(YourCallsign);
    expect(tester.widget<YourCallsign>(tile).findable.single.$1, 'Your callsign');
    await tester.tap(tile);
    await settle(tester);
    expect(find.text('Maya Chen'), findsOneWidget);
    expect(find.text('Sounds are off'), findsOneWidget);
    expect(find.textContaining('account-one'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('callsign-done')));
    await settle(tester);
    expect(tile, findsOneWidget);
  });

  testWidgets('covering a reveal prevents autoplay and still allows replay on return', (tester) async {
    final store = MemoryMeStore()..set('me_username', 'sam');
    await tester.runAsync(() => Me.instance.start(store, ValueNotifier(0), () => null));
    addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
    await pumpScreen(tester, await loadSheet(tester), const Center(child: YourCallsign()), AppState());
    final nav = Navigator.of(tester.element(find.byType(YourCallsign)));
    unawaited(showYourCallsign(nav));
    await tester.pump();
    unawaited(nav.push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => const Text('Covered'))));
    await settle(tester);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await settle(tester);
    nav.pop();
    await settle(tester);
    expect(tester.widget<SignMark>(find.byType(SignMark)).still, isTrue);
    await tester.tap(find.byKey(const ValueKey('callsign-replay')));
    await tester.pump();
    expect(tester.widget<SignMark>(find.byType(SignMark)).still, isFalse);
    nav.pop();
    await settle(tester);
  });

  testWidgets('the film can animate changing senders and the QR card independently', (tester) async {
    CallSign.on = true;
    final seen = <String>[];
    SignMark.sounded = (name, _) => seen.add(name);
    addTearDown(() {
      CallSign.on = false;
      SignMark.sounded = null;
      IslandNotices.latest.value = null;
    });
    await pumpScreen(tester, await loadSheet(tester), const MessageBanner(hasIsland: false), AppState());
    for (final who in ['Maya', 'Sam']) {
      IslandNotices.say(1, who, 'Hello', people: [Person(address: '123', name: who)]);
      await settle(tester);
      expect(tester.widget<SignMark>(find.byType(SignMark)).name, who);
    }
    IslandNotices.latest.value = null;
    await settle(tester);
    final context = tester.element(find.byType(MessageBanner));
    showAddMeCode(context, 'sam');
    await settle(tester);
    expect(find.byKey(const ValueKey('add-me-code')), findsOneWidget);
    expect(seen, containsAllInOrder(['Maya', 'Sam', 'sam']));
    expect(CallSign.hertz(5), closeTo(880, .01));
    Navigator.of(context).pop();
    await settle(tester);
  });
}
