import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/ui/qr.dart';
import 'package:ghost_messaging/inbox/mastodon.dart';
import 'package:ghost_messaging/inbox/office_flutter.dart';
import 'package:ghost_messaging/inbox/signal.dart';
import 'package:ghost_messaging/ui/inbox/inbox_signin_google_chat.dart';
import 'package:ghost_messaging/ui/inbox/inbox_signin_teams.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';

import 'inbox_screens_test.dart' show FakeNetwork;
import '../support/list_harness.dart';

// ListPhone captures clipboard writes and handles the platform's openLink.
// No browser, helper process or third-party account is used in this suite.
class _Office extends FakeNetwork {
  _Office(String id) : super(id, id, const [], {});
  @override
  InboxState state = InboxState.signedOut;
  String? get portableAccountId => null;
  int cancellations = 0;

  void setState(InboxState value) {
    state = value;
    notifyListeners();
  }
}

class _Teams extends _Office implements TeamsConnection {
  _Teams() : super('teams');
  @override
  TeamsCode? code;
  int requests = 0;

  @override
  Future<TeamsCode?> begin() async {
    code = TeamsCode(
      user: 'TEST-${++requests}',
      page: 'https://example.invalid/device',
      until: DateTime(2100),
    );
    setState(InboxState.signingIn);
    return code;
  }

  @override
  void cancel() {
    cancellations++;
    code = null;
    setState(InboxState.signedOut);
  }
}

class _Google extends _Office implements GoogleChatConnection {
  _Google() : super('googlechat');

  @override
  Future<String?> begin() async {
    setState(InboxState.signingIn);
    return 'https://example.invalid/chat';
  }

  @override
  Future<void> cancel() async {
    cancellations++;
    setState(InboxState.signedOut);
  }
}

class _Mastodon extends Mastodon {
  final servers = <String>[];
  final codes = <String>[];

  @override
  Future<String?> begin(String said) async {
    servers.add(said);
    return 'https://example.invalid/approval';
  }

  @override
  Future<void> sendCode(String code) async {
    codes.add(code);
  }
}

class _Signal extends Signal {
  int starts = 0;
  @override
  String? qr;

  @override
  Future<void> begin() async {
    starts++;
  }

  void issue(String value) {
    qr = value;
    notifyListeners();
  }
}

class _Filtered extends FakeNetwork {
  _Filtered() : super('filtered', 'Filtered', const [], {});
  final choices = <String, String>{};

  @override
  List<InboxFilter> filtersIn(String chatId) => const [
    InboxFilter('all', 'All'),
    InboxFilter('stars', 'Starred', count: 3),
  ];
  @override
  String filterIn(String chatId) => choices[chatId] ?? 'all';
  @override
  void setFilterIn(String chatId, String id) {
    choices[chatId] = id;
    notifyListeners();
  }
}

void main() {
  Future<ListPhone> show(
    WidgetTester tester,
    InboxNetwork network,
    Widget page,
  ) async {
    final phone = ListPhone(const [])..install();
    addTearDown(network.dispose);
    await pumpScreen(tester, await loadSheet(tester), page, AppState());
    return phone;
  }

  Future<void> press(WidgetTester tester, String label) async {
    final target = find.text(label);
    await tester.ensureVisible(target);
    await tester.tap(target);
    await settle(tester);
  }

  for (final teams in [true, false]) {
    testWidgets(
      'an approved ${teams ? 'Teams' : 'Google Chat'} sign-in returns to Settings without cancelling',
      (tester) async {
        final _Office network = teams ? _Teams() : _Google();
        await show(
          tester,
          network,
          const Center(child: Text('Account settings')),
        );
        openInboxSignIn(tester.element(find.text('Account settings')), network);
        await settle(tester);
        await press(
          tester,
          teams ? 'Sign in with Microsoft' : 'Sign in with Google',
        );
        expect(network.state, InboxState.signingIn);
        network.setState(InboxState.ready);
        await settle(tester);
        expect(find.text('Account settings'), findsOneWidget);
        expect(network.cancellations, 0);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
      },
    );
  }

  testWidgets(
    'Teams replaces the old code, copies the current one and cancels a pending sign-in on close',
    (tester) async {
      final network = _Teams();
      final phone = await show(
        tester,
        network,
        TeamsSignInScreen(network: network),
      );
      await press(tester, 'Sign in with Microsoft');
      expect(find.text('TEST-1'), findsOneWidget);
      await press(tester, 'Get a new code');
      expect(find.text('TEST-1'), findsNothing);
      expect(find.text('TEST-2'), findsOneWidget);
      await press(tester, 'Copy the code');
      expect(phone.copied, ['TEST-1', 'TEST-2', 'TEST-2']);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
      expect(network.cancellations, 1);
    },
  );

  testWidgets(
    'Google Chat disables unavailable sign-in and stops waiting both on cancel and on close',
    (tester) async {
      final network = _Google()..state = InboxState.unavailable;
      await show(tester, network, GoogleChatSignInScreen(network: network));
      expect(find.text('Not available in this build'), findsOneWidget);
      expect(find.text('Sign in with Google'), findsNothing);
      network.setState(InboxState.signedOut);
      await settle(tester);
      await press(tester, 'Sign in with Google');
      expect(find.text("Open Google's page again"), findsOneWidget);
      await press(tester, 'Cancel');
      expect(find.text('Cancel'), findsNothing);
      expect(network.cancellations, 1);
      await press(tester, 'Sign in with Google');
      await tester.pumpWidget(const SizedBox());
      expect(network.cancellations, 2);
    },
  );

  testWidgets(
    'Mastodon refuses blank server and approval fields, then passes each value to its own step',
    (tester) async {
      final network = _Mastodon();
      await show(tester, network, MastodonSignInScreen(network: network));
      final input = find.byType(EditableText);
      await tester.enterText(input, '   ');
      await press(tester, 'Continue');
      expect(network.servers, isEmpty);
      await tester.enterText(input, 'example.invalid');
      await press(tester, 'Continue');
      expect(network.servers, ['example.invalid']);
      await press(tester, 'Sign in');
      expect(network.codes, isEmpty);
      await tester.enterText(input, 'test-code');
      await press(tester, 'Sign in');
      expect(network.codes, ['test-code']);
    },
  );

  testWidgets(
    'Signal updates an expiring linking image without starting a second request',
    (tester) async {
      final network = _Signal();
      await show(tester, network, SignalLinkScreen(network: network));
      for (final value in ['first-test-code', 'replacement-test-code']) {
        network.issue(value);
        await settle(tester);
        expect(tester.widget<QrView>(find.byType(QrView)).data, value);
      }
      expect(network.starts, 1);
    },
  );

  testWidgets('an inbox filter updates its selection in this chat alone', (
    tester,
  ) async {
    final network = _Filtered();
    await show(
      tester,
      network,
      Center(
        child: ListenableBuilder(
          listenable: network,
          builder: (_, _) => InboxFiltersRow(network: network, chatId: 'work'),
        ),
      ),
    );
    InboxChip chip(String id) =>
        tester.widget<InboxChip>(find.byKey(ValueKey('filter-$id')));
    expect(chip('all').on, isTrue);
    expect(chip('stars').count, 3);
    await tester.tap(find.bySemanticsLabel('Starred'));
    await settle(tester);
    expect(chip('all').on, isFalse);
    expect(chip('stars').on, isTrue);
    expect(network.filterIn('work'), 'stars');
    expect(network.filterIn('home'), 'all');
  });
}
