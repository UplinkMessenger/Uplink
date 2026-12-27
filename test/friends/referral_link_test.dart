// An invite link from the web page to a new account: read once after the download, filled in at signup, and claimed
// only when the username is really made. Someone who already has an account sees the pass first.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/pending_link.dart';
import 'package:ghost_messaging/desktop/links.dart';
import 'package:ghost_messaging/friends/add_link.dart';
import 'package:ghost_messaging/friends/pending_add_link.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/sms.dart' show Sms;
import 'package:ghost_messaging/standalone/welcome.dart';
import 'package:ghost_messaging/ui/account/account_screens.dart' show minPassword;
import 'package:ghost_messaging/ui/people/add_me.dart';
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/people/referral_page.dart';
import 'package:ghost_messaging/ui/wallet/stardust_pass.dart';
import 'package:ghost_messaging/web/browser.dart';
import 'package:ghost_relay/accounts.dart';
import 'package:ghost_relay/handles.dart';
import 'package:ghost_relay/referrals.dart';
import 'package:ghost_relay/stardust_locks.dart';

import '../account/account_flow_test.dart' show Device;
import '../support/list_harness.dart';
import '../support/space_call_harness.dart';

class _PendingSignup extends Fake implements Account {
  final created = Completer<bool>();
  var attempts = 0;

  @override
  bool get signedIn => false;

  @override
  AccountDraft draft() => const AccountDraft([], 'new-device');

  @override
  Future<bool> createWithoutPassword(AccountDraft draft) {
    attempts++;
    return created.future;
  }
}

// Core replies arrive on a real port, outside the widget tester's clock.
Future<void> _until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 500 && !ready(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(ready(), isTrue);
}

void main() {
  const key = '0123456789abcdef0123456789abcdef';
  const code = 'K7PQ2MXR';
  const link = 'https://uplinkmessenger.com/add/maya?ref=$code#$key';
  const opened = 'ghostmsg://add/maya?ref=$code#$key';
  const circle = 'https://uplinkmessenger.com/join/#c.0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef.TmlnaHQgT3dscw';
  var reads = 0;
  String? clip;
  final prefs = <String, String>{};
  setUp(() {
    prefs.clear();
    reads = 0;
    clip = null;
    PendingCircleLink.readPrefs = () async => {...prefs};
    PendingCircleLink.writePref = (k, v) async => prefs[k] = v;
    PendingCircleLink.readClipboard = () async {
      reads++;
      return clip;
    };
  });
  tearDown(() {
    PendingAddLink.take();
    Me.instance.asking = null;
  });

  test('a pass survives the public URL, app scheme and web fragment with the identity pin', () {
    expect(referralLink('maya', code, id: key), link);
    final web = MemoryBrowser(address: Uri.parse('https://satellite.im/app/#invite=${Uri.encodeComponent(link)}'));
    for (final url in [link, opened, web.takeInvite()!]) {
      expect(addLinkReferral(url), code);
      expect(addLinkKey(url), key);
      expect(addLinkUsername(url), 'maya');
    }
    expect(web.takeInvite(), isNull);
    expect(web.address.hasFragment, isFalse);
    expect(addLinkReferral('https://gogho.st/add/maya?ref=k7pq2mxr'), code);
    expect(addLinkRelay('$link@relay.example.com:8443'), 'relay.example.com:8443');
    expect(PendingAddLink.localCode('$link@relay.example.com:8443'), isNull);
  });

  test('only a valid invite can prefill a referral', () {
    for (final invalid in [
      'https://other.example/add/maya?ref=$code',
      'http://uplinkmessenger.com/add/maya?ref=$code',
      'https://other.example/?next=$link',
      'x$opened',
      'ghostmsg://add/..a?ref=$code',
      'ghostmsg://add/maya#?ref=$code',
      'ghostmsg://add/maya?ref=$code&ref=ABCD2345',
      'ghostmsg://add/maya?ref=%ff',
      'ghostmsg://add/maya?ref=ABCD0011',
      'ghostmsg://add/maya?ref=K7PQ2MXRX',
      'ghostmsg://add/maya?ref=$code#bad',
      '$link@localhost',
      code,
      null,
    ]) {
      expect(addLinkReferral(invalid), isNull, reason: invalid);
    }
    expect(inviteFromFragment('invite=%'), isNull);
    expect(inviteFromFragment('signed-out'), isNull);
  });

  test('download is read once, survives interrupted setup, then clears', () async {
    clip = link;
    await PendingAddLink.prepare(fresh: true);
    expect(PendingAddLink.link.value, link);
    PendingAddLink.link.value = null;
    clip = null;
    await PendingAddLink.prepare(fresh: true);
    expect(DeskLinks.takeHeldAdd(), link);
    expect(await PendingCircleLink.take(fresh: true), isNull);
    await PendingAddLink.prepare(fresh: false);
    expect(DeskLinks.takeHeldAdd(), isNull);
    expect(reads, 1);
  });

  test('an explicit link wins, and circle links still reach the shell once', () async {
    clip = circle;
    await DeskLinks.opened(opened);
    await PendingAddLink.prepare(fresh: true);
    expect(DeskLinks.takeHeldAdd(), opened);
    expect(await PendingCircleLink.take(fresh: true), isNull);
    expect(reads, 0);

    prefs.clear();
    await PendingAddLink.prepare(fresh: true);
    expect(DeskLinks.takeHeldAdd(), isNull);
    expect(await PendingCircleLink.take(fresh: true), circle);
    expect(await PendingCircleLink.take(fresh: true), isNull);
    expect(reads, 1);
  });

  test('paste denied, or an unrelated clipboard, does not prevent signup', () async {
    clip = 'Send $link to a friend';
    await PendingAddLink.prepare(fresh: true);
    expect(PendingAddLink.link.value, isNull);
    prefs.clear();
    PendingCircleLink.readClipboard = () async => throw StateError('denied');
    await PendingAddLink.prepare(fresh: true);
    expect(PendingAddLink.link.value, isNull);
  });

  testWidgets('a late link displays an editable pass without replacing a typed code', (tester) async {
    await pumpScreen(tester, await loadSheet(tester), StandaloneWelcome(onDone: () {}), AppState(), size: const Size(344, 690));
    await DeskLinks.opened(opened);
    await tester.pump();
    expect(find.text('Invited by @maya'), findsOneWidget);
    expect(find.byKey(const ValueKey('welcome-referral')), findsNothing);
    final change = find.byKey(const ValueKey('welcome-edit-pass'));
    await tester.ensureVisible(change);
    await tester.tap(change);
    await tester.pump();
    expect(PendingAddLink.link.value, isNull);
    final codeField = find.descendant(of: find.byKey(const ValueKey('welcome-referral')), matching: find.byType(EditableText));
    await tester.enterText(codeField, 'ABCD2345');
    await DeskLinks.opened(opened);
    await tester.pump();
    expect(tester.widget<EditableText>(codeField).controller.text, 'ABCD2345');
    expect(tester.takeException(), isNull);
  });

  Finder input(String part) => find.descendant(of: find.byKey(ValueKey('welcome-$part')), matching: find.byType(EditableText));

  testWidgets('browser signup validates the username and password when submitting from the keyboard', (tester) async {
    final before = Sms.browser;
    Sms.browser = true;
    addTearDown(() => Sms.browser = before);
    var attempts = 0;
    Me.instance.asking = (what) async {
      attempts++;
      return {};
    };
    await pumpScreen(tester, await loadSheet(tester), StandaloneWelcome(onDone: () => fail('An invalid account cannot continue')), AppState());
    await tester.enterText(input('username'), 'ab');
    await tester.enterText(input('password'), 'short');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('A username is 3 to 20 letters, numbers, dots or underscores.'), findsOneWidget);
    await tester.enterText(input('username'), 'robin');
    await tester.enterText(input('password'), 'short');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('A password is at least $minPassword characters.'), findsOneWidget);
    expect(attempts, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('signup on a custom relay displays the local invite without promising a reward amount', (tester) async {
    final app = AppState();
    final previous = Net.homeHub;
    Net.homeHub = 'wss://relay.example.com:8443/hub';
    addTearDown(() => Net.homeHub = previous);
    clip = '$link@relay.example.com:8443';
    await pumpScreen(tester, await loadSheet(tester), StandaloneWelcome(onDone: () {}), app);
    expect(find.byKey(const ValueKey('welcome-pass')), findsOneWidget);
    expect(find.text('Using this invite rewards your friend with Stardust.'), findsOneWidget);
    expect(find.textContaining('1,000 locked Stardust'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final leave in [false, true]) {
    testWidgets('signup handles an account refusal after the username is claimed (left screen $leave)', (tester) async {
      final account = _PendingSignup();
      Account.instance = account;
      addTearDown(() => Account.instance = null);
      final asked = <String>[];
      final me = Me.instance;
      await tester.runAsync(() => me.start(MemoryMeStore(), ValueNotifier(0), () => null));
      final ready = me.ready;
      me.ready = true;
      addTearDown(() => me.ready = ready);
      me.asking = (what) async {
        asked.add(what['dir'] as String);
        return {'ok': true};
      };
      await tester.runAsync(() => me.relayGreeted(Net.defaultHub));
      var finished = 0;
      await pumpScreen(tester, await loadSheet(tester), StandaloneWelcome(onDone: () => finished++), AppState());
      await tester.enterText(input('username'), 'robin');
      final referral = find.byKey(const ValueKey('welcome-add-referral'));
      await tester.ensureVisible(referral);
      await tester.tap(referral);
      await settle(tester);
      await tester.showKeyboard(input('referral'));
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      await _until(tester, () => account.attempts == 1);
      expect(asked, ['claim']);
      expect(me.username, 'robin');
      expect(account.attempts, 1);
      expect(finished, 0);
      if (leave) await tester.pumpWidget(const SizedBox());
      account.created.completeError(AccountError('Account service unavailable'));
      await settle(tester);
      expect(finished, leave ? 0 : 1);
      expect(find.text('Account service unavailable'), leave ? findsNothing : findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 6));
    });
  }

  testWidgets('the downloaded code is claimed only after a successful username and never twice', (tester) async {
    final handles = Handles(welcome: Handles.welcomeSouls)..load();
    final phone = Device(Accounts(handles: handles), handles, hasFriends: true);
    final locks = StardustLocks(creditFree: handles.creditFree, giveBound: handles.giveBound, grown: (_) => false, told: handles.tellSouls);
    handles.locks = locks;
    final refs = Referrals(
      locks: locks,
      giveBound: handles.giveBound,
      whoOf: (id) => id == key ? 'phone|inviter' : null,
      phoneKeyOf: handles.phoneKeyOf,
      sinceOf: handles.sinceOf,
      nameOf: handles.usernameOf,
    );
    final passCode = refs.codeOf(key)!;
    clip = referralLink('maya', passCode, id: key);
    Account.instance = phone.account;
    addTearDown(() => Account.instance = null);
    final asked = <Map>[];
    final me = Me.instance;
    await tester.runAsync(() => me.start(MemoryMeStore(), ValueNotifier(0), () => null));
    final ready = me.ready;
    me.ready = true;
    addTearDown(() => me.ready = ready);
    var taken = true;
    me.asking = (what) async {
      asked.add(what);
      if (what['dir'] == 'claim') {
        if (taken) return {'ok': false, 'err': 'taken'};
        await handles.said(phone.connection, what);
        phone.username = what['name'] as String;
        return {'ok': true};
      }
      if (what['dir'] == 'referral-claim') {
        final err = refs.claim(phone.connection, what['code'] as String);
        return {'claimed': err == null, 'err': err};
      }
      return {};
    };
    await tester.runAsync(() => me.relayGreeted(Net.defaultHub));
    var done = 0;
    await pumpScreen(tester, await loadSheet(tester), StandaloneWelcome(onDone: () => done++), AppState());
    expect(find.byKey(const ValueKey('welcome-pass')), findsOneWidget);
    final field = find.descendant(of: find.byKey(const ValueKey('welcome-username')), matching: find.byType(EditableText));
    final submit = find.byKey(const ValueKey('welcome-continue'));
    await tester.enterText(field, 'taken');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await _until(tester, () => find.text('@taken is taken.').evaluate().isNotEmpty);
    expect(asked.map((q) => q['dir']), ['claim']);
    taken = false;
    await tester.enterText(field, 'kevin');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await _until(tester, () => PendingAddLink.acceptedCode == passCode);
    expect(asked.map((q) => q['dir']), ['claim', 'claim', 'referral-claim']);
    expect(asked.last['code'], passCode);
    expect(PendingAddLink.acceptedCode, passCode);
    expect(PendingAddLink.link.value, clip);
    await _until(tester, () => done == 1);
    expect(done, 1);
    expect(phone.account.signedIn, isTrue);
    expect(locks.lockedOf(phone.connection), Handles.welcomeSouls);
    expect(locks.lockedOf(key), Referrals.forJoin);
    expect(refs.claim(phone.connection, passCode), 'already');
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('existing users review the pass before submitting the prefilled code', (tester) async {
    final h = await SpaceHarness.load(tester);
    final me = Me.instance;
    await tester.runAsync(() => me.start(MemoryMeStore()..set('me_username', 'ana'), ValueNotifier(0), () => null));
    final asked = <Map>[];
    me.asking = (what) async {
      asked.add(what);
      return {'dir': 'referral', 'canClaim': true, 'needPhone': true};
    };
    await h.shoot(
      tester,
      const GhostPage(title: 'Messages', body: SizedBox()),
      'pass-existing',
      dir: '../build/pass-check',
    );
    askToAdd(tester.element(find.text('Messages')), link);
    await settle(tester);
    expect(asked, isEmpty);
    await tester.tap(find.text('Review invite'));
    await settle(tester);
    expect(find.byType(ReferralPage), findsOneWidget);
    await _until(tester, () => find.text(code).evaluate().isNotEmpty);
    expect(find.text(code), findsOneWidget);
    expect(asked.map((q) => q['dir']), ['referral?']);
  });

  testWidgets('compact passes respect a relay’s amounts and reduced motion', (tester) async {
    final h = await SpaceHarness.load(tester);
    await tester.runAsync(() => Me.instance.start(MemoryMeStore()..set('me_username', 'joel'), ValueNotifier(0), () => null));
    const standing = {
      'amounts': {'join': 10, 'active': 20, 'phone': 30},
    };
    var opened = 0;
    await h.shoot(
      tester,
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true, textScaler: TextScaler.linear(1.6)),
        child: Align(
          child: InviteCodeCard(standing: standing, onOpenPass: () => opened++),
        ),
      ),
      'pass-small',
      dir: '../build/pass-check',
      size: const Size(296, 460),
    );
    expect(find.textContaining('60 Stardust'), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.tap(find.byType(StardustPass));
    await tester.pump();
    expect(opened, 1);
  });

  test('Friends and the drawer can wait for the same standing', () async {
    final response = Completer<Map<String, dynamic>>();
    var requests = 0;
    final me = Me.forTest()
      ..asking = (_) {
        requests++;
        return response.future;
      };
    final results = [me.referral(), me.referral()];
    response.complete({'off': true});
    for (final result in results) {
      expect((await result)['off'], isTrue);
    }
    expect(requests, 1);
  });
}
