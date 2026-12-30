import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/people/free_username.dart';
import 'package:ghost_messaging/ui/people/premium_username_badge.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../support/list_harness.dart';

void main() {
  final me = Me.instance;
  Future<MemoryMeStore> start() async {
    ListPhone([]).install();
    final store = MemoryMeStore()
      ..set('acct_address', 'example-a')
      ..set('me_username', 'holder');
    await me.start(store, ValueNotifier(0), () => null);
    addTearDown(() => me.asking = null);
    return store;
  }

  testWidgets('the directory chooses the digits. Legacy identity and trusted rights are never overwritten', (tester) async {
    await start();
    final actions = <String>[];
    me.asking = (what) async {
      if (what['dir'] != 'tagged') return {};
      final op = what['op'] as String;
      actions.add(op);
      if (op == 'mine') return {...what, 'ok': false, 'err': 'none'};
      expect(what['name'], 'maya');
      return {...what, 'ok': true, 'name': 'maya#0003'};
    };
    await pumpScreen(tester, await loadSheet(tester), const FreeUsernamePage(initial: 'Maya'), AppState());
    await settle(tester);
    expect(actions, ['mine']);
    await tester.tap(find.text('Save free username'));
    await settle(tester);
    expect(find.text('@maya#0003'), findsOneWidget);
    expect(actions, ['mine', 'claim']);
    expect(me.freeUsername, 'maya#0003');
    expect(originalShownUsername(me), 'maya#0003');
    expect(me.username, 'holder');
  });

  testWidgets('a failed directory lookup keeps the suggestion and a rejected claim can be edited', (tester) async {
    await start();
    final attempts = <String>[];
    me.asking = (request) async {
      if (request['dir'] != 'tagged') return {};
      if (request['op'] == 'mine') throw MeError('Offline');
      attempts.add(request['name'] as String);
      return {...request, 'ok': false, 'err': 'busy'};
    };
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Builder(builder: (context) => freeUsernameSection(context, initial: 'Maya', disabled: false)),
      AppState(),
    );
    await tester.tap(find.byKey(const ValueKey('open-free-username')));
    await settle(tester);
    expect(find.textContaining('Couldn’t reach the username directory'), findsOneWidget);
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'maya');
    await tester.tap(find.text('Save free username'));
    await settle(tester);
    expect(attempts, ['maya']);
    expect(find.textContaining('Couldn’t assign this name'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'other');
    await settle(tester);
    expect(find.textContaining('Couldn’t assign this name'), findsNothing);
    expect(me.freeUsername, isNull);
    expect(me.username, 'holder');
  });

  test('invalid or protected spelling and a mismatched response cannot grant any name', () async {
    await start();
    var calls = 0;
    me.asking = (frame) async {
      if (frame['dir'] != 'tagged') return {};
      calls++;
      return {...frame, 'ok': true, 'name': 'other#0111'};
    };
    for (final invalid in ['matt', 'admin', 'maya#1234', 'maya#001', '@maya@foreign']) {
      expect(await me.freeName(claim: invalid), isNull);
    }
    expect(calls, 0);
    expect(await me.freeName(claim: 'maya'), isNull);
    expect(calls, 1);
    expect(me.freeUsername, isNull);
    expect(core.directoryRequest('maya#0000', 'lookup'), isNull);
  });

  test('a delayed answer never names a different account', () async {
    final store = await start();
    final pending = Completer<Map<String, dynamic>>();
    me.asking = (frame) async => frame['dir'] == 'tagged' ? pending.future : <String, dynamic>{};
    final next = me.freeName(claim: 'maya');
    store.set('acct_address', 'example-b');
    pending.complete({'dir': 'tagged', 'op': 'claim', 'ok': true, 'name': 'maya#0012'});
    expect(await next, isNull);
    expect(me.freeUsername, isNull);
  });
}
