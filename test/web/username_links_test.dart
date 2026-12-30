import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/me/username_approval_link.dart';
import 'package:ghost_messaging/ui/people/collectible_names.dart';
import 'package:ghost_messaging/ui/people/username_approval_qr.dart';
import 'package:ghost_messaging/web/app.dart';
import 'package:ghost_messaging/web/browser.dart';

import '../support/list_harness.dart';

void main() {
  for (final review in [false, true]) {
    testWidgets(review ? 'a web hold requires two explicit reviews before checkout' : 'a web reservation only prefills the name once after sign-in', (tester) async {
      ListPhone([]).install();
      final previous = Browser.instance;
      final me = Me.instance;
      final link = UsernameApprovalLink.fromHold('maya', DateTime.now().millisecondsSinceEpoch + 300000)!;
      Browser.instance = MemoryBrowser(address: Uri.parse(review ? link.url : 'https://uplinkmessenger.com/app/#reserve=maya'));
      final store = MemoryMeStore()
        ..set('acct_address', '0x1234567890abcdef')
        ..set('me_username', 'robin');
      Account.instance.store = store;
      addTearDown(() {
        Browser.instance = previous;
        Account.instance = null;
        me.asking = null;
      });
      await me.start(store, ValueNotifier(0), () => null);
      final requests = <String>[];
      me.asking = (request) async {
        if (request['op'] == 'lookup') {
          requests.add(request['name'] as String);
          return {...request, 'ok': true, 'status': 'held', 'expires': link.expires};
        }
        return {...request, 'ok': false};
      };
      await pumpScreen(tester, await loadSheet(tester), const WebHome(), AppState(), size: const Size(1000, 850), platform: 'desktop');
      await settle(tester);
      expect(requests, isEmpty);
      if (review) {
        expect(find.byType(UsernameApprovalReview), findsOneWidget);
        final next = find.byKey(const ValueKey('username-review-hold'));
        for (var i = 1; i <= 2; i++) {
          expect(find.byType(CollectibleNamesPage), findsNothing);
          await tester.ensureVisible(next);
          await tester.tap(next);
          await settle(tester);
          expect(requests, List.filled(i, 'maya'));
        }
      }
      final pages = find.byType(CollectibleNamesPage, skipOffstage: false);
      expect(tester.widget<CollectibleNamesPage>(pages).initialName, 'maya');
      Navigator.of(tester.element(pages)).pop();
      await settle(tester);
      expect(pages, findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 11));
    });
  }
}
