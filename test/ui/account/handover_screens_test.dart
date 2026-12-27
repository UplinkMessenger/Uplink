import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:uplink_crypto/account_crypto.dart';
import '../../account/old_handover.dart';
import 'package:ghost_messaging/app_lock/app_lock.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/ui/qr.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides;
import 'package:ghost_messaging/me/me.dart' show MemoryMeStore;
import 'package:ghost_messaging/ui/account/app_lock_ui.dart' show PinPad;
import 'package:ghost_messaging/ui/account/computers.dart' show PairingCode;
import 'package:ghost_messaging/ui/account/handover_screens.dart';
import 'package:glacier/glacier.dart';

import '../../app_lock/app_lock_test.dart' show FakeDevice, MemoryStore;
import '../../account/handover_test.dart' show End, Rooms, relay;

/// The two screens of signing in on a new device by scanning its code with a phone (GMFB-45;
/// lib/ui/account/handover_screens.dart), each against the other end in memory: the new device's code and digits, and the
/// phone's question, with the phone's lock answered by the test.

/// An account that keeps [kept] words (or none) and opens them with [password].
class FakeAccount extends Account {
  FakeAccount({this.kept, this.password = 'correct horse battery'}) : super(relay: HubAccountRelay(), port: SmsAccountPort(), store: MemoryMeStore(), profiles: AppAccountProfiles(home: '/nowhere'));
  final List<String>? kept;
  final String password;
  int keptAsked = 0, passwordAsked = 0;

  @override
  bool get signedIn => kept != null;

  @override
  Future<List<String>?> wordsForNewDevice() async {
    keptAsked++;
    return kept;
  }

  @override
  Future<List<String>> revealWords(String typed) async {
    passwordAsked++;
    if (typed != password) throw AccountError('That password isn\'t right.');
    return kept ?? words;
  }

  /// What the password opens where nothing is kept.
  static final words = AccountCrypto.newWords();
}

class _DelayedPrompt extends FakeDevice {
  _DelayedPrompt() : super(can: true);
  final answer = Completer<bool>();

  @override
  Future<bool> askBiometric(String reason) {
    asked++;
    return answer.future;
  }
}

class _UnavailableStorage extends FakeAccount {
  var available = false;
  _UnavailableStorage() : super(kept: FakeAccount.words);

  @override
  Future<List<String>?> wordsForNewDevice() async {
    if (!available) throw StateError('private storage error');
    return super.wordsForNewDevice();
  }
}

class _PasswordOnly extends FakeAccount {
  @override
  bool get signedIn => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Rooms rooms;
  late DateTime clock;
  late List<List<String>> got;
  DateTime now() => clock;

  setUp(() {
    rooms = Rooms();
    clock = DateTime(2026, 11, 23, 12);
    got = [];
  });

  AppLock lockOn(MemoryStore store, FakeDevice device) => AppLock(store: store, platform: device, now: now, memoryKiB: 16, passes: 1, timers: false, desktop: false);

  Future<void> show(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(412, 1400) * 2.0;
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final state = AppState();
    final sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
    installSettingsStyles(sheet);
    await tester.pumpWidget(AppScope(
      state: state,
      child: WidgetsApp(
        color: const Color(0xFF000000),
        pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
        builder: (context, child) => GlacierTheme(sheet: sheet, attrs: ghostAttrs(state, 'mobile'), child: InkOverrides(child: GlacierToastProvider(child: child!))),
        home: page,
      ),
    ));
    await settle(tester);
  }

  // --- the new device -------------------------------------------------------------------------------------------------

  Future<void> showPanel(WidgetTester tester) => show(tester, SingleChildScrollView(child: HandoverCodePanel(onWords: got.add, room: () => End(rooms), relay: relay, now: now)));
  String shownCode(WidgetTester tester) => tester.widget<QrView>(find.byKey(const ValueKey('handover-qr'))).data;
  HandoverPhone phoneFor(String code) => HandoverPhone(room: End(rooms), code: HandoverCode.parse(code)!, relay: relay, now: now);

  testWidgets('the new device shows a code with nothing of an account, then the phone\'s digits, then takes the words once', (tester) async {
    final words = AccountCrypto.newWords();
    await showPanel(tester);
    expect(find.text('Scan this with your phone'), findsOneWidget);
    final code = shownCode(tester);
    expect(HandoverCode.parse(code), isNotNull);
    expect(code, startsWith('GHOSTSIGNIN1:'));
    expect(code, endsWith(':$relay'));

    final phone = phoneFor(code);
    await phone.start();
    await settle(tester);
    expect(find.text('Does your phone show the same six digits?'), findsOneWidget);
    expect(find.byKey(const ValueKey('handover-qr')), findsNothing, reason: 'the code is not shown once a phone has answered');
    expect(tester.widget<PairingCode>(find.byType(PairingCode)).code, phone.digits);

    expect(phone.approve(words), isTrue);
    await settle(tester);
    expect(got, [words]);
    expect(find.text('Opening your account'), findsOneWidget);
    expect(phone.phase, HandoverPhase.done);
    expect(rooms.empty, isTrue);
    await close(tester);
  });

  testWidgets('leaving the new device\'s screen takes its code with it and tells the phone', (tester) async {
    await showPanel(tester);
    final phone = phoneFor(shownCode(tester));
    await phone.start();
    await settle(tester);
    expect(phone.ready, isTrue);
    await close(tester);
    await settle(tester);
    expect(phone.phase, HandoverPhase.refused);
    expect(phone.approve(AccountCrypto.newWords()), isFalse);
    expect(rooms.empty, isTrue);
    expect(got, isEmpty);
  });

  testWidgets('a code nobody scanned in two minutes is replaced by a new one; one a phone answered runs out', (tester) async {
    await showPanel(tester);
    final first = shownCode(tester);
    // Advance both clocks. The core now sets one alarm for expiry instead of ticking each second.
    clock = clock.add(Handover.lifetime);
    await tester.pump(Handover.lifetime);
    await settle(tester);
    final second = shownCode(tester);
    expect(second, isNot(first));
    // The old code's room has nobody in it.
    expect(rooms.membersOf(HandoverCode.parse(first)!.room), 0);

    final phone = phoneFor(second);
    await phone.start();
    await settle(tester);
    clock = clock.add(Handover.lifetime);
    await tester.pump(Handover.lifetime);
    await settle(tester);
    expect(find.text('That code ran out'), findsOneWidget);
    expect(find.byKey(const ValueKey('handover-qr')), findsNothing);
    await tester.tap(find.text('Show a new code'));
    await settle(tester);
    expect(shownCode(tester), isNot(second));
    phone.close();
    await close(tester);
  });

  testWidgets('the new device says so where the relay can\'t be reached', (tester) async {
    await show(tester, SingleChildScrollView(child: HandoverCodePanel(onWords: got.add, room: () => End(rooms, down: true), relay: relay, now: now)));
    expect(find.text('The relay server can\'t be reached'), findsOneWidget);
    expect(find.byKey(const ValueKey('handover-qr')), findsNothing);
    await close(tester);
  });

  testWidgets('opening a profile hides its QR and a failed open offers a fresh code', (tester) async {
    var busy = true, retried = false;
    String? problem;
    late StateSetter update;
    await show(tester, StatefulBuilder(builder: (context, setState) {
      update = setState;
      return SingleChildScrollView(
        child: HandoverCodePanel(
          onWords: got.add,
          room: () => End(rooms),
          relay: relay,
          now: now,
          busy: busy,
          problem: problem,
          onFresh: () => setState(() {
            retried = true;
            problem = null;
          }),
        ),
      );
    }));
    expect(find.text('Opening your account'), findsOneWidget);
    expect(find.byKey(const ValueKey('handover-qr')), findsNothing);
    update(() {
      busy = false;
      problem = 'Could not load this profile';
    });
    await settle(tester);
    expect(find.text('Not signed in'), findsOneWidget);
    expect(find.text(problem!), findsOneWidget);
    await tester.tap(find.text('Show a new code'));
    await settle(tester);
    expect(retried, isTrue);
    expect(HandoverCode.parse(shownCode(tester)), isNotNull);
    expect(got, isEmpty);
    await close(tester);
  });

  // --- the phone ------------------------------------------------------------------------------------------------------

  Future<HandoverNewDevice> newDevice() async {
    final d = HandoverNewDevice(room: End(rooms), relay: relay, onWords: got.add, now: now);
    await d.start();
    addTearDown(d.close);
    return d;
  }

  Future<void> showPhone(WidgetTester tester, HandoverNewDevice device, {required AppLock lock, required FakeAccount account, String? code}) =>
      show(tester, HandoverApproveScreen(code: code ?? device.codeText, room: () => End(rooms), lock: lock, account: account, relay: relay, now: now));

  testWidgets('a camera error can be retried, and a scan with no stored words asks for the password', (tester) async {
    final device = await newDevice();
    final lock = lockOn(MemoryStore(), FakeDevice(can: true, gives: true));
    await lock.load();
    final account = _PasswordOnly();
    var scans = 0;
    final phone = HandoverApproveScreen(
      room: () => End(rooms),
      lock: lock,
      account: account,
      relay: relay,
      now: now,
      scan: () async {
        if (++scans == 1) throw StateError('camera unavailable');
        return (text: device.codeText, denied: false);
      },
    );
    await show(tester, phone);
    expect(phone.usagePage, 'account/handover-approve');
    expect(find.text('The camera could not be opened.'), findsOneWidget);
    await tester.tap(find.text('Scan again'));
    await settle(tester);
    expect(scans, 2);
    expect(tester.widget<PairingCode>(find.byType(PairingCode)).code, device.digits);
    await tester.tap(find.byKey(const ValueKey('handover-yes')));
    await settle(tester);
    expect(account.keptAsked, 1);
    expect(find.text('Your password first'), findsOneWidget);
    expect(got, isEmpty);
    await close(tester);
  });

  testWidgets('dismissing the scanner returns to the page that opened it', (tester) async {
    var scans = 0;
    await show(tester, Builder(builder: (context) => GestureDetector(
      onTap: () => Navigator.of(context).push(PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => HandoverApproveScreen(scan: () async {
          scans++;
          return (text: null, denied: false);
        }),
      )),
      child: const Text('Scan a device'),
    )));
    await tester.tap(find.text('Scan a device'));
    await settle(tester);
    expect(scans, 1);
    expect(find.byType(HandoverApproveScreen), findsNothing);
    expect(find.text('Scan a device'), findsOneWidget);
    await close(tester);
  });

  for (final leave in [true, false]) {
    testWidgets('handover rejects late approval after ${leave ? "leaving the screen" : "the code expires"}', (tester) async {
      final device = await newDevice();
      final prompt = _DelayedPrompt();
      final lock = lockOn(MemoryStore(), prompt);
      await lock.load();
      final account = FakeAccount(kept: FakeAccount.words);
      await showPhone(tester, device, lock: lock, account: account);
      await tester.tap(find.byKey(const ValueKey('handover-yes')));
      await settle(tester);
      expect(prompt.asked, 1);
      if (leave) {
        await close(tester);
      } else {
        clock = clock.add(Handover.lifetime);
      }
      prompt.answer.complete(true);
      await settle(tester);
      expect(got, isEmpty);
      if (leave) {
        expect(device.phase, HandoverPhase.refused);
        expect(account.keptAsked, 0);
      } else {
        expect(find.text('That code ran out'), findsOneWidget);
        await close(tester);
        device.close();
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a late confirmation belongs only to the scan that opened the prompt', (tester) async {
    final first = await newDevice();
    final prompt = _DelayedPrompt();
    final lock = lockOn(MemoryStore(), prompt);
    await lock.load();
    final account = FakeAccount(kept: FakeAccount.words);
    late HandoverNewDevice second;
    await show(tester, HandoverApproveScreen(
      code: first.codeText,
      room: () => End(rooms),
      lock: lock,
      account: account,
      relay: relay,
      now: now,
      scan: () async => (text: second.codeText, denied: false),
    ));
    await tester.tap(find.byKey(const ValueKey('handover-yes')));
    await settle(tester);
    expect(prompt.asked, 1);
    await tester.tap(find.byKey(const ValueKey('handover-no')));
    await settle(tester);
    expect(first.phase, HandoverPhase.refused);
    second = await newDevice();
    await tester.tap(find.text('Scan again'));
    await settle(tester);
    expect(tester.widget<PairingCode>(find.byType(PairingCode)).code, second.digits);
    prompt.answer.complete(true);
    await settle(tester);
    expect(account.keptAsked, 0);
    expect(got, isEmpty);
    expect(second.phase, HandoverPhase.compare);
    await close(tester);
    await settle(tester);
    expect(second.phase, HandoverPhase.refused);
  });

  for (final cancel in [true, false]) {
    testWidgets('a new scan clears the password after the previous code ${cancel ? "was cancelled" : "expired"}', (tester) async {
      final first = await newDevice();
      final lock = lockOn(MemoryStore(), FakeDevice(can: false));
      await lock.load();
      final account = FakeAccount(kept: FakeAccount.words);
      late HandoverNewDevice second;
      await show(tester, HandoverApproveScreen(
        code: first.codeText,
        room: () => End(rooms),
        lock: lock,
        account: account,
        relay: relay,
        now: now,
        scan: () async => (text: second.codeText, denied: false),
      ));
      final approve = find.byKey(const ValueKey('handover-yes'));
      await tester.tap(approve);
      await settle(tester);
      final field = find.byType(EditableText);
      await tester.enterText(field, 'discard this draft');
      if (cancel) {
        await tester.tap(find.text('Cancel'));
      } else {
        clock = clock.add(Handover.lifetime);
        await tester.pump(Handover.lifetime);
      }
      await settle(tester);
      expect(first.phase, cancel ? HandoverPhase.refused : HandoverPhase.expired);
      second = await newDevice();
      await tester.tap(find.text('Scan again'));
      await settle(tester);
      await tester.tap(approve);
      await settle(tester);
      expect(tester.widget<EditableText>(field).controller.text, isEmpty);
      expect(account.passwordAsked, 0);
      expect(got, isEmpty);
      await close(tester);
      await settle(tester);
    });
  }

  testWidgets('handover keeps the approval open and allows a retry if local storage failed', (tester) async {
    final device = await newDevice();
    final prompt = FakeDevice(can: true, gives: true);
    final lock = lockOn(MemoryStore(), prompt);
    await lock.load();
    final account = _UnavailableStorage();
    await showPhone(tester, device, lock: lock, account: account);
    final approve = find.byKey(const ValueKey('handover-yes'));
    await tester.tap(approve);
    await settle(tester);
    expect(got, isEmpty);
    expect(find.text('That did not work.'), findsOneWidget);
    expect(find.textContaining('private storage error'), findsNothing);
    account.available = true;
    await tester.tap(approve);
    await settle(tester);
    expect(prompt.asked, 2);
    expect(got, [FakeAccount.words]);
    expect(find.text('Handed over'), findsOneWidget);
    await close(tester);
  });

  testWidgets('the phone shows the digits and the warning, asks its fingerprint on yes, and only then hands the words over', (tester) async {
    final words = AccountCrypto.newWords();
    final device = await newDevice();
    final finger = FakeDevice(can: true, gives: true);
    final lock = lockOn(MemoryStore(), finger);
    await lock.load();
    final account = FakeAccount(kept: words);
    await showPhone(tester, device, lock: lock, account: account);
    expect(find.text('Does the new device show the same six digits?'), findsOneWidget);
    expect(tester.widget<PairingCode>(find.byType(PairingCode)).code, device.digits);
    expect(find.textContaining('Never for a code someone else shows you or sends you'), findsOneWidget);
    // Nothing was asked of the account or the lock, and nothing sent, before the yes.
    expect(finger.asked, 0);
    expect(account.keptAsked, 0);
    expect(got, isEmpty);

    await tester.tap(find.byKey(const ValueKey('handover-yes')));
    await settle(tester);
    expect(finger.asked, 1);
    expect(account.keptAsked, 1);
    expect(got, [words]);
    expect(find.text('Handed over'), findsOneWidget);
    expect(device.phase, HandoverPhase.done);
    await close(tester);
    expect(rooms.empty, isTrue);
  });

  testWidgets('a fingerprint put away sends nothing: with no app lock, the account\'s password is asked instead', (tester) async {
    final words = AccountCrypto.newWords();
    final device = await newDevice();
    final finger = FakeDevice(can: true, gives: false);
    final lock = lockOn(MemoryStore(), finger);
    await lock.load();
    final account = FakeAccount(kept: words);
    await showPhone(tester, device, lock: lock, account: account);
    await tester.tap(find.byKey(const ValueKey('handover-yes')));
    await settle(tester);
    expect(finger.asked, 1);
    expect(account.keptAsked, 0);
    expect(got, isEmpty);
    expect(find.text('Your password first'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), 'not the password');
    await tester.tap(find.text('Sign it in'));
    await settle(tester);
    expect(find.text('That password isn\'t right.'), findsOneWidget);
    expect(got, isEmpty);

    await tester.enterText(find.byType(EditableText), account.password);
    await tester.tap(find.text('Sign it in'));
    await settle(tester);
    expect(got, [words]);
    expect(find.text('Handed over'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a phone with no lock of any kind asks the account\'s password, never the fingerprint', (tester) async {
    final device = await newDevice();
    final finger = FakeDevice(can: false);
    final lock = lockOn(MemoryStore(), finger);
    await lock.load();
    final account = FakeAccount(kept: AccountCrypto.newWords());
    await showPhone(tester, device, lock: lock, account: account);
    await tester.tap(find.byKey(const ValueKey('handover-yes')));
    await settle(tester);
    expect(finger.asked, 0);
    expect(find.text('Your password first'), findsOneWidget);
    expect(account.keptAsked, 0);
    expect(got, isEmpty);
    await close(tester);
    await settle(tester);
    expect(device.phase, HandoverPhase.refused, reason: 'left before anything was sent: a no');
  });

  testWidgets('with the app\'s lock set and no fingerprint switched on, its PIN is asked: a wrong one sends nothing', (tester) async {
    final words = AccountCrypto.newWords();
    final device = await newDevice();
    final finger = FakeDevice(can: true, gives: true);
    final store = MemoryStore();
    final first = lockOn(store, finger);
    await first.load();
    await first.setPin('4821');
    final lock = lockOn(store, finger);
    await lock.load();
    final account = FakeAccount(kept: words);
    await showPhone(tester, device, lock: lock, account: account);
    await tester.tap(find.byKey(const ValueKey('handover-yes')));
    await settle(tester);
    // The fingerprint is not the app lock's way in unless the person switched it on there.
    expect(finger.asked, 0);
    expect(find.byType(PinPad), findsOneWidget);

    Future<void> type(String pin) async {
      for (final d in pin.split('')) {
        await tester.tap(find.byKey(ValueKey('pin-key-$d')));
        await tester.pump();
      }
      await tester.tap(find.byKey(const ValueKey('pin-submit')));
      await settle(tester);
    }

    await type('4822');
    expect(find.text('That PIN isn\'t right.'), findsOneWidget);
    expect(got, isEmpty);
    expect(account.keptAsked, 0);
    await type('4821');
    expect(got, [words]);
    expect(find.text('Handed over'), findsOneWidget);
    await close(tester);
  });

  testWidgets('"They don\'t match" sends nothing and tells the new device no', (tester) async {
    final device = await newDevice();
    final finger = FakeDevice(can: true, gives: true);
    final lock = lockOn(MemoryStore(), finger);
    await lock.load();
    final account = FakeAccount(kept: AccountCrypto.newWords());
    await showPhone(tester, device, lock: lock, account: account);
    await tester.tap(find.byKey(const ValueKey('handover-no')));
    await settle(tester);
    expect(find.text('Nothing was sent'), findsOneWidget);
    expect(device.phase, HandoverPhase.refused);
    expect(finger.asked, 0);
    expect(account.keptAsked, 0);
    expect(got, isEmpty);
    await close(tester);
  });

  testWidgets('a code that is not a sign-in code, and a new device on another relay, are said plainly', (tester) async {
    final device = await newDevice();
    final lock = lockOn(MemoryStore(), FakeDevice());
    await lock.load();
    final account = FakeAccount(kept: AccountCrypto.newWords());
    await showPhone(tester, device, lock: lock, account: account, code: 'GHOSTPAIR1:abcdef');
    expect(find.textContaining('Scan it from Settings › Computers instead'), findsOneWidget);
    await close(tester);

    // A phone signed in to nothing has nothing to hand over, and joins no room.
    await showPhone(tester, device, lock: lock, account: FakeAccount(), code: device.codeText);
    expect(find.textContaining('isn\'t signed in to an Uplink account'), findsOneWidget);
    expect(device.phase, HandoverPhase.waiting);
    await close(tester);

    final elsewhere = HandoverCode(key: HandoverCode.parse(device.codeText!)!.key, secret: HandoverCode.parse(device.codeText!)!.secret, relay: 'wss://other.test/hub');
    await showPhone(tester, device, lock: lock, account: account, code: elsewhere.text);
    expect(find.text('That device is on another relay'), findsOneWidget);
    expect(find.textContaining('other.test'), findsOneWidget);
    await close(tester);
    device.close();
  });
}

/// Lets what the two ends said arrive and be drawn.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump();
  }
}

/// Takes the screen down, as leaving it does.
Future<void> close(WidgetTester tester) => tester.pumpWidget(const SizedBox());
