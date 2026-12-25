// The page of blocked people (lib/ui/people/blocking.dart): the phone's list, Uplink's own and each network's, and unblocking
// from each. test/ui/people/blocking_test.dart covers blocking on Telegram and Signal themselves.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/people/blocking.dart';

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/list_harness.dart';
import '../../support/profile_actions.dart';

class _Directory extends ProfileFriends {
  final actionsMade = <(String, String, String)>[];
  bool deny = false;
  @override
  Future<void> block(String id, {String username = '', String key = ''}) async {
    actionsMade.add((id, username, key));
    if (deny) throw StateError('Block declined');
    all = [...all, Buddy(id: id, username: username, key: key, state: 'blocked')];
    notifyListeners();
  }

  @override
  Future<void> unblock(Buddy b) async {
    actionsMade.add((b.id, b.username, b.key));
    if (deny) throw StateError('Unblock declined');
    all = [...all]..remove(b);
    notifyListeners();
  }
}

class _Network extends FakeNetwork {
  _Network() : super('telegram', 'Telegram', const [], {});
  @override
  bool get canBlock => true;
  int refreshes = 0;
  final blocked = <(String, bool)>[];
  bool listed = true;
  @override
  List<({String id, String name})> get blockedPeople => [if (listed) (id: 'person', name: 'Remy')];
  @override
  Future<void> refreshBlocked() async => refreshes++;
  @override
  Future<void> block(String chatId, {required String name, bool on = true}) async {
    blocked.add((chatId, on));
    listed = on;
    notifyListeners();
  }
}

void main() {
  late _Directory people;
  late _Network network;
  final numbers = <Map<String, String>>[];
  final phoneChanges = <Map>[];
  Completer<void>? waiting;
  bool refused = false;
  const buddy = Buddy(username: 'lena', id: 'local-lena', key: 'lena-key', state: 'blocked');
  setUp(() {
    numbers.clear();
    phoneChanges.clear();
    waiting = null;
    refused = false;
    people = _Directory();
    network = _Network();
    Buddies.instance = people;
    Inbox.instance = Inbox.of([network]);
    addTearDown(() {
      Buddies.instance = null;
      Inbox.instance = null;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async {
        switch (call.method) {
          case 'blockedNumbers':
            await waiting?.future;
            if (refused) throw PlatformException(code: 'permission');
            return numbers;
          case 'setBlocked':
            phoneChanges.add(call.arguments as Map);
            numbers.removeWhere((m) => m['address'] == call.arguments['address']);
        }
        return null;
      },
    );
  });
  Future<void> open(WidgetTester t) async {
    const page = BlockedScreen();
    expect(page.usagePage, 'contacts/blocked');
    await pumpScreen(t, await loadSheet(t), page, AppState(), size: const Size(600, 1250));
  }

  Future<void> tap(WidgetTester t, String text) async {
    final item = find.text(text);
    await t.ensureVisible(item);
    await t.pump();
    await t.tap(item);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('The empty state waits for the phone and refreshes every connected block list', (t) async {
    network.listed = false;
    final release = waiting = Completer<void>();
    await open(t);
    expect(find.text('No one is blocked'), findsNothing);
    expect(network.refreshes, 1);
    release.complete();
    await settle(t);
    expect(find.text('No one is blocked'), findsOneWidget);
    await close(t);
  });
  testWidgets('A phone lookup failure leaves connected account controls available', (t) async {
    refused = true;
    await open(t);
    expect(find.text("The phone's list couldn't be read."), findsOneWidget);
    expect(find.text('Remy'), findsOneWidget);
    refused = false;
    await tap(t, 'Remy');
    await tap(t, 'Unblock');
    expect(network.blocked, [('person', false)]);
    expect(network.refreshes, 2);
    expect(find.text("The phone's list couldn't be read."), findsNothing);
    expect(find.text('No one is blocked'), findsOneWidget);
    await close(t);
  });
  testWidgets('The phone confirmation targets its own number and refreshes only after consent', (t) async {
    numbers.add({'address': '+15550100199', 'name': 'Robin'});
    await open(t);
    await tap(t, 'Robin');
    expect(find.textContaining('Unblock Robin?'), findsOneWidget);
    expect(phoneChanges, isEmpty);
    await tap(t, 'Unblock');
    expect(phoneChanges, [
      {'address': '+15550100199', 'blocked': false},
    ]);
    expect(network.blocked, isEmpty);
    expect(find.text('Robin'), findsNothing);
    expect(find.text('Remy'), findsOneWidget);
    await close(t);
  });
  testWidgets('A standalone account without networks explains Uplink blocks only', (t) async {
    final initial = Sms.standalone;
    addTearDown(() => Sms.standalone = initial);
    Sms.standalone = true;
    Inbox.instance = Inbox.of([]);
    await open(t);
    expect(find.textContaining("Uplink people you've blocked"), findsOneWidget);
    expect(find.text('No one is blocked'), findsOneWidget);
    expect(network.refreshes, 0);
    await close(t);
  });
  for (final deny in [true, false]) {
    testWidgets('Uplink unblock waits for confirmation and retains unsuccessful blocks (deny $deny)', (t) async {
      people.all = [buddy];
      people.deny = deny;
      await open(t);
      await tap(t, '@lena');
      expect(people.actionsMade, isEmpty);
      expect(find.textContaining('Unblock @lena?'), findsOneWidget);
      await tap(t, 'Unblock');
      expect(people.actionsMade, [(buddy.id, buddy.username, buddy.key)]);
      expect(find.text('@lena'), deny ? findsOneWidget : findsNothing);
      expect(find.textContaining(deny ? "Couldn't unblock" : "Unblocked"), findsOneWidget);
      expect(network.blocked, isEmpty);
      await close(t);
    });
    testWidgets('Uplink block reports refusal and never marks a failed attempt blocked (deny $deny)', (t) async {
      people.deny = deny;
      await open(t);
      askBlockGhost(t.element(find.byType(BlockedList)), id: buddy.id, username: buddy.username, key: buddy.key);
      await settle(t);
      expect(people.actionsMade, isEmpty);
      expect(find.textContaining('Block @lena?'), findsOneWidget);
      await tap(t, 'Block');
      expect(people.actionsMade, [(buddy.id, buddy.username, buddy.key)]);
      expect(people.blocked.length, deny ? 0 : 1);
      if (deny) {
        expect(find.textContaining('Block declined'), findsOneWidget);
      } else {
        expect(find.text('@lena'), findsOneWidget);
      }
      expect(network.blocked, isEmpty);
      expect(phoneChanges, isEmpty);
      await close(t);
    });
  }
}
