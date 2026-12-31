// The account pages worked by hand (lib/ui/account/account_screens.dart): signing up, the recovery words, signing in, another
// device's approval, signing out and deleting. Only the answers of the services underneath are made up.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/account/strangers.dart';
import 'package:ghost_messaging/desktop/own_calls.dart';
import 'package:ghost_messaging/me/me.dart' show MemoryMeStore;
import 'package:uplink_crypto/crypto.dart' show NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/net/move_statement.dart';
import 'package:ghost_messaging/net/moves.dart';
import 'package:ghost_messaging/net/net.dart' show Net;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/ui/account/account_screens.dart';
import 'package:ghost_messaging/ui/account/computers.dart' show PairButton;
import 'package:ghost_messaging/ui/account/handover_screens.dart';

import '../../support/list_harness.dart';
import '../../support/settings_actions.dart';

final _address = '0x${'cd' * 20}';
final _words = List.generate(12, (i) => 'sample${i + 1}');

class _Restored extends Fake implements AccountRestore {
  @override
  String get address => _address;
}

class _Phone extends Fake implements DeskOwnCalls {
  @override
  ({String address, String username}) get phoneAccount => (address: '0x${'ef' * 20}', username: 'maya');

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => null;
}

class _Strangers extends StrangerDevices {
  _Strangers() : super(MemoryMeStore());
  @override
  List<Stranger> get warned => [Stranger(hub: 'af' * 16, first: 100, last: 200, firstMade: 100, made: 150, warnedAt: 250)];
}

/// Only the result of each service operation is simulated. The pages, their
/// transitions, form validation, clipboard and account warnings run together.
class _Session extends Account {
  _Session()
    : super(
        relay: HubAccountRelay(),
        port: SmsAccountPort(),
        store: MemoryMeStore(),
        profiles: AppAccountProfiles(home: '/unused'),
      );
  final registered = <(AccountDraft, String)>[];
  final logins = <(String, bool)>[];
  final removed = <bool>[];
  final texts = <(String, String)>[];

  @override
  Future<void> textCode(String username, String number) async => texts.add((username, number));
  late final answer = Completer<bool?>();
  late final made = Completer<bool>();
  final replies = <Object>[];
  final responded = <bool>[];
  bool fail = false;
  int started = 0, reopened = 0, deleted = 0, challenged = 0;

  @override
  List<SignInAsk> asks = [];

  @override
  AccountDraft draft() => AccountDraft(_words, _address);

  @override
  Future<bool> create(AccountDraft draft, String password) async {
    registered.add((draft, password));
    if (fail) throw AccountError('Could not save backup');
    return made.future;
  }

  @override
  Future<bool> restart() async {
    reopened++;
    return false;
  }

  @override
  Future<List<AccountDevice>> devices({AccountKeys? keys}) async => [];

  @override
  Future<void> answerAsk(SignInAsk ask, bool ok) async => responded.add(ok);

  @override
  Future<void> wasntMe() async {
    challenged++;
    if (fail) throw AccountError('Could not send warning');
  }

  @override
  Future<bool?> deleteAccount() async {
    deleted++;
    return fail ? null : false;
  }

  @override
  Future<bool> signOut({bool everything = false}) async {
    removed.add(everything);
    return false;
  }

  @override
  Future<AccountRestore> signInWithPassword(
    String username,
    String password, {
    String? number,
    String? code,
    bool approve = false,
    bool autoText = false,
  }) async {
    logins.add((username, approve));
    if (replies.isNotEmpty) throw replies.removeAt(0);
    return _Restored();
  }

  @override
  Future<bool?> answered(String req, {Duration? within}) => answer.future;

  @override
  Future<bool> wouldChangeIdentity(AccountRestore restore) async => true;

  @override
  Future<bool> finish(AccountRestore restore, {String? password}) async {
    started++;
    return false;
  }
}

void main() {
  late _Session session;
  late ListPhone phone;
  final initial = Sms.calls;

  setUp(() {
    phone = ListPhone([])..install();
    session = _Session();
    Account.instance = session;
  });

  tearDown(() {
    Account.instance = null;
    StrangerWatch.instance = null;
    Sms.calls = initial;
    Sms.standalone = Sms.browser = false;
  });

  Future<void> settings(WidgetTester tester, {bool signedIn = true, String? operatingSystem}) async {
    if (signedIn) session.store.set('acct_address', _address);
    await drawSettings(
      tester,
      Builder(
        builder: (context) => SingleChildScrollView(child: accountSection(context, operatingSystem: operatingSystem)),
      ),
    );
  }

  testWidgets('account creation validates both fields, checks the tapped order and retries a failed backup', (tester) async {
    await settings(tester, signedIn: false);
    await selectText(tester, 'Create an account');
    await selectText(tester, 'Next');
    expect(find.textContaining('A password is at least'), findsOneWidget);
    const pass = 'this is a local test fixture';
    await tester.enterText(find.byType(EditableText).first, pass);
    await selectText(tester, 'Next');
    expect(find.textContaining('not the same'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).last, pass);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.byType(RecoveryWordsGrid), findsOneWidget);
    await press(tester, keyed('words-written'));
    await selectText(tester, 'See the words again');
    expect(tester.widget<RecoveryWordsGrid>(find.byType(RecoveryWordsGrid)).words, _words);
    expect(session.registered, isEmpty);
    await press(tester, keyed('words-written'));
    await selectText(tester, _words.last);
    expect(find.textContaining('Start again from there'), findsOneWidget);
    for (final word in _words) {
      await selectText(tester, word);
    }
    expect(find.text('12 of 12'), findsOneWidget);
    session.fail = true;
    await selectText(tester, 'Create my account');
    expect(find.text('Could not save backup'), findsOneWidget);
    session.fail = false;
    await selectText(tester, 'Create my account');
    expect(find.text('Sealing your backup…'), findsOneWidget);
    expect(session.registered, hasLength(2));
    expect(session.registered.last.$1.words, _words);
    expect(session.registered.last.$2, pass);
    session.made.complete(true);
    await settle(tester);
    await selectText(tester, 'Copy address');
    expect(phone.copied, [_address]);
    await tester.pump(const Duration(seconds: 4));
    await selectText(tester, 'Start Uplink as your account');
    expect(session.reopened, 1);
    expect(find.byType(RestartScreen), findsOneWidget);
  });

  testWidgets('typing the three requested words enables creation immediately and clearing one disables it', (tester) async {
    await drawSettings(tester, const CreateAccountScreen(step: CreateStep.confirm));
    await selectText(tester, 'Type three of them instead');
    final labels = tester
        .widgetList<Text>(find.byType(Text))
        .map((e) => e.data ?? '')
        .where((s) => RegExp(r'^Word \d+$').hasMatch(s))
        .toList();
    expect(labels, hasLength(3));
    final submit = find.widgetWithText(PairButton, 'Create my account');
    bool enabled() => tester.widget<PairButton>(submit).onPressed != null;
    expect(enabled(), isFalse);
    for (final (i, label) in labels.indexed) {
      await tester.enterText(find.byType(EditableText).at(i), ' SAMPLE${label.split(' ').last} ');
      await settle(tester);
    }
    expect(enabled(), isTrue);
    await tester.enterText(find.byType(EditableText).last, '');
    await settle(tester);
    expect(enabled(), isFalse);
    expect(session.registered, isEmpty);
    await selectText(tester, 'Tap all twelve instead');
    expect(find.text('0 of 12'), findsOneWidget);
  });

  testWidgets('Android opens the handover scanner and explains camera refusal without approving anything', (tester) async {
    var scans = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'deskScan') {
        scans++;
        return {'denied': true};
      }
      return null;
    });
    await settings(tester, operatingSystem: 'android');
    expect(keyed('account-delete'), findsNothing);
    await press(tester, keyed('account-new-device'));
    expect(scans, 1);
    expect(find.byType(HandoverApproveScreen), findsOneWidget);
    expect(find.textContaining('camera was refused'), findsOneWidget);
    expect(session.responded, isEmpty);
  });
  for (final system in ['android', 'ios']) {
    testWidgets('a paired $system client cannot delete or transfer its phone account', (tester) async {
      Sms.calls = _Phone();
      await settings(tester, operatingSystem: system);
      expect(keyed('account-delete'), findsNothing);
      expect(keyed('account-new-device'), findsNothing);
    });
  }
  testWidgets('the store confirmation omits wallet details after creating the account', (tester) async {
    StoreBuild.testAs(true);
    addTearDown(() => StoreBuild.testAs(null));
    await drawSettings(tester, const CreateAccountScreen(step: CreateStep.confirm));
    await press(tester, keyed('skip-word-check'));
    session.made.complete(false);
    await settle(tester);
    expect(session.registered, hasLength(1));
    expect(find.text('Done'), findsOneWidget);
    expect(find.byType(AddressBlock), findsNothing);
    expect(find.text('Copy address'), findsNothing);
  });
  testWidgets('the browser and device expose their separate recovery and backup pages without revealing words', (tester) async {
    await settings(tester);
    await selectText(tester, 'Show recovery words');
    expectPage(tester, ShowWordsScreen, 'account/words');
    expect(find.byType(RecoveryWordsGrid), findsNothing);
    await popPage(tester);
    Sms.browser = true;
    await settings(tester);
    await selectText(tester, 'Update your backup');
    expectPage(tester, UpdateBackupScreen, 'account/backup');
    expect(find.byType(RecoveryWordsGrid), findsNothing);
  });
  for (final remote in [true, false]) {
    testWidgets('restart distinguishes a remote removal from signing out locally (remote: $remote)', (tester) async {
      session
        ..ended = true
        ..removedHere = remote;
      await drawSettings(tester, const RestartScreen());
      expect(
        find.textContaining(remote ? 'removed from your account from another device' : 'Everything of your account was deleted'),
        findsOneWidget,
      );
      expect(find.textContaining('Until then it stays offline'), findsOneWidget);
    });
  }
  testWidgets('keyboard submits only a valid phone number on a legacy verification step', (tester) async {
    await drawSettings(tester, const SignInScreen(username: 'maya', needsCode: true));
    final number = find.descendant(of: keyed('sign-in-number'), matching: find.byType(EditableText));
    await tester.enterText(number, '5');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(session.texts, isEmpty);
    expect(find.textContaining('country code'), findsOneWidget);
    await tester.enterText(number, '+1 555 010 0199');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(session.texts, [('maya', '+15550100199')]);
    expect(find.textContaining('ending in 0199'), findsOneWidget);
  });
  testWidgets('a non-default sign-in relay is named and an offline QR attempt can be retried and abandoned', (tester) async {
    final initial = Net.homeHub;
    addTearDown(() => Net.homeHub = initial);
    Net.homeHub = 'wss://chat.example.org/hub';
    expect(Net.instance.board, isNull);
    await drawSettings(tester, const SignInScreen(username: 'maya'));
    expectPage(tester, SignInScreen, 'account/sign-in');
    expect(find.descendant(of: keyed('sign-in-relay'), matching: find.textContaining('chat.example.org')), findsOneWidget);
    await selectText(tester, 'QR code');
    expect(find.text('Making a code'), findsOneWidget);
    await tester.pump(const Duration(seconds: 11));
    await settle(tester);
    expect(find.textContaining("relay server can't be reached"), findsOneWidget);
    await selectText(tester, 'Show a new code');
    expect(find.text('Making a code'), findsOneWidget);
    await selectText(tester, 'Username');
    await tester.pump(const Duration(seconds: 11));
    await settle(tester);
    expect(find.text('Show a new code'), findsNothing);
    expect(find.byType(EditableText), findsWidgets);
    expect(session.logins, isEmpty);
  });
  testWidgets('two submissions in one frame create only one account', (tester) async {
    await drawSettings(tester, const CreateAccountScreen(step: CreateStep.confirm));
    final skip = keyed('skip-word-check');
    await tester.tap(skip);
    await tester.tap(skip);
    await settle(tester);
    expect(session.registered, hasLength(1));
    session.made.complete(false);
    await settle(tester);
    expect(find.byType(AddressBlock), findsOneWidget);
  });

  testWidgets('sign-up lets someone postpone writing down the words without creating another account', (tester) async {
    await drawSettings(tester, const Text('Welcome'));
    final navigator = Navigator.of(tester.element(find.text('Welcome')));
    unawaited(
      navigator.push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => const CreateAccountScreen(step: CreateStep.words, made: true))),
    );
    await settle(tester);
    await press(tester, keyed('words-later'));
    expect(find.text('Welcome'), findsOneWidget);
    expect(session.registered, isEmpty);
  });

  testWidgets('writing down recovery words returns to the existing account', (tester) async {
    await drawSettings(tester, const Text('Welcome'));
    final navigator = Navigator.of(tester.element(find.text('Welcome')));
    unawaited(
      navigator.push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => const CreateAccountScreen(step: CreateStep.words, made: true))),
    );
    await settle(tester);
    await press(tester, keyed('words-written'));
    expect(find.text('Welcome'), findsOneWidget);
    expect(session.registered, isEmpty);
  });

  testWidgets('address, password, missing local listing and recent devices lead to the right account pages', (tester) async {
    session.unknownHere = true;
    session.store.set('history_note', 'Imported on this device');
    await settings(tester);
    await press(tester, find.bySemanticsLabel('Copy address'));
    expect(phone.copied, [_address]);
    await tester.pump(const Duration(seconds: 4));
    await press(tester, keyed('account-list-again'));
    expectPage(tester, ListHereAgainScreen, 'account/list-here');
    await popPage(tester);
    await selectText(tester, 'Change password');
    expectPage(tester, ChangePasswordScreen, 'account/password');
    await popPage(tester);
    await selectText(tester, 'Signed in on these devices');
    expectPage(tester, DevicesScreen, 'account/devices');
  });

  testWidgets('a pending account question can be answered again after the original prompt is closed', (tester) async {
    final req = 'ab' * 16;
    session.asks.add(SignInAsk(req: req, by: 'cd' * 16, name: 'Studio', platform: 'mac', at: DateTime.now()));
    await settings(tester);
    await press(tester, keyed('account-ask-$req'));
    await selectText(tester, 'Refuse');
    expect(session.responded, [false]);
  });

  testWidgets('the unknown device warning opens the matching device list', (tester) async {
    StrangerWatch.instance = StrangerWatch(
      devices: _Strangers(),
      siblings: () => null,
      here: () => '',
      listed: () => session.devices(),
      warn: (_) {},
    );
    await settings(tester);
    await press(tester, keyed('account-strangers'));
    expect(find.byType(DevicesScreen), findsOneWidget);
  });

  for (final fails in [false, true]) {
    testWidgets('disputing a recent account move reports its result (offline: $fails)', (tester) async {
      final original = Net.instance.id;
      final previous = Moves.instance;
      addTearDown(() {
        Net.instance.id = original;
        Moves.instance = previous;
      });
      final current = NetKeys.generate();
      Net.instance.id = current.id;
      final moves = Moves.instance = Moves();
      await moves.take(await MoveStatement.make(KeysSigner(current), KeysSigner(NetKeys.generate())));
      session.fail = fails;
      await settings(tester);
      await press(tester, keyed('account-moved'));
      expect(session.challenged, 0);
      await selectText(tester, "This wasn't me");
      expect(session.challenged, 1);
      expect(find.textContaining(fails ? 'Could not send warning' : 'check with you in person'), findsOneWidget);
    });

    testWidgets('deletion requires explicit confirmation and reports a failed request (offline: $fails)', (tester) async {
      session.fail = fails;
      await settings(tester, operatingSystem: 'ios');
      expect(keyed('account-new-device'), findsNothing);
      await press(tester, keyed('account-delete'));
      expect(session.deleted, 0);
      await selectText(tester, 'Delete my account');
      expect(session.deleted, 1);
      if (fails) {
        expect(find.textContaining("couldn't be deleted"), findsOneWidget);
      } else {
        expect(find.byType(RestartScreen), findsOneWidget);
      }
    });
  }

  for (final device in ['browser', 'standalone', 'phone']) {
    testWidgets('sign-out confirmation uses the $device scope and explains a manual restart', (tester) async {
      Sms.browser = device == 'browser';
      Sms.standalone = device == 'standalone';
      await settings(tester);
      if (Sms.browser) {
        await selectText(tester, 'Update your backup');
        expect(find.byType(UpdateBackupScreen), findsOneWidget);
        await popPage(tester);
      }
      await selectText(tester, Sms.browser ? 'Sign out of this browser' : 'Sign out of this device');
      expect(session.removed, isEmpty);
      await selectText(
        tester,
        Sms.browser
            ? 'Sign out and delete'
            : Sms.standalone
            ? 'Sign out and delete everything here'
            : 'Sign out',
      );
      expect(session.removed, [Sms.standalone]);
      expect(find.byType(RestartScreen), findsOneWidget);
    });
  }

  Future<void> submit(WidgetTester tester) async {
    final password = find.byType(EditableText).last;
    await tester.enterText(password, 'local only');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
  }

  for (final result in ['approved', 'refused', 'expired', 'cancelled']) {
    testWidgets('a sign-in waiting on another device is $result', (tester) async {
      session.replies.add(AccountNeedsApproval('request', '123 456', online: 1));
      await drawSettings(tester, const SignInScreen(username: 'maya'));
      await submit(tester);
      expect(keyed('sign-in-waiting'), findsOneWidget);
      if (result == 'cancelled') await selectText(tester, 'Stop waiting');
      session.answer.complete(result == 'expired' ? null : result != 'refused');
      await settle(tester);
      expect(session.logins, [('maya', false), if (result == 'approved') ('maya', true)]);
      expect(session.started, result == 'approved' ? 1 : 0);
      if (result == 'refused') expect(find.textContaining('was refused'), findsOneWidget);
      if (result == 'expired') expect(find.textContaining('None of your devices'), findsOneWidget);
      if (result == 'approved') expect(find.byType(RestartScreen), findsOneWidget);
    });
  }

  testWidgets('custom relay sign-in waits for explicit submission even with a complete code', (tester) async {
    final original = Net.homeHub;
    addTearDown(() => Net.homeHub = original);
    Net.homeHub = 'wss://chat.example.org/hub';
    session.replies.add(AccountNeedsCode(automatic: true));
    await drawSettings(tester, const SignInScreen(username: 'maya'));
    await submit(tester);
    final field = find.byType(EditableText);
    await tester.enterText(field, '123');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('Type the code from the text.'), findsOneWidget);
    await tester.enterText(field, '12345');
    await settle(tester);
    expect(session.logins, [('maya', false)]);
    await press(tester, find.text('Verify and sign in'));
    expect(session.started, 1);
  });

  testWidgets('keyboard submission of an incomplete verification code keeps the attempt local', (tester) async {
    session.replies.add(AccountNeedsCode(automatic: true));
    await drawSettings(tester, const SignInScreen(username: 'maya'));
    await submit(tester);
    await tester.enterText(find.byType(EditableText), '123');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('Verify and sign in'), findsNothing);
    expect(session.logins, [('maya', false)]);
    expect(session.started, 0);
    await tester.enterText(find.byType(EditableText), '123456');
    await settle(tester);
    expect(session.started, 1);
  });

  testWidgets('approval can replace a text and explains the wait if nobody is signed in', (tester) async {
    session.replies.addAll([AccountNeedsCode(approves: true), AccountMustWait(DateTime(2030, 4, 2))]);
    await drawSettings(tester, const SignInScreen(username: 'maya'));
    await submit(tester);
    await press(tester, keyed('sign-in-approve-instead'));
    expect(session.logins, [('maya', false), ('maya', true)]);
    expect(find.textContaining('No device is signed in'), findsOneWidget);
  });

  testWidgets('a paired computer asks before replacing its phone identity', (tester) async {
    Sms.calls = _Phone();
    await settings(tester, signedIn: false);
    await selectText(tester, 'Sign in to your Uplink account');
    expect(find.text('maya'), findsOneWidget);
    await submit(tester);
    expect(find.textContaining("isn't the account your phone is in"), findsOneWidget);
    expect(session.started, 0);
    await popPage(tester);
    expect(find.byType(SignInScreen), findsOneWidget);
    expect(session.started, 0);
    await submit(tester);
    await selectText(tester, 'Sign in anyway');
    expect(session.started, 1);
    expect(find.byType(RestartScreen), findsOneWidget);
  });

  testWidgets('a browser explains its lifetime and can return to account settings without signing in', (tester) async {
    Sms.browser = true;
    await settings(tester, signedIn: false);
    await selectText(tester, 'Sign in to an account');
    expect(find.textContaining('private window'), findsOneWidget);
    await press(tester, keyed('sign-in-return'));
    expect(find.byType(SignInScreen), findsNothing);
    expect(session.logins, isEmpty);
  });

  test('sign-in errors identify the custom relay including non-default ports', () {
    const hub = 'wss://chat.example.org:9443/hub';
    expect(noAccountWords(hub), contains('chat.example.org:9443'));
    expect(noBackupHereWords(hub), contains('chat.example.org:9443'));
    expect(signInRelayWords(hub), contains('chat.example.org'));
  });
}
