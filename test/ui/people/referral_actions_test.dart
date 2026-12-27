// The invite pass (lib/ui/people/referral_page.dart): loading it, copying and sharing the link, entering a friend's code. An
// answer for an earlier phone number must not show for the new one.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/art/stardust_icon.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/motion/motion.dart';
import 'package:ghost_messaging/ui/people/referral_page.dart';

import '../../support/list_harness.dart';
import '../../support/profile_fixture.dart';
import '../../support/settings_actions.dart';

const _standing = <String, dynamic>{'dir': 'referral', 'code': 'K7PQ2MXR', 'canClaim': true, 'earned': 50, 'locked': 0};
const _unverified = <String, dynamic>{'dir': 'referral', 'needPhone': true};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final me = Me.instance;
  final profile = ProfileFixture();
  tearDownAll(profile.close);
  late ListPhone phone;
  late Future<Map<String, dynamic>> Function(Map<String, Object?>) request;

  // Verification changes have to reach the directory too. It compares the
  // phone on an outstanding referral request with the one on its answer.
  Future<void> phoneState({bool listed = false, bool verified = false}) => me.followPhone((what) async {
    if (what['dir'] != 'state') return request(what);
    return {
      'ready': true,
      'ways': <String, String>{},
      'links': <String, String>{if (verified) 'phone': '+15550000001'},
      'listed': listed,
    };
  });

  Future<void> start({bool signedIn = false}) async {
    final store = MemoryMeStore();
    if (signedIn) store.set('me_username', 'sky');
    await profile.start(store);
    await phoneState();
  }

  setUp(() {
    phone = ListPhone([])..install();
    request = (_) async => _standing;
    ReferralPage.forget();
  });
  tearDown(() {
    me.asking = null;
  });

  testWidgets('the retry action refreshes the referral status and handles a disabled relay', (tester) async {
    var requests = 0;
    request = (what) async {
      if (++requests == 1) throw StateError('offline');
      return {'dir': 'referral', 'off': true};
    };
    await start();
    await drawSettings(tester, const ReferralPage());
    expect(find.text("The relay server can't be reached right now."), findsOneWidget);
    await press(tester, keyed('referral-loading'));
    expect(requests, 2);
    expect(find.textContaining("isn't on for this relay"), findsOneWidget);
    expect(find.byType(ReferralPass), findsNothing);
  });

  testWidgets('submitting from the keyboard trims the code and keeps the field for a retry after failure', (tester) async {
    final attempted = <String>[];
    request = (what) async {
      if (what['dir'] == 'referral?') return _standing;
      attempted.add(what['code'] as String);
      if (attempted.length == 1) throw StateError('offline');
      return {..._standing, 'claimed': false, 'err': attempted.length == 2 ? 'no_name' : 'new_error'};
    };
    await start();
    await drawSettings(tester, const ReferralPage(initialCode: ' JANE2345 '));
    await tester.showKeyboard(keyed('referral-enter'));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('The relay server did not answer.'), findsOneWidget);
    await press(tester, keyed('referral-enter-go'));
    expect(find.text('Choose a username first.'), findsOneWidget);
    await press(tester, keyed('referral-enter-go'));
    expect(find.text("That code couldn't be used."), findsOneWidget);
    expect(attempted, ['JANE2345', 'JANE2345', 'JANE2345']);
  });

  testWidgets('only a change to phone verification reloads the invite pass', (tester) async {
    var reads = 0;
    request = (what) async {
      reads++;
      return me.number == null ? _unverified : _standing;
    };
    await start();
    await drawSettings(tester, const ReferralPage());
    expect(keyed('referral-need-phone'), findsOneWidget);
    await phoneState(listed: true);
    await settle(tester);
    expect(reads, 1);
    await phoneState(verified: true);
    await settle(tester);
    expect(keyed('referral-need-phone'), findsNothing);
    expect(keyed('referral-code'), findsOneWidget);
    await phoneState();
    await settle(tester);
    expect(keyed('referral-need-phone'), findsOneWidget);
    expect(reads, 3);
  });

  testWidgets('verification during an outstanding request cannot leave an obsolete pass on screen', (tester) async {
    var reads = 0;
    final old = Completer<Map<String, dynamic>>();
    request = (_) async {
      if (++reads == 1) return old.future;
      return _standing;
    };
    await start();
    await drawSettings(tester, const ReferralPage());
    expect(keyed('referral-loading'), findsOneWidget);
    await phoneState(verified: true);
    old.complete(_unverified);
    await settle(tester);
    expect(keyed('referral-need-phone'), findsNothing);
    expect(keyed('referral-code'), findsOneWidget);
    expect(reads, 2);
  });

  testWidgets('Friends loads the live card from the account, copies a link or code and opens the full pass', (tester) async {
    await start(signedIn: true);
    await drawSettings(tester, const SingleChildScrollView(child: InviteCodeCard()));
    final link = referralLink('sky', 'K7PQ2MXR');
    expect(keyed('invite-card'), findsOneWidget);
    await selectText(tester, link);
    await press(tester, keyed('invite-card-code'));
    expect(phone.copied, [link, 'K7PQ2MXR']);
    await press(tester, keyed('invite-card-open'));
    expect(find.byType(ReferralPage), findsOneWidget);
    expect(keyed('referral-code'), findsOneWidget);
  });

  testWidgets('opened again, the page stands at once with what the relay said last, and is brought up to date', (tester) async {
    await start();
    await drawSettings(tester, const ReferralPage());
    await tester.pumpWidget(const SizedBox());
    final answer = Completer<Map<String, dynamic>>();
    request = (_) => answer.future;
    await drawSettings(tester, const ReferralPage());
    expect(keyed('referral-loading'), findsNothing);
    expect(find.descendant(of: keyed('referral-earned'), matching: find.text('50')), findsOneWidget);
    answer.complete({..._standing, 'earned': 250});
    await settle(tester);
    expect(find.descendant(of: keyed('referral-earned'), matching: find.text('250')), findsOneWidget);
    // One nobody answers keeps what it knows.
    await tester.pumpWidget(const SizedBox());
    request = (_) async => throw StateError('offline');
    await drawSettings(tester, const ReferralPage());
    expect(keyed('referral-code'), findsOneWidget);
    // Another number has a standing of its own.
    await tester.pumpWidget(const SizedBox());
    final other = Completer<Map<String, dynamic>>();
    request = (_) => other.future;
    await phoneState(verified: true);
    await drawSettings(tester, const ReferralPage());
    expect(keyed('referral-loading'), findsOneWidget);
    other.complete(_standing);
    await settle(tester);
    expect(keyed('referral-loading'), findsNothing);
  });

  testWidgets('opened from a smaller pass, its stars are carried to the page and nothing is asked for twice', (tester) async {
    await start(signedIn: true);
    await drawSettings(tester, const SingleChildScrollView(child: InviteCodeCard()));
    final jewels = find.byWidgetPredicate((w) => w is StardustIcon && w.size > 60);
    final from = tester.getCenter(jewels);
    await tester.tap(keyed('invite-card-open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    final page = find.descendant(of: find.byType(ReferralPage), matching: jewels);
    expect(page, findsOneWidget, reason: 'the page stands at once');
    final passes = find.descendant(of: find.byType(ReferralPage), matching: find.byType(CarriedIn));
    expect(passes, findsOneWidget);
    final first = tester.getCenter(page);
    await settle(tester);
    final home = tester.getCenter(page);
    expect((first - from).distance, lessThan((first - home).distance), reason: 'it sets out from the one that was pressed');
    expect(tester.widget<StardustIcon>(page).away, isNull, reason: 'both stars came with it');
    expect(find.descendant(of: find.byType(ReferralPage), matching: find.byType(Rises)), findsOneWidget);
  });

  testWidgets('mobile invite uses the native share sheet and offers separate copy actions on failure', (tester) async {
    await start(signedIn: true);
    final shared = <dynamic>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (c) async {
      if (c.method == 'shareText') {
        shared.add(c.arguments);
        throw PlatformException(code: 'unavailable');
      }
      return null;
    });
    await drawSettings(tester, const SingleChildScrollView(child: ReferralPass(standing: _standing, canShare: true)));
    await press(tester, keyed('referral-share'));
    expect(shared, [
      {'subject': 'Uplink', 'text': referralShareWords('K7PQ2MXR')},
    ]);
    expect(find.text('Couldn’t open sharing. Try copying the link.'), findsOneWidget);
    await press(tester, keyed('referral-copy'));
    expect(phone.copied, [referralLink('sky', 'K7PQ2MXR')]);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') throw PlatformException(code: 'denied');
      return null;
    });
    await press(tester, keyed('referral-code'));
    expect(find.text('Couldn’t copy. Try again.'), findsOneWidget);
  });
}
