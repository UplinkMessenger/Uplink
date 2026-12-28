// The Start over pages (lib/ui/account/start_over_screens.dart), which give an account new keys after someone else had access.
// Checks each lock on the way in, and that a stop halfway says how far it got. See docs/security/compromise-recovery.md.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_lock/app_lock.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:ghost_messaging/ui/account/account_screens.dart' show RecoveryWordsGrid, RestartScreen;
import 'package:ghost_messaging/ui/common/common.dart' show push;
import 'package:ghost_messaging/ui/account/computers.dart' show PairButton;
import 'package:ghost_messaging/ui/account/start_over_screens.dart';
import 'package:ghost_relay/accounts.dart';
import 'package:ghost_relay/handles.dart';
import 'package:glacier/glacier.dart' show GlacierInput;

import '../../../tool/l10n.dart' as l10n;
import '../../account/account_flow_test.dart' show Device, FakeTexts;
import '../../support/list_harness.dart';

class _PreviewKeys extends Fake implements AccountKeys {}

class _PromptAccount extends Fake implements Account {
  final answer = Completer<AccountKeys>();
  int requests = 0;
  @override
  Future<AccountKeys> keysWith(String password) {
    requests++;
    return answer.future;
  }
}

class _RecoveryResult extends Recovery {
  _RecoveryResult(super.account, this.failure);
  final Object? failure;
  int starts = 0;
  @override
  Future<bool> begin(AccountDraft draft, String password) async {
    starts++;
    if (failure != null) throw failure!;
    return false;
  }
}

class _DevicePrompt extends AppLock {
  _DevicePrompt({this.usePin = false}) : super(timers: false);
  final bool usePin;
  final answer = Completer<bool>();
  int prompts = 0;
  @override
  bool get isSet => true;
  @override
  bool get biometric => !usePin;
  @override
  Future<bool> askCanBiometric() async => true;
  @override
  Future<bool> askBiometric(String reason) {
    prompts++;
    return answer.future;
  }

  @override
  Future<bool> check(String pin) {
    prompts++;
    return answer.future;
  }
}

/// Starting over's pages (lib/ui/account/start_over_screens.dart; docs/security/compromise-recovery.md, section 10).
void main() {
  late Device phone;
  late Recovery r;

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
    final handles = Handles(texts: FakeTexts())..load();
    phone = Device(Accounts(handles: handles), handles);
  });
  tearDown(() {
    r.dispose();
    Recovery.instance = null;
    Recovery.on = true;
    Words.instance.setForTest('en', const {});
  });

  /// A start over kept on [phone] as [state] says, read in.
  Future<void> kept(WidgetTester tester, Map<String, Object?> state) => tester.runAsync(() async {
        phone.secrets[Recovery.secretName] = jsonEncode({'v': 1, 'at': DateTime.now().millisecondsSinceEpoch, 'friends': [], 'circles': [], 'drive': {}, ...state});
        Recovery.instance = r = Recovery(phone.account);
        await r.start();
      });

  Future<void> use(WidgetTester t, String key) async {
    final button = find.byKey(ValueKey(key));
    await t.ensureVisible(button);
    await settle(t);
    await t.tap(button);
    await settle(t);
  }

  Future<void> lockPage(WidgetTester t, _DevicePrompt prompt) async {
    addTearDown(prompt.dispose);
    phone.store.set('acct_address', 'test-account');
    Account.instance = phone.account;
    addTearDown(() => Account.instance = null);
    Recovery.instance = r = Recovery(phone.account);
    await pumpScreen(t, await loadSheet(t), StartOverScreen(lock: prompt), AppState(), size: const Size(480, 1300));
    await settle(t);
    await use(t, 'start-over-go');
    if (prompt.usePin) {
      for (final digit in '5278'.split('')) {
        await use(t, 'pin-key-$digit');
      }
      await use(t, 'pin-submit');
    }
  }

  for (final pin in [false, true]) {
    testWidgets('the device prompt may finish after leaving Start over (PIN $pin)', (t) async {
      final prompt = _DevicePrompt(usePin: pin);
      await lockPage(t, prompt);
      expect(prompt.prompts, 1);
      await t.pumpWidget(const SizedBox());
      prompt.answer.complete(true);
      await settle(t);
      expect(t.takeException(), isNull);
      expect(r.underway, isFalse);
    });

    testWidgets('a denied device prompt stays on its original page (PIN $pin)', (t) async {
      final prompt = _DevicePrompt(usePin: pin);
      await lockPage(t, prompt);
      if (!pin) await use(t, 'start-over-go');
      prompt.answer.complete(false);
      await settle(t);
      expect(prompt.prompts, 1);
      expect(find.text('YOUR PASSWORD NOW'), findsNothing);
      if (pin) {
        expect(find.text("That PIN isn't right."), findsOneWidget);
      } else {
        expect(find.byKey(const ValueKey('start-over-go')), findsOneWidget);
      }
      expect(r.underway, isFalse);
      await t.pumpWidget(const SizedBox());
    });
  }

  for (final available in [true, false]) {
    testWidgets(
      'the current password prompt waits for a single result before displaying the draft (ready: $available)',
      (t) async {
        final account = _PromptAccount();
        Recovery.instance = r = Recovery(phone.account);
        Account.instance = account;
        addTearDown(() => Account.instance = null);
        await pumpScreen(
          t,
          await loadSheet(t),
          StartOverScreen(step: StartOverStep.lock, draft: phone.account.draft()),
          AppState(),
          size: const Size(520, 1250),
        );
        const screen = StartOverScreen();
        expect(screen.usagePage, 'settings/start-over');
        await t.enterText(find.byType(EditableText), 'example input');
        final next = find.text('Next');
        await t.tap(next);
        await t.tap(next);
        await settle(t);
        expect(account.requests, 1);
        expect(find.byKey(const ValueKey('start-over-written')), findsNothing);
        if (available) {
          account.answer.complete(_PreviewKeys());
        } else {
          account.answer.completeError(AccountError('Account unavailable'));
        }
        await settle(t);
        expect(find.byKey(const ValueKey('start-over-written')), available ? findsOneWidget : findsNothing);
        expect(find.text('Account unavailable'), available ? findsNothing : findsOneWidget);
        expect(r.underway, isFalse);
      },
    );
  }

  for (final outcome in ['restart', 'account message', 'unavailable']) {
    testWidgets('starting over shows the outcome returned by the local controller ($outcome)', (t) async {
      final result = _RecoveryResult(phone.account, switch (outcome) {
        'restart' => null,
        'account message' => AccountError('Unable to prepare this device'),
        _ => StateError('unavailable'),
      });
      Recovery.instance = r = result;
      await pumpScreen(
        t,
        await loadSheet(t),
        StartOverScreen(step: StartOverStep.password, draft: phone.account.draft()),
        AppState(),
        size: const Size(480, 1380),
      );
      for (final field in [find.byType(EditableText).first, find.byType(EditableText).last]) {
        await t.enterText(field, 'example only for this screen');
      }
      await use(t, 'start-over-make');
      expect(result.starts, 1);
      expect(find.byType(RestartScreen), outcome == 'restart' ? findsOneWidget : findsNothing);
      if (outcome != 'restart') {
        expect(
          find.textContaining(outcome == 'account message' ? 'Unable to prepare this device' : 'Nothing has changed'),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('start-over-make')), findsOneWidget);
      }
    });
  }

  for (final waiting in [true, false]) {
    testWidgets('Settings reports recovery progress before and after the relay responds (waiting: $waiting)', (
      t,
    ) async {
      await kept(t, {
        'step': 'switched',
        if (!waiting) 'relay': 'contested',
        'friends': ['a'],
        'friendsOf': 3,
        'drive': {'done': false},
      });
      await pumpScreen(
        t,
        await loadSheet(t),
        Builder(builder: startOverSection),
        AppState(),
        size: const Size(500, 1250),
      );
      expect(find.text(waiting ? 'Waiting for the relay server' : 'Friends told: 1 of 3'), findsOneWidget);
      await use(t, 'start-over-progress');
      expect(find.byType(StartOverProgressScreen), findsOneWidget);
      expect(find.textContaining('should check with you in person'), waiting ? findsNothing : findsOneWidget);
      await t.pumpWidget(const SizedBox());
      r.dispose();
      Recovery.instance = r = Recovery(phone.account);
    });
  }

  testWidgets('after the PIN, the current password is still required before a new draft', (t) async {
    final prompt = _DevicePrompt(usePin: true);
    await lockPage(t, prompt);
    prompt.answer.complete(true);
    await settle(t);
    expect(find.text('YOUR PASSWORD NOW'), findsOneWidget);
    expect(find.byType(EditableText), findsOneWidget);
    expect(find.byKey(const ValueKey('start-over-written')), findsNothing);
    expect(r.underway, isFalse);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('completed recovery can be dismissed from Settings after reading the result', (t) async {
    await kept(t, {
      'step': 'done',
      'relay': 'ok',
      'friendsOf': 0,
      'circlesOf': 0,
      'drive': {'done': true},
    });
    await pumpScreen(
      t,
      await loadSheet(t),
      Builder(builder: startOverSection),
      AppState(),
      size: const Size(480, 1200),
    );
    await settle(t);
    await use(t, 'start-over-progress');
    expect(find.byType(StartOverProgressScreen), findsOneWidget);
    expect(find.textContaining('Compare safety numbers'), findsWidgets);
    await t.tap(find.text('Done'));
    await settle(t);
    expect(find.byKey(const ValueKey('start-over-progress')), findsNothing);
    await use(t, 'start-over');
    expect(find.byType(StartOverScreen), findsOneWidget);
    await t.tap(find.text('Not now'));
    await settle(t);
    expect(find.byType(StartOverScreen), findsNothing);
  });

  testWidgets('offered in Settings › Security only while the switch is on', (tester) async {
    expect(Recovery.on, isTrue, reason: 'on for everyone (stage 4)');
    Recovery.on = false;
    Recovery.instance = r = Recovery(phone.account);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, Builder(builder: startOverSection), AppState());
    await settle(tester);
    expect(find.text('I think a device of mine was copied'), findsNothing);
    Recovery.on = true;
    await pumpScreen(tester, sheet, Builder(builder: startOverSection), AppState());
    await settle(tester);
    expect(find.text('I think a device of mine was copied'), findsOneWidget);
    expect(find.text('Start over with new keys'), findsOneWidget);
  });

  testWidgets('what it does, said first; not where this device isn\'t signed in', (tester) async {
    Recovery.instance = r = Recovery(phone.account);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const StartOverScreen(), AppState());
    await settle(tester);
    expect(find.textContaining('new keys shut them out of your account'), findsOneWidget);
    expect(find.text('Your computer will need to be paired again.'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('start-over-go')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const ValueKey('start-over-go')));
    await settle(tester);
    expect(find.text('Sign in to your account first.'), findsOneWidget);
  });

  void expectNumberedWords(WidgetTester tester, List<String> words) {
    final grid = find.byType(RecoveryWordsGrid);
    expect(grid, findsOneWidget);
    final labels = tester.widgetList<Text>(find.descendant(of: grid, matching: find.byType(Text))).toList();
    expect(labels, hasLength(words.length * 2));
    for (var i = 0; i < words.length; i++) {
      expect(labels[2 * i].data, '${i + 1}');
      // Keep generated words out of CI diagnostics if a position is wrong.
      expect(labels[2 * i + 1].data == words[i], isTrue, reason: 'Wrong word at position ${i + 1}');
    }
  }

  testWidgets('Start over retains both numbered positions when the first word repeats', (tester) async {
    Recovery.instance = r = Recovery(phone.account);
    final words = List.generate(12, (i) => i == 7 ? 'sample0' : 'sample$i');
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, StartOverScreen(step: StartOverStep.words, draft: AccountDraft(words, 'preview')), AppState());
    await settle(tester);
    expectNumberedWords(tester, words);
  });

  testWidgets('the new words shown, three of them checked, and a new password required, typed the same twice', (tester) async {
    Recovery.instance = r = Recovery(phone.account);
    final draft = phone.account.draft();
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, StartOverScreen(step: StartOverStep.words, draft: draft), AppState());
    await settle(tester);
    expectNumberedWords(tester, draft.words);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('start-over-written')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const ValueKey('start-over-written')));
    await settle(tester);
    expect(find.text('Check your words'), findsWidgets);
    await tester.scrollUntilVisible(find.text('Next'), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Next'));
    await settle(tester);
    expect(find.text('Those aren\'t the words in those places. Look at what you wrote down.'), findsOneWidget);
    final prompts = tester.widgetList<GlacierInput>(find.byType(GlacierInput)).map((field) => field.placeholder!).toList();
    expect(prompts, hasLength(3));
    for (final (i, prompt) in prompts.indexed) {
      final position = int.parse(prompt.split(' ').last);
      await tester.enterText(find.byType(EditableText).at(i), draft.words[position - 1]);
    }
    await tester.tap(find.text('Next'));
    await settle(tester);
    expect(find.text('Choose a new password'), findsWidgets);
    await settle(tester);
    final fields = find.byType(EditableText);
    await tester.enterText(fields.at(0), 'a new long password');
    await tester.enterText(fields.at(1), 'something else entirely');
    await tester.scrollUntilVisible(find.byKey(const ValueKey('start-over-make')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const ValueKey('start-over-make')));
    await settle(tester);
    expect(find.text('The two passwords are not the same.'), findsOneWidget);
  });

  testWidgets('begun, and the relay out of reach on the way: where it stands is shown, not that nothing has changed', (tester) async {
    late AccountDraft draft;
    await tester.runAsync(() async {
      await phone.claim('maya');
      await phone.account.create(phone.account.draft(), 'correct horse battery');
      draft = phone.account.draft();
    });
    Recovery.instance = r = Recovery(phone.account);
    // The new account put on the relay, and the answer to the device's listing lost.
    phone.answersLost.add('acct-devices');
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, Builder(builder: (context) => PairButton(label: 'Open', icon: Lucide.keyRound, onPressed: () => push<void>(context, (_) => StartOverScreen(step: StartOverStep.password, draft: draft)))), AppState());
    await settle(tester);
    await tester.tap(find.text('Open'));
    await settle(tester);
    await tester.enterText(find.byType(EditableText).at(0), 'a new long password');
    await tester.enterText(find.byType(EditableText).at(1), 'a new long password');
    await tester.scrollUntilVisible(find.byKey(const ValueKey('start-over-make')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const ValueKey('start-over-make')));
    for (var i = 0; i < 400 && find.byType(StartOverProgressScreen).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await settle(tester);
    expect(find.byType(StartOverProgressScreen), findsOneWidget);
    expect(find.textContaining('it goes on'), findsOneWidget);
    expect(find.textContaining('Nothing has changed'), findsNothing);
    expect(r.underway, isTrue);
    r.dispose();
    Recovery.instance = r = Recovery(phone.account);
  });

  testWidgets('while it goes on: each step ticked off as it is done', (tester) async {
    await kept(tester, {'step': 'switched', 'relay': 'ok', 'friends': ['a', 'b'], 'friendsOf': 3, 'circles': ['c'], 'circlesOf': 1, 'drive': {'copied': 4, 'of': 10}});
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const StartOverProgressScreen(), AppState());
    await settle(tester);
    expect(find.text('Starting over with new keys'), findsWidgets);
    expect(find.text('Friends told: 2 of 3'), findsOneWidget);
    expect(find.text('Circles: 1 of 1'), findsOneWidget);
    expect(find.text('Files copied: 4 of 10'), findsOneWidget);
    expect(find.textContaining('You can leave this page'), findsOneWidget);
  });

  testWidgets('done, and contested: friends are asked to check in person', (tester) async {
    await kept(tester, {'step': 'done', 'relay': 'beaten', 'friendsOf': 0, 'circlesOf': 0, 'computers': true, 'drive': {'done': true}});
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const StartOverProgressScreen(), AppState());
    await settle(tester);
    expect(find.text('You\'ve started over'), findsWidgets);
    expect(find.textContaining('Ask your friends to check in person which keys are yours.'), findsOneWidget);
  });

  for (final lang in ['ar', 'fa', 'he', 'ur']) {
    testWidgets('$lang: drawn right to left, translated, nothing cut off', (tester) async {
      await kept(tester, {'step': 'switched', 'relay': 'ok', 'friends': ['a'], 'friendsOf': 2, 'circlesOf': 0, 'drive': {}});
      final en = l10n.readArb(File('assets/l10n/app_en.arb')), there = l10n.readArb(File('assets/l10n/app_$lang.arb'));
      Words.instance.setForTest(lang, {for (final e in there.entries) if (en[e.key] != null) en[e.key]!: e.value});
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const Directionality(textDirection: TextDirection.rtl, child: StartOverProgressScreen()), AppState());
      await settle(tester);
      final words = 'Friends told: {n} of {total}'.tf({'n': 1, 'total': 2});
      expect(words, isNot(contains('Friends told')));
      final line = find.text(words);
      expect(line, findsOneWidget);
      final row = find.ancestor(of: line, matching: find.byType(Row)).first;
      final icon = find.descendant(of: row, matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'AppIcon'));
      expect(tester.getCenter(icon.first).dx, greaterThan(tester.getRect(line).right - 1), reason: 'the tick on the reading side');
      expect(tester.takeException(), isNull);
    });
  }
}
