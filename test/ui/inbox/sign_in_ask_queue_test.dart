// Requests from another device to sign in (lib/ui/inbox/sign_in_asks.dart) are shown one at a time, in the order they came.
// One that arrives before the app has a window to show it in is kept, and shown once.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart' show MemoryMeStore;
import 'package:ghost_messaging/ui/inbox/sign_in_asks.dart';

import '../../support/list_harness.dart';
import '../../support/settings_actions.dart';

class _Session extends Account {
  _Session()
    : super(
        relay: HubAccountRelay(),
        port: SmsAccountPort(),
        store: MemoryMeStore(),
        profiles: AppAccountProfiles(home: '/unused'),
      );

  @override
  final asks = <SignInAsk>[];
  final answers = <(String, bool)>[];
  @override
  Future<void> answerAsk(SignInAsk ask, bool ok) async {
    answers.add((ask.req, ok));
    if (answers.length == 1) throw AccountError('That request expired.');
    asks.remove(ask);
    notifyListeners();
  }

  void request(String device, String req) {
    asks.add(SignInAsk(req: req, by: '10' * 16, name: device, platform: 'macos', at: DateTime.now()));
    notifyListeners();
  }
}

void main() {
  testWidgets('a request waiting before the desktop navigator mounts is shown once, then the next one follows', (t) async {
    ListPhone([]).install();
    final account = _Session();
    Account.instance = account;
    addTearDown(() => Account.instance = null);
    SignInAsks.attach();
    account.request('Desk A', 'aa' * 16);
    final key = GlobalKey<NavigatorState>();
    SignInAsks.navigateWith(key);
    await pumpScreen(
      t,
      await loadSheet(t),
      Navigator(
        key: key,
        onGenerateRoute: (_) => PageRouteBuilder<void>(pageBuilder: (_, _, _) => const Text('Chats')),
      ),
      AppState(),
    );
    expect(find.textContaining('Desk A'), findsOneWidget);
    account.request('Desk B', 'bb' * 16);
    await settle(t);
    expect(find.textContaining('Desk B'), findsNothing);
    await selectText(t, 'Refuse');
    expect(account.answers, [('aa' * 16, false)]);
    expect(find.textContaining('Desk A'), findsNothing);
    expect(find.textContaining('Desk B'), findsOneWidget);
    expect(find.text('That request expired.'), findsOneWidget);
    await selectText(t, 'Approve');
    expect(account.answers, [('aa' * 16, false), ('bb' * 16, true)]);
    expect(find.text('Approve'), findsNothing);
    expect(find.text('Chats'), findsOneWidget);
  });
}
