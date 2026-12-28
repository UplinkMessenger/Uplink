// The add-friend drawer (lib/ui/people/add_friend_drawer.dart) when something goes wrong: a taken username, a directory that
// can't be reached, a payment refused. Nobody is charged twice, and no request is said to be delivered when it wasn't.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/stardust/pay_to_dm.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/ui/people/add_friend_drawer.dart';
import 'package:ghost_messaging/ui/people/referral_page.dart';

import '../../support/stardust_relay.dart' show noStardustRelay;
import '../../support/list_harness.dart';
import '../../support/profile_actions.dart';

class _Peer extends Fake implements SmsCalls {}

class _Lookup extends ProfileFriends {
  @override
  bool unreached(Buddy b) => b.username == 'distant';
  @override
  String? unreachedWhy(Buddy b) => unreached(b) ? 'the destination is offline' : null;

  final looked = <String>[];
  final receipts = <String?>[];
  bool ready = true;
  Completer<BuddyLookup>? pendingLookup;
  @override
  Future<BuddyLookup> lookup(String username) async {
    looked.add(username);
    if (username.contains('@') && !username.endsWith('@local.test')) return BuddyLookup.elsewhere;
    if (username == 'missing') return BuddyLookup.nobody;
    if (username == 'failure') throw StateError('directory unavailable');
    if (pendingLookup != null) return pendingLookup!.future;
    return BuddyLookup.someone;
  }

  @override
  String? foundIdOf(String username) => 'peer-$username';
  @override
  Future<Buddy> add(String username, {String? keyPrefix, String? pay}) async {
    if (!ready) throw StateError('try again');
    receipts.add(pay);
    return super.add(username, keyPrefix: keyPrefix, pay: pay);
  }
}

class _Prices extends PayToDm {
  final asked = <String>[];
  @override
  Future<int> priceOf(String id) async {
    asked.add(id);
    return id == 'peer-alice' ? 12 : 0;
  }
}

class _Spends extends StardustV2 {
  _Spends() : super(api: noStardustRelay);
  final paid = <({String to, int amount, String token})>[];
  Object? reject;
  Completer<StardustSpent>? pending;
  @override
  bool get on => true;
  @override
  Future<StardustSpent> payToReach(String to, int n, String id) async {
    paid.add((to: to, amount: n, token: id));
    if (reject case final problem?) throw problem;
    if (pending != null) return pending!.future;
    return const StardustSpent(done: true);
  }
}

void main() {
  final original = StardustV2.instance;
  late _Lookup friends;
  late _Spends spend;
  late _Prices prices;
  late Me me;
  late List<(String, String)> claims;
  Completer<Map<String, dynamic>>? pendingClaim;
  setUp(() {
    ListPhone(const []).install();
    friends = _Lookup();
    spend = _Spends();
    prices = _Prices();
    StardustV2.instance = spend;
    claims = [];
    pendingClaim = null;
  });
  tearDown(() => StardustV2.instance = original);
  Finder key(String id) => find.byKey(ValueKey(id));
  Future<void> open(WidgetTester t, {bool named = true}) async {
    me = Me.forTest();
    final store = MemoryMeStore();
    if (named) store.set('me_username', 'matt');
    // The profile feed and the widget must see the same queue of directory replies.
    await me.start(store, ValueNotifier(0), () => null);
    Future<Map<String, dynamic>> claim(Map<String, Object?> request) async {
      final name = request['name']! as String;
      claims.add((request['dir']! as String, name));
      if (name == 'taken') return {'ok': false, 'err': 'taken'};
      if (pendingClaim != null) return pendingClaim!.future;
      return {'ok': true};
    }

    if (!named && !Sms.followsPhone) {
      // The greeting reads our existing name first. Only actual claims count as submissions.
      await greetProfile(claim, profile: me);
    } else {
      me.asking = claim;
    }
    final drawer = AddFriendDrawer(buddies: friends, me: me, pay: prices);
    expect(drawer.usagePage, 'drawer/add-friend');
    await pumpScreen(t, await loadSheet(t), drawer, AppState());
  }

  Future<void> enter(WidgetTester t, String value) async {
    await t.enterText(find.byType(EditableText), value);
    await t.pump(const Duration(milliseconds: 400));
    await settle(t);
  }

  Future<void> tap(WidgetTester t, String id) async {
    await t.tap(key(id));
    await settle(t);
  }

  Future<void> submit(WidgetTester t) async {
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 8));
  }

  testWidgets('A taken username can be corrected before moving to the search field', (t) async {
    await open(t, named: false);
    await enter(t, 'taken');
    await submit(t);
    expect(find.text('@taken is taken.'), findsOneWidget);
    await enter(t, '@Robin');
    await tap(t, 'claim-username');
    expect(claims, [('claim', 'taken'), ('claim', 'robin')]);
    expect(me.username, 'robin');
    expect(key('find-friend'), findsOneWidget);
    expect(t.widget<EditableText>(find.byType(EditableText)).controller.text, isEmpty);
    await close(t);
  });

  testWidgets('Keyboard submit respects the disabled Save button when following a phone', (t) async {
    final originalCalls = Sms.calls;
    addTearDown(() => Sms.calls = originalCalls);
    Sms.calls = _Peer();
    expect(Sms.followsPhone, isTrue);
    await open(t, named: false);
    await enter(t, 'alex');
    await submit(t);
    expect(claims, isEmpty);
    expect(key('choose-username'), findsOneWidget);
    await close(t);
  });

  testWidgets('Repeated keyboard submissions cannot claim twice while Save is pending', (t) async {
    pendingClaim = Completer<Map<String, dynamic>>();
    await open(t, named: false);
    await enter(t, 'alex');
    await submit(t);
    expect(find.text('Saving…'), findsOneWidget);
    await t.showKeyboard(find.byType(EditableText));
    await submit(t);
    expect(claims, [('claim', 'alex')]);
    pendingClaim!.complete({'ok': true});
    await settle(t);
    expect(me.username, 'alex');
    await close(t);
  });

  testWidgets('a locally resolved qualified name identifies the relay before requesting', (t) async {
    await open(t);
    await enter(t, 'robin@local.test');
    expect(find.text('On local.test'), findsOneWidget);
    expect(key('add-found'), findsOneWidget);
    expect(friends.calls, isEmpty);
    await close(t);
  });

  testWidgets('Editing the address immediately hides the old recipient and price before debounce', (t) async {
    await open(t);
    await enter(t, 'alice');
    expect(key('pay-to-reach'), findsOneWidget);
    await t.enterText(find.byType(EditableText), 'robin');
    await t.pump();
    expect(key('pay-to-reach'), findsNothing);
    expect(key('add-found'), findsNothing);
    await t.pump(const Duration(milliseconds: 360));
    await settle(t);
    expect(prices.asked, ['peer-alice', 'peer-robin']);
    await tap(t, 'add-found');
    expect(friends.calls, ['ask robin']);
    expect(spend.paid, isEmpty);
    await close(t);
  });

  testWidgets('An invalid address cancels an older lookup before asking for a price', (t) async {
    friends.pendingLookup = Completer<BuddyLookup>();
    await open(t);
    await enter(t, 'alice');
    expect(friends.looked, ['alice']);
    await enter(t, '#');
    friends.pendingLookup!.complete(BuddyLookup.someone);
    await settle(t);
    expect(prices.asked, isEmpty);
    expect(key('add-found'), findsNothing);
    expect(find.text('On Uplink'), findsNothing);
    await close(t);
  });

  testWidgets('An unavailable directory ends the loading state and a new search clears the error', (t) async {
    await open(t);
    await enter(t, 'failure');
    expect(find.textContaining('directory unavailable'), findsOneWidget);
    expect(find.text('Add'), findsNothing);
    await enter(t, 'missing');
    expect(find.textContaining('directory unavailable'), findsNothing);
    expect(find.text('Nobody has this username'), findsOneWidget);
    await close(t);
  });

  testWidgets('Another relay is contacted only on Add, and its accepted request has no price lookup', (t) async {
    await open(t);
    const address = 'robin@relay.example';
    await enter(t, address);
    expect(friends.calls, isEmpty);
    expect(prices.asked, isEmpty);
    await tap(t, 'add-found');
    expect(friends.calls, ['ask $address']);
    expect(find.text('Friend request sent'), findsOneWidget);
    expect(find.text('Friend request queued'), findsNothing);
    expect(key('add-found'), findsNothing);
    await close(t);
  });

  testWidgets('A remote request queued for retry does not claim successful delivery', (t) async {
    await open(t);
    await enter(t, 'distant');
    await tap(t, 'add-found');
    expect(friends.calls, ['ask distant']);
    expect(find.textContaining('the destination is offline'), findsOneWidget);
    expect(find.textContaining('sent again by itself for two weeks'), findsOneWidget);
    expect(find.text('Friend request queued'), findsOneWidget);
    expect(find.textContaining('Friend request sent'), findsNothing);
    await close(t);
  });

  testWidgets('The paid request carries the exact local receipt once to the selected username', (t) async {
    await open(t);
    await enter(t, '@Alice');
    expect(t.widget<Text>(key('pay-to-reach-hint')).data, contains('alice asks 12 stardust'));
    expect(find.text('Pay 12'), findsOneWidget);
    await tap(t, 'pay-to-reach');
    final receipt = spend.paid.single;
    expect(receipt.to, 'peer-alice');
    expect(receipt.amount, 12);
    expect(receipt.token, isNotEmpty);
    expect(friends.receipts, [receipt.token]);
    expect(friends.calls, ['ask alice']);
    expect(key('pay-to-reach'), findsNothing);
    await close(t);
  });

  for (final failure in [const StardustSpendError('declined', 'Not enough stardust'), StateError('payment offline')]) {
    testWidgets('A failed payment leaves Add available without sending a paid request ($failure)', (t) async {
      spend.reject = failure;
      await open(t);
      await enter(t, 'alice');
      await tap(t, 'pay-to-reach');
      expect(find.textContaining(failure.toString()), findsOneWidget);
      expect(friends.calls, isEmpty);
      expect(find.text('Pay 12'), findsOneWidget);
      await tap(t, 'add-found');
      expect(friends.receipts.single, isEmpty);
      expect(spend.paid, hasLength(1));
      await close(t);
    });
  }
  testWidgets('A resumed request keeps the receipt for the selected friend and price', (t) async {
    await open(t);
    await enter(t, 'alice');
    spend.reject = const StardustSpendError('unreachable', 'Try again');
    await tap(t, 'pay-to-reach');
    final first = spend.paid.single;
    expect(first.token, hasLength(32));
    expect(friends.receipts, isEmpty);
    await close(t);

    await open(t);
    await enter(t, '@Alice');
    spend.reject = null;
    await tap(t, 'pay-to-reach');
    expect(spend.paid, [first, first]);
    expect(friends.receipts, [first.token]);
    expect(friends.calls, ['ask alice']);
    await close(t);
  });

  testWidgets('A paid request resumes after reopening the drawer', (t) async {
    await open(t);
    await enter(t, 'alice');
    spend.reject = const StardustSpendError('unreachable', 'Try again');
    await tap(t, 'pay-to-reach');
    final receipt = spend.paid.single.token;
    await close(t);
    for (final code in ['paused', 'no_wallet', 'id_used']) {
      await open(t);
      await enter(t, 'alice');
      spend.reject = StardustSpendError(code, 'Try again');
      await tap(t, 'pay-to-reach');
      expect(spend.paid.last.token, receipt);
      expect(friends.receipts, code == 'id_used' ? [receipt] : isEmpty);
      await close(t);
    }
    expect(friends.calls, ['ask alice']);
  });

  testWidgets('A receipt stays with the request until the friend is saved', (t) async {
    await open(t);
    await enter(t, 'alice');
    friends.ready = false;
    await tap(t, 'pay-to-reach');
    final receipt = spend.paid.single.token;
    expect(friends.receipts, isEmpty);
    await close(t);
    await open(t);
    await enter(t, 'alice');
    friends.ready = true;
    spend.reject = const StardustSpendError('id_used', 'Already accepted');
    await tap(t, 'pay-to-reach');
    expect(spend.paid.last.token, receipt);
    expect(friends.receipts, [receipt]);
    expect(friends.calls, ['ask alice']);
    await close(t);
  });

  testWidgets('An accepted payment still delivers the original request after closing the drawer', (t) async {
    spend.pending = Completer<StardustSpent>();
    await open(t);
    await enter(t, 'alice');
    await tap(t, 'pay-to-reach');
    expect(find.text('Paying…'), findsOneWidget);
    await close(t);
    spend.pending!.complete(const StardustSpent(done: true));
    await settle(t);
    expect(friends.calls, ['ask alice']);
    expect(friends.receipts, [spend.paid.single.token]);
    expect(t.takeException(), isNull);
  });
  testWidgets('Opening an invite pass replaces the friend drawer without losing the underlying screen', (t) async {
    final account = Me.instance;
    await account.start(MemoryMeStore()..set('me_username', 'matt'), ValueNotifier(0), () => null);
    account.asking = (_) async => {
      'dir': 'referral',
      'needPhone': true,
      'canClaim': false,
      'friends': const [],
      'earned': 0,
      'locked': 0,
      'amounts': const {},
    };
    addTearDown(() {
      account.asking = null;
      return t.runAsync(() => account.start(MemoryMeStore(), ValueNotifier(0), () => null));
    });
    await pumpScreen(
      t,
      await loadSheet(t),
      Builder(
        builder: (context) => GestureDetector(
          onTap: () => showAddFriendDrawer(context, buddies: friends),
          child: const Text('People'),
        ),
      ),
      AppState(),
    );
    await t.tap(find.text('People'));
    await settle(t);
    final pass = find.textContaining('Invite friends and earn').first;
    await t.ensureVisible(pass);
    await t.pump();
    expect(pass.hitTestable(), findsOneWidget);
    await t.tap(pass);
    await settle(t);
    expect(find.byType(ReferralPage), findsOneWidget);
    expect(find.byType(AddFriendDrawer), findsNothing);
    Navigator.of(t.element(find.byType(ReferralPage))).pop();
    await settle(t);
    expect(find.text('People'), findsOneWidget);
    await close(t);
  });
}
