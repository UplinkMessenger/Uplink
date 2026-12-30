// Linking other accounts and a phone number to a profile (lib/ui/people/me.dart), and the handles being watched. A code or
// proof asked for one handle can't be used after it is edited.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/handover.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/ui/people/me.dart';
import 'package:ghost_messaging/ui/people/profile.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';

import '../../support/list_harness.dart';
import '../../support/settings_actions.dart';

class _Phone extends Fake implements SmsCalls {
  _Phone({this.wait});
  final Future<void>? wait;
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'me') {
      await wait;
      return {'ready': true, 'links': <String, String>{}, 'ways': <String, String>{}} as T;
    }
    return null;
  }
}

void main() {
  final me = Me.instance;
  late AppState app;
  late SettingsModel model;
  late ListPhone phone;
  const github = Network('github', 'GitHub', 'slate', 'G', signIn: false, where: 'your GitHub bio');
  const number = '+15550100199';
  final urls = <String>[];
  final requests = <Map<String, Object?>>[];
  final original = Sms.calls;

  setUp(() {
    urls.clear();
    requests.clear();
    phone = ListPhone([])..install();
    app = AppState();
    model = SettingsModel(app);
  });

  // The profile stream and the screens must run on the same widget clock.
  // Start with the real kept handles, so the directory (not just its view)
  // knows which names can be imported, forgotten or unlinked.
  Future<MemoryMeStore> openProfile({
    Map<String, String> links = const {},
    List<String> watch = const [],
    List<Map<String, Object>> joined = const [],
    bool listed = false,
  }) async {
    final store = MemoryMeStore()
      ..set('me_links', jsonEncode(links))
      ..set('me_watch', jsonEncode(watch))
      ..setFlag('me_listed', listed);
    if (joined.isNotEmpty) store.set('me_joined', jsonEncode(joined));
    final routes = ChangeNotifier();
    addTearDown(routes.dispose);
    await me.start(store, routes, () => null);
    me.ready = true;
    me.ways = {'phone': 'text', 'telegram': 'signin'};
    me.asking = (request) async {
      requests.add(request);
      return switch (request['dir']) {
        'link' => {'url': 'https://fixture.invalid/telegram'},
        'proof' => {'code': 'test-profile-code'},
        'text' => {'handle': request['handle']},
        'code' => {'dir': 'linked', 'handle': request['handle']},
        'follows' => {
          'handles': ['a-person', 'dev'],
        },
        _ => <String, dynamic>{},
      };
    };
    await me.seat.running.settled;
    await me.seat.running.settled;
    expect(me.ready, isTrue);
    expect(me.links, links);
    return store;
  }

  tearDown(() {
    model.dispose();
    Sms.calls = original;
    DeskHandover.retry = null;
    DeskHandover.state.value = (phase: 'waiting', problem: null);
    me.asking = null;
    me.ready = false;
    me.ways = {};
    Buddies.instance = null;
  });

  void interceptUrls(WidgetTester tester, {bool opened = true}) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'openLink') {
        urls.add(call.arguments['url'] as String);
        return opened;
      }
      return null;
    });
  }

  Future<void> pane(WidgetTester tester, {bool profile = false}) async {
    await drawSettings(
      tester,
      ListenableBuilder(
        listenable: me,
        builder: (context, _) => SingleChildScrollView(
          child: Column(children: profile ? mePane(context, model) : friendsPane(context, model, followProviders: const [github])),
        ),
      ),
      app: app,
    );
  }

  Future<void> enter(WidgetTester tester, String text, {bool submit = false}) async {
    await tester.enterText(find.byType(EditableText).last, text);
    await tester.pump();
    if (submit) await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
  }

  testWidgets('a double press on the same proof starts only one verification', (tester) async {
    await openProfile();
    await drawSettings(tester, const ProofScreen(network: github));
    await enter(tester, 'maya', submit: true);
    final result = Completer<Map<String, dynamic>>();
    me.asking = (request) async {
      requests.add(request);
      return result.future;
    };
    final check = find.text("I've added it: check");
    await tester.tap(check);
    await tester.tap(check);
    await settle(tester);
    expect(requests.where((r) => r['dir'] == 'check'), hasLength(1));
    result.completeError(MeError('Check unavailable'));
    await settle(tester);
    expect(find.text('Check unavailable'), findsOneWidget);
  });
  testWidgets('an old proof failure never replaces the current handle while verification is in flight', (tester) async {
    await openProfile();
    await drawSettings(tester, const ProofScreen(network: github));
    await enter(tester, 'maya', submit: true);
    final result = Completer<Map<String, dynamic>>();
    me.asking = (_) => result.future;
    await selectText(tester, "I've added it: check");
    await enter(tester, 'other-user');
    result.completeError(MeError('Maya has no matching code'));
    await settle(tester);
    expect(find.textContaining('Maya has no matching code'), findsNothing);
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'other-user');
  });

  testWidgets('a pending profile code cannot be applied to a newly edited handle', (tester) async {
    await openProfile();
    final response = Completer<Map<String, dynamic>>();
    me.asking = (_) => response.future;
    await drawSettings(tester, const ProofScreen(network: github));
    await enter(tester, 'old-handle', submit: true);
    await enter(tester, 'new-handle');
    response.complete({'code': 'code-for-old-handle'});
    await settle(tester);
    expect(find.text('code-for-old-handle'), findsNothing);
    expect(find.text('Get my code'), findsOneWidget);
  });

  testWidgets('profile proof validates, opens the right URL, copies and checks only the current code', (tester) async {
    await openProfile();
    interceptUrls(tester);
    await drawSettings(tester, const Text('Home'));
    final nav = Navigator.of(tester.element(find.text('Home')));
    unawaited(nav.push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => const ProofScreen(network: github))));
    await settle(tester);
    await enter(tester, 'not a handle', submit: true);
    expect(find.textContaining("doesn't look like"), findsOneWidget);
    expect(requests, isEmpty);
    final server = me.asking;
    me.asking = (_) async => throw MeError('Try again later');
    await enter(tester, '@Dawn', submit: true);
    expect(find.text('Try again later'), findsOneWidget);
    me.asking = server;
    await selectText(tester, 'Get my code');
    await selectText(tester, 'test-profile-code');
    expect(phone.copied, ['test-profile-code']);
    await selectText(tester, 'Open my GitHub profile');
    expect(urls, ['https://github.com/dawn']);
    await enter(tester, '@Evening');
    expect(find.text('test-profile-code'), findsNothing);
    await selectText(tester, 'Get my code');
    me.asking = (_) async => throw MeError('Could not find the code');
    await selectText(tester, "I've added it: check");
    expect(find.text('Could not find the code'), findsOneWidget);
    me.asking = server;
    await selectText(tester, "I've added it: check");
    expect(requests.last, {'dir': 'check', 'p': 'github', 'handle': 'evening'});
    expect(find.text('Home'), findsOneWidget);
  });

  testWidgets('an SMS lookup started for a previous number cannot verify a replacement number', (tester) async {
    await openProfile();
    final response = Completer<Map<String, dynamic>>();
    final server = me.asking;
    me.asking = (_) => response.future;
    await drawSettings(tester, const NumberScreen());
    await enter(tester, number, submit: true);
    phone.held.add('messages');
    phone.messages[23] = [
      {
        'id': 7,
        'kind': 'sms',
        'address': '22395',
        'body': 'Your Uplink verification code is: 246801',
        'date': DateTime.now().add(const Duration(seconds: 1)).millisecondsSinceEpoch,
        'outgoing': false,
      },
    ];
    Sms.instance.changes.add(23);
    await tester.pump();
    await enter(tester, '+15550100198');
    response.complete({'handle': number});
    await settle(tester);
    me.asking = server;
    await enter(tester, '+15550100198', submit: true);
    phone.release();
    await settle(tester);
    expect(find.byKey(const ValueKey('otp-digit-5')), findsOneWidget);
    expect(find.text('Check the code'), findsNothing);
    expect(requests.where((r) => r['dir'] == 'code'), isEmpty);
    expect(me.number, isNull);
    // A fresh arrival for the current request is processed normally.
    phone.messages[24] = [
      {
        ...phone.messages[23]!.single,
        'id': 8,
        'body': 'Your Uplink verification code is: 482913',
        'date': DateTime.now().millisecondsSinceEpoch,
      },
    ];
    Sms.instance.changes.add(24);
    await settle(tester);
    expect(requests.last['code'], '482913');
    expect(me.number, '+15550100198');
  });
  testWidgets('a linked computer without an answer from the phone explains that linking must wait', (tester) async {
    await openProfile();
    final response = Completer<void>();
    Sms.calls = _Phone(wait: response.future);
    me
      ..phoneSaid = null
      ..ready = false;
    await pane(tester);
    expect(find.textContaining('Asking your phone'), findsOneWidget);
    response.complete();
    await settle(tester);
    expect(find.textContaining('Accounts are linked on your phone'), findsOneWidget);
  });
  testWidgets('editing a number while its request is pending does not show verification for the old number', (tester) async {
    await openProfile();
    final response = Completer<Map<String, dynamic>>();
    me.asking = (_) => response.future;
    await drawSettings(tester, const NumberScreen());
    await enter(tester, number, submit: true);
    await enter(tester, '+15550100198');
    response.complete({'handle': number});
    await settle(tester);
    expect(find.text('Check the code'), findsNothing);
    expect(find.text('Text me a code'), findsOneWidget);
  });

  testWidgets('the keyboard submits a verification request and code, then the verified number can be copied and removed', (tester) async {
    await openProfile();
    await pane(tester, profile: true);
    await selectText(tester, 'Number');
    expectPage(tester, NumberScreen, 'me/number');
    final server = me.asking;
    me.asking = (_) async => throw MeError('Text unavailable');
    await enter(tester, number, submit: true);
    expect(find.text('Text unavailable'), findsOneWidget);
    me.asking = server;
    await enter(tester, number, submit: true);
    await enter(tester, '23456', submit: true);
    expect(me.number, isNull);
    await enter(tester, '234567');
    expect(me.number, number);
    expect(requests.last, {'dir': 'code', 'p': 'phone', 'handle': number, 'code': '234567'});
    await tester.pump(const Duration(seconds: 4));
    await selectText(tester, 'Number');
    await selectText(tester, 'Copy number');
    expect(phone.copied, [number]);
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    await selectText(tester, 'Number');
    await selectText(tester, 'Remove verification');
    expect(requests.last, {'dir': 'unlink', 'p': 'phone'});
    expect(me.number, isNull);
  });

  for (final how in ['browser', 'blocked', 'unavailable']) {
    testWidgets('linking Telegram explains the result ($how)', (tester) async {
      await openProfile();
      interceptUrls(tester, opened: how == 'browser');
      if (how == 'unavailable') me.asking = (_) async => throw MeError('Network unavailable');
      await pane(tester);
      await selectText(tester, 'Telegram');
      expect(urls, [if (how != 'unavailable') 'https://fixture.invalid/telegram']);
      expect(
        find.textContaining(switch (how) {
          'browser' => 'Sign in with Telegram in your browser',
          'blocked' => 'No browser could be opened',
          _ => 'Network unavailable',
        }),
        findsOneWidget,
      );
    });
  }

  testWidgets('linked handles can be copied, opened and unlinked without clearing other accounts', (tester) async {
    await openProfile(links: {'telegram': 'mossy', 'discord': 'robin'});
    interceptUrls(tester);
    await pane(tester);
    for (final action in ['Open profile', 'Copy handle', 'Unlink']) {
      await selectText(tester, 'Telegram');
      await selectText(tester, action);
    }
    expect(phone.copied, ['mossy']);
    expect(urls, ['https://t.me/mossy']);
    expect(me.links, {'discord': 'robin'});
    expect(requests.last, {'dir': 'unlink', 'p': 'telegram'});
  });

  testWidgets('pasted handles keep only valid, unique names and open their own watch list', (tester) async {
    await openProfile();
    interceptUrls(tester);
    await pane(tester);
    await selectText(tester, 'Add handles');
    expectPage(tester, AddWatchScreen, 'me/watch-add');
    await press(tester, find.bySemanticsLabel('On Telegram'));
    await enter(tester, '@Cat cat @Sparrow bad!');
    await press(tester, find.textContaining('Watch for ').last);
    expect(me.watch.map((w) => w.handle), ['cat', 'sparrow']);
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    await selectText(tester, 'Telegram');
    expectPage(tester, WatchListScreen, 'me/watch-list');
    await selectText(tester, '@cat');
    await selectText(tester, 'Open profile');
    expect(urls, ['https://t.me/cat']);
    await selectText(tester, '@cat');
    await selectText(tester, 'Stop watching for them');
    expect(me.watch.single.handle, 'sparrow');
    expect(find.text('@cat'), findsNothing);
  });

  testWidgets('Settings falls back to the username when the store build has no supported links', (tester) async {
    final store = await openProfile();
    store.set('me_username', 'matt');
    StoreBuild.testAs(true);
    addTearDown(() => StoreBuild.testAs(null));
    expect(meSummary(model), 'Link your accounts');
    me.ways = {};
    expect(meSummary(model), '@matt');
  });

  testWidgets('a long watch list says how many were left off the page', (tester) async {
    await openProfile(watch: List.generate(407, (i) => 'telegram:handle$i'));
    expect(meSummary(model), 'Link your accounts');
    expect(friendsSummary(model), 'Watching for 407');
    await drawSettings(tester, WatchListScreen(network: networkOf('telegram')));
    await tester.fling(find.byType(ListView).first, const Offset(0, -50000), 10000);
    await settle(tester);
    expect(find.text('And 7 more.'), findsOneWidget);
  });

  testWidgets('joined handles carry their network to the profile, clipboard and stop-watching menu', (tester) async {
    final store = await openProfile(
      watch: ['telegram:alice'],
      joined: [
        {'p': 'telegram', 'h': 'alice', 'at': DateTime.now().millisecondsSinceEpoch, 'seen': false},
      ],
    );
    expect(me.watch.single, const Watched('telegram', 'alice'));
    expect(me.unseen, 1);
    interceptUrls(tester);
    await pane(tester);
    for (final action in ['Open their Telegram profile', 'Copy handle', 'Stop watching for them']) {
      await press(tester, find.textContaining('Telegram · joined'));
      await selectText(tester, action);
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
    }
    expect(urls, ['https://t.me/alice']);
    expect(phone.copied, ['alice']);
    expect(me.joined, isEmpty);
    expect(me.watch, isEmpty);
    expect(me.unseen, 0);
    expect(store.kept['me_joined'], '[]');
    expect(store.kept['me_watch'], '[]');
  });

  testWidgets('importing follows handles an error, adds fresh names and deduplicates a second import', (tester) async {
    await openProfile(links: {'github': 'dev'});
    final original = me.asking;
    await pane(tester);
    me.asking = (_) async => throw MeError('Import failed');
    const label = 'Bring in who I follow on GitHub';
    await selectText(tester, label);
    expect(find.text('Import failed'), findsOneWidget);
    me.asking = original;
    await selectText(tester, label);
    expect(me.watch.single.handle, 'a-person');
    await selectText(tester, label);
    expect(me.watch, hasLength(1));
    expect(requests, hasLength(2));
  });

  for (final offline in [true, false]) {
    testWidgets('clearing linked details removes the local list even when offline ($offline)', (tester) async {
      await openProfile(links: {'github': 'dev'}, watch: ['github:user'], listed: true);
      if (offline) me.asking = (_) async => throw MeError('Offline');
      await pane(tester);
      await selectText(tester, 'Clear linked details and watch list');
      expect(me.links, isNotEmpty);
      await selectText(tester, 'Remove everything');
      expect(me.links, isEmpty);
      expect(me.watch, isEmpty);
      expect(me.listed, isFalse);
      expect(find.textContaining(offline ? 'Cleared on this' : 'Removed'), findsOneWidget);
    });
  }

  testWidgets('a paired computer can retry a failed identity handover and points verification to the phone', (tester) async {
    await openProfile();
    Sms.calls = _Phone();
    DeskHandover.state.value = (phase: 'failed', problem: 'No response');
    var retried = 0;
    DeskHandover.retry = () => retried++;
    await pane(tester, profile: true);
    await selectText(tester, 'Become the same you as your phone');
    expect(retried, 1);
    await pane(tester);
    expect(find.textContaining('Accounts are linked on your phone'), findsOneWidget);
  });

  for (final incoming in [false, true]) {
    testWidgets('Me lists the right friend count and opens the friends page (incoming: $incoming)', (tester) async {
      await openProfile();
      Buddies.instance.all = [Buddy(username: 'jo', id: 'ab' * 16, key: '', state: incoming ? 'invited' : 'yes')];
      await pane(tester, profile: true);
      expect(find.text(incoming ? '1 asked you' : '1 friend'), findsOneWidget);
      await selectText(tester, 'Friends');
      expect(find.byType(BuddiesScreen), findsOneWidget);
      await popPage(tester);
      await selectText(tester, 'Choose a username');
      expect(profileEditorOpen.value, isTrue);
      await popPage(tester);
    });
  }
}
