import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_lock/app_lock.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/app_lock_ui.dart';

import 'app_lock_test.dart' show FakeDevice, MemoryStore;
import 'support/list_harness.dart';

class _Account extends Fake implements Account {
  final requests = <bool>[];
  final reply = Completer<bool>();
  @override
  Future<bool> signOut({bool everything = false}) {
    requests.add(everything);
    return reply.future;
  }
}

class _WaitingLock extends AppLock {
  _WaitingLock() : super(timers: false);
  @override
  Duration wait = const Duration(seconds: 2);
}

class _SecondStep extends AppLock {
  _SecondStep() : super(timers: false);

  final devicePrompt = Completer<bool>();
  int prompts = 0;

  @override
  bool get second => true;
  @override
  Duration wait = Duration.zero;

  @override
  Future<bool> unlockWithKey() {
    prompts++;
    return devicePrompt.future;
  }

  @override
  Future<bool> turnOnCode(String secret, String typed) async => throw StateError('Storage is read only');
}

class _Settings extends MemoryStore {
  bool writable = true;
  @override
  Future<void> write(String value) async {
    if (!writable) throw StateError('Device cannot save changes');
    await super.write(value);
  }
}

class _Prompt extends AppLock {
  _Prompt(this.problem, this.writeFails) : super(timers: false);
  final String? problem;
  final bool writeFails;
  final requested = <String>[];
  @override
  String? get keyError => problem;
  @override
  Future<LockKey?> addKey(String name, {String userName = 'Uplink'}) async {
    requested.add(name);
    if (writeFails) throw StateError('Cannot save');
    return null;
  }
}

void main() {
  late _Settings settings;
  late AppLock lock;
  setUp(() async {
    settings = _Settings();
    lock = AppLock(
      store: settings,
      platform: FakeDevice(can: true, gives: true),
      timers: false,
      hasher: PinHash.here,
      memoryKiB: 16,
      passes: 1,
    );
    await lock.load();
    ListPhone([]).install();
  });
  tearDown(() => lock.dispose());

  Future<void> mount(WidgetTester t, Widget page) async {
    await pumpScreen(t, await loadSheet(t), page, AppState(), size: const Size(480, 1300));
    await settle(t);
  }

  Future<void> press(WidgetTester t, String key) async {
    final f = find.byKey(ValueKey(key));
    await t.ensureVisible(f);
    await t.tap(f);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('a confirmation opened during a wait resumes without reopening the page', (t) async {
    final waiting = _WaitingLock();
    addTearDown(waiting.dispose);
    await mount(t, PinSetScreen(lock: waiting, mode: PinSetMode.ask));
    expect(find.textContaining('Too many wrong tries'), findsOneWidget);
    expect(t.widget<PinPad>(find.byType(PinPad)).enabled, isFalse);
    waiting.wait = Duration.zero;
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Enter your PIN now'), findsOneWidget);
    expect(t.widget<PinPad>(find.byType(PinPad)).enabled, isTrue);
    await close(t);
  });

  testWidgets('a delayed device prompt shows one pending action and handles cancellation', (t) async {
    final fixture = _SecondStep()..canKey = true;
    addTearDown(fixture.dispose);
    await mount(t, AppLockScreen(lock: fixture));
    await press(t, 'lock-key-again');
    expect(find.text('Waiting for your security key…'), findsOneWidget);
    await press(t, 'lock-key-again');
    expect(fixture.prompts, 1);
    fixture.devicePrompt.complete(false);
    await settle(t);
    expect(find.text('Touch your security key'), findsOneWidget);
    expect(find.byKey(const ValueKey('lock-second')), findsOneWidget);
    await close(t);
  });

  testWidgets('an unavailable device and a wait have distinct messages and disable the action', (t) async {
    final fixture = _SecondStep()..wait = const Duration(seconds: 2);
    addTearDown(fixture.dispose);
    await mount(t, AppLockScreen(lock: fixture));
    expect(find.textContaining('Too many wrong tries'), findsOneWidget);
    await press(t, 'lock-key-again');
    fixture.wait = Duration.zero;
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining("can't reach a security key right now"), findsOneWidget);
    await press(t, 'lock-key-again');
    expect(fixture.prompts, 0);
    await close(t);
  });

  testWidgets('a storage failure leaves the setup form usable', (t) async {
    final fixture = _SecondStep();
    addTearDown(fixture.dispose);
    await mount(t, AuthenticatorSetupScreen(lock: fixture, who: 'Test device'));
    t.widget<PinPad>(find.byType(PinPad)).onSubmit('000000');
    await settle(t);
    expect(find.text("That couldn't be kept on this device. Nothing changed."), findsOneWidget);
    expect(t.widget<PinPad>(find.byType(PinPad)).enabled, isTrue);
    expect(fixture.hasCode, isFalse);
    await close(t);
  });

  testWidgets('a failed device write resets PIN setup to the first step', (t) async {
    settings.writable = false;
    await mount(t, PinSetScreen(lock: lock, mode: PinSetMode.set));
    Future<void> submit() async {
      for (final label in ['1', '2', '3', '4']) {
        await t.tap(find.byKey(ValueKey('pin-key-$label')));
        await t.pump();
      }
      await press(t, 'pin-submit');
    }

    await submit();
    expect(find.text('Type it again'), findsOneWidget);
    await submit();
    expect(find.text("The PIN couldn't be kept on this device. Nothing changed."), findsOneWidget);
    expect(settings.value, isNull);
    settings.writable = true;
    await submit();
    expect(find.text('Type it again'), findsOneWidget);
    expect(settings.value, isNull);
    await close(t);
  });

  for (final refused in [false, true]) {
    testWidgets('authenticator setup reports the device clipboard response (refused $refused)', (t) async {
      var calls = 0;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          calls++;
          if (refused) throw PlatformException(code: 'unavailable');
        }
        return null;
      });
      await mount(t, AuthenticatorSetupScreen(lock: lock, who: 'Test device'));
      await press(t, 'lock-code-copy');
      expect(calls, 1);
      expect(find.text('Copied'), refused ? findsNothing : findsOneWidget);
      if (refused) expect(find.text("Couldn't copy to the clipboard"), findsOneWidget);
      await close(t);
    });
  }

  for (final success in [false, true]) {
    testWidgets('standalone recovery asks twice and submits just once (completed $success)', (t) async {
      final old = Sms.standalone;
      final account = _Account();
      Account.instance = account;
      Sms.standalone = true;
      addTearDown(() {
        Sms.standalone = old;
        Account.instance = null;
      });
      await lock.setPin('4821');
      lock.lockNow();
      await mount(t, AppLockGate(lock: lock, child: const Text('Home')));
      await press(t, 'lock-forgot');
      await press(t, 'lock-forgot-delete');
      expect(account.requests, isEmpty);
      await press(t, 'lock-forgot-back');
      expect(lock.locked, isTrue);
      await press(t, 'lock-forgot');
      expect(find.byKey(const ValueKey('lock-forgot-sure')), findsNothing);
      await press(t, 'lock-forgot-delete');
      final yes = find.byKey(const ValueKey('lock-forgot-sure'));
      await t.tap(yes);
      await t.tap(yes);
      await settle(t);
      expect(account.requests, [true]);
      expect(lock.locked, isTrue);
      if (success) {
        account.reply.complete(false);
      } else {
        account.reply.completeError(StateError('unavailable'));
      }
      await settle(t);
      expect(lock.locked, !success);
      expect(settings.value == null, success);
      if (!success) expect(find.text("That didn't work. Try again."), findsOneWidget);
      await close(t);
    });
  }

  for (final biometric in [true, false]) {
    testWidgets('unwritable preferences leave the saved and displayed lock settings intact (biometrics $biometric)', (
      t,
    ) async {
      await lock.setPin('4821');
      final previous = (lock.after, lock.biometric, settings.value);
      settings.writable = false;
      await mount(t, SingleChildScrollView(child: AppLockPane(lock: lock)));
      final f = biometric
          ? find.byWidgetPredicate((w) => w is GlacierSwitch && w.ariaLabel == appLockBioLabel())
          : find.text('1 hour');
      await t.tap(f);
      await settle(t);
      expect((lock.after, lock.biometric, settings.value), previous);
      expect(find.text("That couldn't be kept on this device. Nothing changed."), findsOneWidget);
      settings.writable = true;
      await t.tap(f);
      await settle(t);
      expect(biometric ? lock.biometric : lock.after == 3600, isTrue);
      expect(settings.value, isNot(previous.$3));
      await close(t);
    });
  }

  for (final (error, fails, message) in [
    (null, false, "The key wasn't added. Try again."),
    ('otherKey', false, "That's not a key added to this lock"),
    ('unexpected', false, "That key didn't check out. Try again."),
    (null, true, "That couldn't be kept on this device. Nothing changed."),
  ]) {
    testWidgets('device response leaves the name editable and explains the problem ($error, $fails)', (t) async {
      final prompt = _Prompt(error, fails);
      addTearDown(prompt.dispose);
      await mount(t, SecurityKeyNameScreen(lock: prompt));
      await t.enterText(find.byType(EditableText), '  Blue  ');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settle(t);
      expect(prompt.requested, ['Blue']);
      expect(find.text(message), findsOneWidget);
      expect(find.byKey(const ValueKey('lock-key-go')), findsOneWidget);
      await close(t);
    });
  }
}
