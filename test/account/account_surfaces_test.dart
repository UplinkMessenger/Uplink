// Account pieces outside the main sign-in: leaving phone verification or approval half way, an RCS setup left
// unfinished at launch, importing friends from a linked network, and turning off the sync of connections.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/main.dart' show GhostMessagingApp;
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/plugins/portable_sync.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/account/account_screens.dart';
import 'package:ghost_messaging/ui/people/me.dart';
import 'package:ghost_messaging/ui/plugins_page/plugin_sync_row.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import '../support/list_harness.dart';

Future<void> _show(WidgetTester tester, Widget child) async {
  ListPhone(const []).install();
  await pumpScreen(tester, await loadSheet(tester), child, AppState());
  await settle(tester);
}

void main() {
  for (final waiting in [true, false]) {
    testWidgets('leaving ${waiting ? 'approval' : 'phone verification'} restores the sign-in name and disposes the fields', (tester) async {
      await _show(tester, SignInScreen(
        username: 'robin',
        needsCode: !waiting,
        waiting: waiting ? AccountNeedsApproval('aa' * 16, '482 913', online: 0) : null,
      ));
      if (waiting) {
        expect(find.text('482 913'), findsOneWidget);
        expect(find.byType(EditableText), findsNothing);
        await tester.tap(find.text('Stop waiting'));
      } else {
        expect(find.byKey(const ValueKey('sign-in-number')), findsOneWidget);
        await tester.enterText(find.byType(EditableText).first, '5550100');
        await tester.tap(find.byKey(const ValueKey('sign-in-return')));
      }
      await settle(tester);
      expect(find.text('robin'), findsOneWidget);
      expect(find.text('5550100'), findsNothing);
      final field = tester.widget<EditableText>(find.byType(EditableText).first);
      expect(field.controller.text, 'robin');
      await tester.pumpWidget(const SizedBox());
      expect(() => field.controller.addListener(() {}), throwsFlutterError);
    });
  }

  testWidgets('launch resumes an unfinished RCS setup when this phone cannot send yet', (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const sms = MethodChannel('ghost_messaging/sms');
    int checks = 0;
    messenger.setMockMethodCallHandler(sms, (call) async {
      if (call.method == 'status') {
        checks++;
        return {'isDefault': false, 'contacts': true, 'notifications': true, 'phone': true};
      }
      return null;
    });
    final app = AppState()..setFlag('rcs_setup', true);
    await tester.pumpWidget(GhostMessagingApp(sheet: await loadSheet(tester), state: app));
    await settle(tester);
    expect(checks, greaterThan(0));
    expect(find.text('Set up RCS'), findsWidgets);
    expect(app.flag('rcs_setup'), isTrue);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('friends offer import only from an already linked network with a follow list', (tester) async {
    // No production provider currently offers imports. Exercise the ready,
    // unlinked, and still unavailable cases without enabling one for users.
    const network = Network('github', 'GitHub', 'slate', 'G', signIn: false);
    const providers = [
      network,
      Network('bluesky', 'Bluesky', 'blue', 'B', signIn: false),
      Network('mastodon', 'Mastodon', 'purple', 'M', signIn: false, soon: true),
    ];
    final before = Me.instance.links;
    addTearDown(() => Me.instance.links = before);
    Me.instance.links = {network.id: 'tester', 'mastodon': 'other'};
    final model = SettingsModel(AppState());
    addTearDown(model.dispose);
    await _show(
      tester,
      Builder(
        builder: (context) => SingleChildScrollView(child: Column(children: friendsPane(context, model, followProviders: providers))),
      ),
    );
    expect(find.text('Bring in who I follow on ${network.name}'), findsOneWidget);
    expect(find.textContaining('Bring in who I follow on'), findsOneWidget);
    expect(find.text('@tester'), findsWidgets);
  });
  testWidgets('an unavailable RCS part names the missing media and says where to find it', (tester) async {
    const number = '+15551230001';
    final phone = ListPhone([ListPhone.conversation(91, number, 'Photo')]);
    phone.messages[91] = [
      {
        'id': 38,
        'kind': 'mms',
        'address': number,
        'body': '',
        'date': DateTime.now().millisecondsSinceEpoch,
        'outgoing': false,
        'state': 'received',
        'read': true,
        'missing': 'Photo',
        'parts': [],
      },
    ];
    phone.install();
    await pumpScreen(
      tester,
      await loadSheet(tester),
      const ThreadScreen(
        thread: 91,
        people: [Person(address: number, name: 'Maya')],
      ),
      AppState(),
    );
    await settle(tester);
    expect(find.text('Photo: open it in Google Messages to see it'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('disabling connection sync removes the private list without leaving the account', (tester) async {
    ListPhone(const []).install();
    final app = AppState()..set('acct_address', '0x1111111111111111111111111111111111111111');
    final before = Account.instance.store;
    Account.instance.store = AppMeStore(app);
    Inbox.instance = Inbox.of([]);
    final sync = PortableSync.instance;
    addTearDown(() {
      sync.dispose();
      Account.instance.store = before;
      Inbox.instance = null;
    });
    sync.start(app);
    sync.setEnabled(PortableTopic.connections, true);
    await pumpScreen(tester, await loadSheet(tester), Builder(builder: (c) => SingleChildScrollView(child: pluginSyncSection(c, app))), app);
    await settle(tester);
    final heading = find.text('My connections (0)');
    expect(heading, findsOneWidget);
    expect(find.text('Connections appear here after setup.'), findsOneWidget);
    sync.setEnabled(PortableTopic.connections, false);
    await settle(tester);
    expect(heading, findsNothing);
    expect(Account.instance.signedIn, isTrue);
    await tester.pumpWidget(const SizedBox());
  });
}
