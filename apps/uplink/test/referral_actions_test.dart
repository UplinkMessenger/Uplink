import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/referral_page.dart';

import 'support/list_harness.dart';
import 'support/settings_actions.dart';

const _standing = <String, dynamic>{'dir': 'referral', 'code': 'K7PQ2MXR', 'canClaim': true, 'earned': 50, 'locked': 0};
const _unverified = <String, dynamic>{'dir': 'referral', 'needPhone': true};

Future<void> _signIn(WidgetTester tester) async {
  Future<void> start(MemoryMeStore phone) async {
    await tester.runAsync(() => Me.instance.start(phone, ValueNotifier(0), () => null));
  }

  await start(MemoryMeStore()..set('me_username', 'sky'));
  addTearDown(() => start(MemoryMeStore()));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final me = Me.instance;
  late ListPhone phone;
  setUp(() {
    phone = ListPhone([])..install();
    me.seed(links: {});
    me.asking = (_) async => _standing;
  });
  tearDown(() {
    me.asking = null;
    me.seed(links: {});
  });

  testWidgets('the retry action refreshes the referral status and handles a disabled relay', (tester) async {
    var requests = 0;
    me.asking = (what) async {
      if (++requests == 1) throw StateError('offline');
      return {'dir': 'referral', 'off': true};
    };
    await drawSettings(tester, const ReferralPage());
    expect(find.text("The relay server can't be reached right now."), findsOneWidget);
    await press(tester, keyed('referral-loading'));
    expect(requests, 2);
    expect(find.textContaining("isn't on for this relay"), findsOneWidget);
    expect(find.byType(ReferralPass), findsNothing);
  });

  testWidgets('submitting from the keyboard trims the code and keeps the field for a retry after failure', (tester) async {
    final attempted = <String>[];
    me.asking = (what) async {
      if (what['dir'] == 'referral?') return _standing;
      attempted.add(what['code'] as String);
      if (attempted.length == 1) throw StateError('offline');
      return {..._standing, 'claimed': false, 'err': attempted.length == 2 ? 'no_name' : 'new_error'};
    };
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
    me.asking = (what) async {
      reads++;
      return me.number == null ? _unverified : _standing;
    };
    await drawSettings(tester, const ReferralPage());
    expect(keyed('referral-need-phone'), findsOneWidget);
    me.seed(listed: true);
    await settle(tester);
    expect(reads, 1);
    me.seed(links: {'phone': '+15550000001'});
    await settle(tester);
    expect(keyed('referral-need-phone'), findsNothing);
    expect(keyed('referral-code'), findsOneWidget);
    me.seed(links: {});
    await settle(tester);
    expect(keyed('referral-need-phone'), findsOneWidget);
    expect(reads, 3);
  });

  testWidgets('verification during an outstanding request cannot leave an obsolete pass on screen', (tester) async {
    var reads = 0;
    final old = Completer<Map<String, dynamic>>();
    me.asking = (_) async {
      if (++reads == 1) return old.future;
      return _standing;
    };
    await drawSettings(tester, const ReferralPage());
    expect(keyed('referral-loading'), findsOneWidget);
    me.seed(links: {'phone': '+15550000001'});
    old.complete(_unverified);
    await settle(tester);
    expect(keyed('referral-need-phone'), findsNothing);
    expect(keyed('referral-code'), findsOneWidget);
    expect(reads, 2);
  });

  testWidgets('Friends loads the live card from the account, copies a link or code and opens the full pass', (tester) async {
    await _signIn(tester);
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

  testWidgets('mobile invite uses the native share sheet and offers separate copy actions on failure', (tester) async {
    await _signIn(tester);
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
