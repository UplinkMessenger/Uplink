// The short tune and mark each account has (lib/ui/calls/call_sign.dart): shown once to a returning account, played again on
// the profile (lib/ui/people/your_callsign.dart), and kept through a rename.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/app/island_notice.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/app/sounds.dart';
import 'package:ghost_messaging/ui/inbox/signal_entry.dart' show SignalLink;
import 'package:ghost_messaging/ui/people/add_me.dart';
import 'package:ghost_messaging/ui/calls/call_sign.dart';
import 'package:ghost_messaging/ui/chat/message_banner.dart';
import 'package:ghost_messaging/ui/people/your_callsign.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';

void main() {
  setUp(() {
    ListPhone([]).install();
  });

  testWidgets('the welcome callsign belongs to the account created after the profile opened', (tester) async {
    final store = MemoryMeStore()..set('me_username', 'maya');
    final me = Me.instance;
    Future<void> start(MeStore data) => me.start(data, ValueNotifier(0), () => null);
    await tester.runAsync(() => start(store));
    addTearDown(() => tester.runAsync(() => start(MemoryMeStore())));
    expect(me.callsignOwner, 'maya');
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const SizedBox(key: ValueKey('welcome')), AppState());
    final nav = Navigator.of(tester.element(find.byKey(const ValueKey('welcome'))));
    store.set('acct_address', 'Account-One');
    unawaited(showYourCallsign(nav, welcome: true));
    await settle(tester);
    expect(find.byKey(const ValueKey('callsign-popup')), findsOneWidget);
    expect(me.callsignOwner, 'account-one');
    expect(store.kept['me_callsign_seen_account-one'], 'on');
    expect(store.kept.containsKey('me_callsign_seen_maya'), isFalse);
    nav.pop();
    await settle(tester);
    await tester.runAsync(() => start(store));
    unawaited(showYourCallsign(nav, once: true));
    await settle(tester);
    expect(find.byKey(const ValueKey('callsign-popup')), findsNothing);
  });

  testWidgets('a returning account gets its callsign once across shell restarts', (tester) async {
    final store = MemoryMeStore()..set('acct_address', 'ACCOUNT-One')..set('me_username', 'maya');
    Account.instance.store = store;
    addTearDown(() => Account.instance = null);
    await tester.runAsync(() => Me.instance.start(store, ValueNotifier(0), () => null));
    addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final sheet = await loadSheet(tester);
    final app = AppState();
    final popup = find.byKey(const ValueKey('callsign-popup'));
    Future<void> launch(int n) async {
      await pumpScreen(tester, sheet, AppShell(key: ValueKey(n)), app);
      await settle(tester);
      await settle(tester);
    }
    await launch(1);
    expect(Account.instance.signedIn, isTrue);
    expect(tester.binding.lifecycleState, AppLifecycleState.resumed);
    expect(popup, findsOneWidget);
    expect(Me.instance.hasSeenCallsign('account-one'), isTrue);
    expect(Me.instance.hasSeenCallsign('account-two'), isFalse);
    await tester.tap(find.byKey(const ValueKey('callsign-done')));
    await settle(tester);
    await launch(2);
    expect(popup, findsNothing);
    final nav = Navigator.of(tester.element(find.byType(AppShell)));
    unawaited(showYourCallsign(nav));
    await settle(tester);
    expect(popup, findsOneWidget, reason: 'manual playback still works');
    nav.pop();
    await settle(tester);
  });

  testWidgets('the callsign popup and profile tile follow the current look', (tester) async {
    final store = MemoryMeStore()..set('me_username', 'maya');
    await tester.runAsync(() => Me.instance.start(store, ValueNotifier(0), () => null));
    addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
    final app = AppState()..setLook(Look.orbit);
    final sheet = await loadSheet(tester);
    await tester.runAsync(() => CallSign(myCallsignKey).prepare());
    const screen = Center(child: YourCallsign());
    await pumpScreen(tester, sheet, screen, app);
    final tile = find.byType(YourCallsign);
    await tester.tap(tile);
    await settle(tester);
    final popup = find.byKey(const ValueKey('callsign-popup'));
    for (final look in [Look.orbit, Look.rose]) {
      app.setLook(look);
      await pumpScreen(tester, sheet, screen, app);
      final t = tester.element(tile).tokens;
      expect(t.attrs['theme-preset'], look.name);
      final panel = tester.widget<Container>(find.byKey(const ValueKey('callsign-panel')));
      final decoration = panel.decoration! as BoxDecoration;
      expect(decoration.color, t.color('app-raised'));
      expect(decoration.gradient, isNull);
      for (final surface in [tile, popup]) {
        final mark = tester.widget<SignMark>(find.descendant(of: surface, matching: find.byType(SignMark)));
        expect(mark.colour, t.color('app-accent'));
      }
      final note = find.byKey(const ValueKey('callsign-note-0'));
      await tester.tap(note);
      await tester.pump();
      final pitch = tester.widget<Text>(find.descendant(of: note, matching: find.byType(Text)));
      expect(pitch.style!.color, t.color('app-on-accent'));
    }
    await tester.tap(find.byKey(const ValueKey('callsign-done')));
    await settle(tester);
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
    await Me.instance.setProfile(displayName: 'Maya Chen');
    expect(myCallsignKey, 'account-one');
    expect(CallSign(myCallsignKey).notes, before.notes);
    await pumpScreen(tester, await loadSheet(tester), const Center(child: YourCallsign()), app);
    final tile = find.byType(YourCallsign);
    expect(tester.widget<YourCallsign>(tile).findable.single.$1, 'Your callsign');
    await tester.tap(tile);
    await settle(tester);
    expect(tile, findsOneWidget, reason: 'the underlying screen stays visible');
    expect(Me.instance.hasSeenCallsign('account-one'), isTrue);
    expect(find.text('Maya Chen'), findsOneWidget);
    expect(find.text('Sounds are off'), findsOneWidget);
    expect(find.textContaining('account-one'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('callsign-done')));
    await settle(tester);
    expect(tile, findsOneWidget);
    await tester.tap(tile);
    await settle(tester);
    await tester.tapAt(const Offset(5, 5));
    await settle(tester);
    expect(find.byKey(const ValueKey('callsign-popup')), findsNothing);
    expect(tile, findsOneWidget);
  });

  testWidgets('regenerate callsign changes the pitches, updates the profile, and allows undo', (tester) async {
    final store = MemoryMeStore()..set('me_username', 'maya');
    await tester.runAsync(() => Me.instance.start(store, ValueNotifier(0), () => null));
    addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
    await pumpScreen(tester, await loadSheet(tester), const Center(child: YourCallsign()), AppState());
    final tile = find.byType(YourCallsign);
    final original = myCallsignKey;
    final popup = find.byWidgetPredicate((w) => w is SignMark && w.showTracks);
    Future<void> press(Finder button) async {
      await tester.ensureVisible(button);
      await tester.tap(button);
      await settle(tester);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await settle(tester);
    }
    await press(tile);
    for (var i = 0; i < 4; i++) {
      final key = find.byKey(ValueKey('callsign-note-$i'));
      expect(find.descendant(of: key, matching: find.text(CallSign.pitchNames[CallSign(original).notes[i].step])), findsOneWidget);
      await tester.ensureVisible(key);
      await tester.tap(key);
      await tester.pump();
      expect(tester.widget<SignMark>(popup).solo, i);
    }
    await press(find.byKey(const ValueKey('callsign-regenerate')));
    final changed = myCallsignKey;
    expect(CallSign(changed).notes.map((n) => n.step), isNot(orderedEquals(CallSign(original).notes.map((n) => n.step))));
    expect(tester.widget<SignMark>(popup).name, changed);
    expect(Me.instance.callsignKey('another'), 'another');
    final undo = find.byKey(const ValueKey('callsign-undo'));
    expect(tester.widget<SignalLink>(undo).onPressed, isNotNull, reason: 'cached audio must not beat the profile write');
    await press(undo);
    expect(myCallsignKey, original);
    expect(tester.widget<SignMark>(popup).name, original);
    expect(undo, findsNothing);
    await press(find.byKey(const ValueKey('callsign-regenerate')));
    final kept = myCallsignKey;
    await press(find.byKey(const ValueKey('callsign-done')));
    expect(tester.widget<SignMark>(find.byType(SignMark)).name, kept);
    await tester.runAsync(() => Me.instance.start(store, ValueNotifier(0), () => null));
    expect(myCallsignKey, kept);
    await press(tile);
    expect(tester.widget<SignMark>(popup).name, kept);
    final remote = kept == 'orbit-42' ? 'orbit-43' : 'orbit-42';
    expect(await Me.instance.takeOwn('callsign', Me.instance.ownAt('callsign') + 1, {'key': remote}), isTrue);
    await settle(tester);
    expect(tester.widget<SignMark>(popup).name, remote);
    expect(find.byKey(const ValueKey('callsign-undo')), findsNothing);
    await press(find.byKey(const ValueKey('callsign-done')));
    expect(tester.widget<SignMark>(find.byType(SignMark)).name, remote);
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
    final popup = find.byWidgetPredicate((w) => w is SignMark && w.showTracks);
    expect(tester.widget<SignMark>(popup).still, isTrue);
    await tester.tap(find.byKey(const ValueKey('callsign-replay')));
    await tester.pump();
    expect(tester.widget<SignMark>(popup).still, isFalse);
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
