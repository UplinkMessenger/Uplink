import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/synced_sign_in.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/ui/qr.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/bluesky.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/mastodon.dart';
import 'package:ghost_messaging/inbox/matrix.dart';
import 'package:ghost_messaging/inbox/signal.dart';
import 'package:ghost_messaging/inbox/telegram.dart';
import 'package:ghost_messaging/inbox/whatsapp.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/inbox/inbox_signin_helper.dart';
import 'package:ghost_messaging/ui/inbox/inbox_signin_matrix.dart';
import 'package:ghost_messaging/ui/inbox/inbox_signin_whatsapp.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';

import '../support/list_harness.dart';

// Hold the handoff to each network in memory. No helper, accounts or real
// login links are needed to check how the screens move from step to step.
class _Phone implements SmsCalls {
  bool unavailable = false;
  bool approve = false;
  final links = <String>[];
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method != 'telegram') return null;
    final request = (arguments as Map)['what'] as Map;
    if (request['dir'] == 'status') {
      if (unavailable) throw StateError('offline');
      return {'ready': true, 'account': 'Demo'} as T;
    }
    expect(request['dir'], 'approve');
    links.add(request['link'] as String);
    if (!approve) throw PlatformException(code: 'failed', message: 'Declined by phone');
    return <String, dynamic>{} as T;
  }
}

class _Telegram extends Telegram {
  void rejectCode(String reason) {
    error = reason;
    advance(InboxStep.code);
  }

  @override
  int? codeDigits;
  @override
  InboxStep step = InboxStep.none;
  @override
  InboxState state = InboxState.signingIn;
  final fields = <String>[];
  int links = 0;
  int startedOver = 0;
  @override
  String? loginLink;
  @override
  Future<void> begin() async {}
  @override
  Future<void> startOver() async {
    startedOver++;
    advance(InboxStep.phone);
  }

  void advance(InboxStep to) {
    step = to;
    notifyListeners();
  }

  @override
  Future<void> sendPhone(String phone) async {
    fields.add(phone);
    advance(InboxStep.code);
  }

  @override
  Future<void> sendCode(String code) async {
    fields.add(code);
    advance(InboxStep.password);
  }

  @override
  Future<void> sendPassword(String password) async {
    fields.add(password);
    state = InboxState.ready;
    advance(InboxStep.none);
  }

  @override
  Future<String> askLoginLink() async {
    if (++links == 1) throw StateError('Code expired');
    return 'fixture-$links';
  }
}

class _Link extends Signal {
  @override
  InboxState state = InboxState.signingIn;
  @override
  String? get qr => 'local-fixture';
  @override
  Future<void> begin() async {}
  void linked() {
    state = InboxState.ready;
    notifyListeners();
  }
}

class _Server extends Mastodon {
  @override
  InboxState state = InboxState.signedOut;
  @override
  Future<String?> begin(String said) async => 'https://example.invalid/page';
  @override
  Future<void> sendCode(String code) async {
    expect(code, 'offline-code');
    state = InboxState.ready;
  }
}

class _Blue extends Bluesky {
  @override
  InboxState state = InboxState.signedOut;
  int submissions = 0;
  @override
  Future<void> signIn(String handle, String appPassword) async {
    expect(handle, 'demo.invalid');
    expect(appPassword, 'demo-field');
    submissions++;
    state = InboxState.ready;
  }

  int exits = 0;
  @override
  Future<void> signOut() async {
    exits++;
    state = InboxState.signedOut;
    notifyListeners();
  }
}

class _Matrix extends Matrix {
  @override
  InboxState state = InboxState.signedOut;
  @override
  String? plainServer;
  final attempts = <(String, bool)>[];
  final unlocks = <String>[];
  Completer<void>? waiting;
  final credentials = <(String, String, String)>[];
  @override
  Future<void> cancelBrowser() async {
    final pending = waiting;
    waiting = null;
    if (pending != null && !pending.isCompleted) pending.complete();
  }

  @override
  Future<void> signInWithPassword(String homeserver, String user, String password, {bool plain = false}) async {
    credentials.add((homeserver, user, password));
    state = InboxState.ready;
    notifyListeners();
  }

  @override
  Future<void> signInWithBrowser(
    String homeserver, {
    required Future<bool> Function(String url) open,
    bool plain = false,
  }) async {
    attempts.add((homeserver, plain));
    final pending = waiting;
    if (pending != null) {
      state = InboxState.signingIn;
      notifyListeners();
      await pending.future;
      state = InboxState.signedOut;
      notifyListeners();
      return;
    }
    plainServer = plain ? null : homeserver;
    if (plain) state = InboxState.ready;
    notifyListeners();
  }

  @override
  Future<void> unlock(String recoveryKey) async {
    unlocks.add(recoveryKey);
    if (unlocks.length == 1) throw StateError('Recovery phrase declined');
  }
}

class _WhatsApp extends WhatsApp {
  @override
  InboxState state = InboxState.signedOut;
  @override
  String? qr;
  @override
  String? pairCode;
  final requests = <String>[];
  @override
  Future<void> begin() async {
    state = InboxState.signingIn;
    qr = 'local-link-fixture';
    notifyListeners();
  }

  @override
  Future<String?> pairWithPhone(String phone) async {
    requests.add(phone);
    pairCode = 'ABCD-EFGH';
    notifyListeners();
    return pairCode;
  }

  void linked() {
    state = InboxState.ready;
    notifyListeners();
  }
}

class _Helper extends AccountHelper {
  _Helper() : super(xService);
  final submissions = <(String, String?, bool)>[];
  @override
  String? get error => submissions.isEmpty ? null : 'Offline approval declined';
  @override
  Future<bool> signIn(String pasted, {String? passcode, bool share = true}) async {
    submissions.add((pasted, passcode, share));
    notifyListeners();
    return false;
  }

  @override
  Future<bool> signInSynced(SyncedSignIn one, {String? passcode}) => signIn('${one.cookies}', passcode: passcode, share: false);
}

void main() {
  Future<ListPhone> launch(WidgetTester t, InboxNetwork network, {_Phone? paired}) async {
    final phone = ListPhone([])..install();
    if (paired != null) {
      final was = Sms.calls;
      Sms.calls = paired;
      addTearDown(() => Sms.calls = was);
    }
    Inbox.instance = Inbox.of([network]);
    addTearDown(() => Inbox.instance = null);
    addTearDown(network.dispose);
    final app = AppState();
    network.listStore = app;
    await pumpScreen(
      t,
      await loadSheet(t),
      const Center(child: Text('Settings fixture')),
      app,
      size: const Size(600, 1100),
    );
    openInboxSignIn(t.element(find.text('Settings fixture')), network);
    await settle(t);
    return phone;
  }

  Future<void> press(WidgetTester t, String label) async {
    final button = find.text(label).last;
    await t.ensureVisible(button);
    await t.tap(button);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  }

  testWidgets('Telegram clears each field between number, code and password, then returns to Settings', (t) async {
    final n = _Telegram()..codeDigits = 5;
    await launch(t, n);
    expect(find.byType(TelegramSignInScreen), findsOneWidget);
    n.advance(InboxStep.phone);
    await settle(t);
    await press(t, 'Use my phone number instead');
    final field = find.byType(EditableText);
    await t.enterText(field, '   ');
    await press(t, 'Send the code');
    expect(n.fields, isEmpty);
    for (final (value, action) in [('+15550100199', 'Send the code'), ('12345', 'Sign in'), ('sample', 'Sign in')]) {
      if (value == '12345') {
        expect(find.byKey(const ValueKey('otp-digit-4')), findsOneWidget);
        expect(find.byKey(const ValueKey('otp-digit-5')), findsNothing);
        await t.enterText(field, '1234');
        await settle(t);
        expect(n.fields, ['+15550100199']);
        await t.enterText(field, value);
        await settle(t);
      } else {
        await t.enterText(field, value);
        await press(t, action);
      }
      if (n.state != InboxState.ready) expect(t.widget<EditableText>(field).controller.text, isEmpty);
    }
    expect(n.fields, ['+15550100199', '12345', 'sample']);
    expect(find.byType(TelegramSignInScreen), findsNothing);
    await close(t);
  });

  testWidgets('Telegram hides the previous code error while editing a new attempt', (t) async {
    final n = _Telegram()..codeDigits = 5;
    await launch(t, n);
    n.rejectCode('That code expired');
    await settle(t);
    expect(find.text('That code expired'), findsOneWidget);
    await t.enterText(find.byType(EditableText), '12');
    await settle(t);
    expect(find.text('That code expired'), findsNothing);
    expect(n.fields, isEmpty);
    await close(t);
  });

  testWidgets('Telegram clears a replaced challenge and accepts a phrase with manual submission', (t) async {
    final n = _Telegram()..codeDigits = 5;
    await launch(t, n);
    n.advance(InboxStep.code);
    await settle(t);
    final field = find.byType(EditableText);
    await t.enterText(field, '1234');
    n.codeDigits = null;
    n.advance(InboxStep.code);
    await settle(t);
    expect(t.widget<EditableText>(field).controller.text, isEmpty);
    await t.enterText(field, 'a sample phrase');
    expect(n.fields, isEmpty);
    await press(t, 'Sign in');
    expect(n.fields, ['a sample phrase']);
    await close(t);
  });

  testWidgets(
    'Telegram explains an expired request and a refused approval, then hands only the current link to the phone',
    (t) async {
      final paired = _Phone();
      final n = _Telegram()..step = InboxStep.phone;
      NativeClient.overrideForTest = NativeClient.other;
      addTearDown(() => NativeClient.overrideForTest = null);
      await launch(t, n, paired: paired);
      expect(find.textContaining('signed in to Telegram as Demo'), findsOneWidget);
      await press(t, 'Approve on my phone');
      expect(find.text('Code expired'), findsOneWidget);
      expect(paired.links, isEmpty);
      await press(t, 'Approve on my phone');
      expect(find.text('Declined by phone'), findsOneWidget);
      paired.approve = true;
      await press(t, 'Approve on my phone');
      expect(paired.links, ['fixture-2', 'fixture-3']);
      expect(find.text('Declined by phone'), findsNothing);
      await close(t);
    },
  );

  testWidgets('Telegram keeps manual sign-in available when the paired phone cannot answer', (t) async {
    await launch(t, _Telegram()..step = InboxStep.elsewhere, paired: _Phone()..unavailable = true);
    expect(find.text('Approve on my phone'), findsNothing);
    await press(t, 'Use my phone number instead');
    expect(find.text('Send the code'), findsOneWidget);
    await close(t);
  });

  testWidgets('Telegram\'s code first on a computer: asked for once, renewed as it is, asked again where it failed, or the number', (t) async {
    final n = _Telegram();
    await launch(t, n);
    expect(n.links, 0);
    expect(find.textContaining('Link Desktop Device'), findsOneWidget);
    n.advance(InboxStep.phone);
    await settle(t);
    expect(n.links, 1);
    expect(find.text('Code expired'), findsOneWidget);
    await press(t, 'A new code');
    expect(n.links, 2);
    expect(find.byType(QrView), findsNothing);
    expect(find.text('Asking Telegram for a code…'), findsOneWidget);
    for (final link in ['tg://login?token=one', 'tg://login?token=two']) {
      n.loginLink = link;
      n.advance(InboxStep.elsewhere);
      await settle(t);
      expect(t.widget<QrView>(find.byType(QrView)).data, link);
    }
    expect(n.links, 2);
    await press(t, 'Use my phone number instead');
    expect(n.startedOver, 1);
    expect(find.byType(EditableText), findsOneWidget);
    await press(t, 'Scan a code instead');
    expect(n.links, 3);
    expect(find.byType(EditableText), findsNothing);
    // Scanned, and the account has a password.
    n.advance(InboxStep.password);
    await settle(t);
    expect(find.textContaining('two-step password'), findsOneWidget);
    expect(find.byKey(const ValueKey('telegram-by-number')), findsNothing);
    await close(t);
  });

  testWidgets('Bluesky rejects incomplete inputs and closes once a valid pair is accepted', (t) async {
    final n = _Blue();
    await launch(t, n);
    final fields = find.byType(EditableText);
    await t.enterText(fields.first, 'demo.invalid');
    await press(t, 'Sign in');
    expect(n.submissions, 0);
    await t.enterText(fields.last, 'demo-field');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    expect(n.submissions, 1);
    expect(find.byType(BlueskySignInScreen), findsNothing);
    await close(t);
  });

  testWidgets('Mastodon returns to Settings when the browser approval is accepted', (t) async {
    await launch(t, _Server());
    for (final text in ['example.invalid', 'offline-code']) {
      await t.enterText(find.byType(EditableText), text);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settle(t);
    }
    expect(find.byType(MastodonSignInScreen), findsNothing);
    await close(t);
  });

  testWidgets('a successful Signal link closes the code page', (t) async {
    final link = _Link();
    await launch(t, link);
    expect(find.byType(SignalLinkScreen), findsOneWidget);
    link.linked();
    await settle(t);
    expect(find.byType(SignalLinkScreen), findsNothing);
    await close(t);
  });

  testWidgets('WhatsApp requests a code only after consent, copies its letters and leaves once paired', (t) async {
    final n = _WhatsApp();
    final phone = await launch(t, n);
    expect(n.qr, isNull);
    await press(t, 'I understand, link WhatsApp');
    expect(n.qr, 'local-link-fixture');
    await press(t, 'Link with phone number instead');
    await t.enterText(find.byType(EditableText), '+15550100222');
    await press(t, 'Get a code');
    expect(n.requests, ['+15550100222']);
    expect(find.text('ABCD-EFGH'), findsOneWidget);
    await press(t, 'Copy the code');
    expect(phone.copied, ['ABCDEFGH']);
    n.linked();
    await settle(t);
    expect(find.byType(WhatsAppLinkScreen), findsNothing);
    await close(t);
  });

  testWidgets('Matrix can cancel a browser sign-in then submit a full user id without retyping its server', (t) async {
    final n = _Matrix();
    final pending = n.waiting = Completer<void>();
    await launch(t, n);
    await press(t, 'Sign in with your browser');
    expect(find.text('Waiting for your browser…'), findsOneWidget);
    expect(n.state, InboxState.signingIn);
    await press(t, 'Stop waiting');
    expect(pending.isCompleted, isTrue);
    expect(n.state, InboxState.signedOut);
    expect(find.text('Sign in with your browser'), findsOneWidget);
    final fields = find.byType(EditableText);
    await t.enterText(fields.at(1), '@reader:example.invalid');
    await t.enterText(fields.last, 'test value');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    expect(n.credentials, [('@reader:example.invalid', '@reader:example.invalid', 'test value')]);
    expect(n.attempts, hasLength(1));
    expect(n.state, InboxState.ready);
    expect(find.text('test value'), findsNothing);
    await close(t);
  });

  testWidgets('Matrix browser sign-in requires consent on an insecure server and lets a failed recovery be retried', (
    t,
  ) async {
    final n = _Matrix();
    await launch(t, n);
    await t.enterText(find.byType(EditableText).first, 'example.invalid');
    await press(t, 'Sign in with your browser');
    expect(n.attempts, [('example.invalid', false)]);
    await press(t, 'Not now');
    expect(n.state, InboxState.signedOut);
    await press(t, 'Sign in with your browser');
    await press(t, 'Sign in anyway');
    expect(n.attempts, [('example.invalid', false), ('example.invalid', false), ('example.invalid', true)]);
    await press(t, 'Unlock');
    expect(n.unlocks, isEmpty);
    await t.enterText(find.byType(EditableText), 'fixture-a');
    await press(t, 'Unlock');
    expect(find.text('Recovery phrase declined'), findsOneWidget);
    await t.enterText(find.byType(EditableText), 'fixture-b');
    await press(t, 'Unlock');
    expect(n.unlocks, ['fixture-a', 'fixture-b']);
    expect(find.text('This device is verified'), findsOneWidget);
    await press(t, 'Done');
    expect(find.byType(MatrixSignInScreen), findsNothing);
    await close(t);
  });

  for (final phone in [NativeClient.android, NativeClient.iphone]) {
    testWidgets('A wide $phone window still shows phone instructions and hides desktop launch', (t) async {
      final previous = NativeClient.overrideForTest;
      NativeClient.overrideForTest = phone;
      addTearDown(() => NativeClient.overrideForTest = previous);
      ListPhone([]).install();
      final n = _Helper();
      addTearDown(n.dispose);
      await pumpScreen(
        t,
        await loadSheet(t),
        HelperSignInScreen(network: n, synced: () async => null),
        AppState(),
        size: const Size(1024, 1366),
      );
      await press(t, 'I understand, sign in to X');
      // Android is signed in with what the person's computer signs in to; an iPhone is not.
      expect(find.byKey(const ValueKey('helper-waits')), phone == NativeClient.android ? findsOneWidget : findsNothing);
      if (phone == NativeClient.android) await press(t, 'I don\'t have Uplink on a computer');
      expect(find.textContaining('Do steps 1 and 2 on a computer'), findsOneWidget);
      expect(find.byKey(const ValueKey('helper-extension')), findsNothing);
      expect(find.text('Open in a private window'), findsNothing);
      expect(find.text('Copy the link'), findsOneWidget);
      expect(n.submissions, isEmpty);
      await close(t);
    });
  }

  testWidgets('a private-window launch failure offers the copied URL and the synced account requires all four digits', (
    t,
  ) async {
    final phone = ListPhone([])..install();
    final n = _Helper();
    addTearDown(n.dispose);
    final opened = <String>[];
    await pumpScreen(
      t,
      await loadSheet(t),
      HelperSignInScreen(
        network: n,
        synced: () async => const SyncedSignIn({'test': 'local-only'}, at: 1),
        onOpenPrivate: (url) async {
          opened.add(url);
          return false;
        },
      ),
      AppState(),
      size: const Size(660, 1480),
    );
    expect(find.textContaining('ask only for your X Chat passcode'), findsOneWidget);
    await press(t, 'I understand, sign in to X');
    await press(t, 'Open in a private window');
    expect(opened, [xService.signInUrl]);
    expect(phone.copied, [xService.signInUrl]);
    await press(t, 'Copy the link');
    expect(phone.copied, [xService.signInUrl, xService.signInUrl]);
    final field = find.descendant(
      of: find.byKey(const ValueKey('helper-passcode')).first,
      matching: find.byType(EditableText),
    );
    await t.enterText(field, '123');
    await settle(t);
    final submit = find.byKey(const ValueKey('helper-synced-sign-in'));
    await t.ensureVisible(submit);
    await t.tap(submit);
    await settle(t);
    expect(n.submissions, isEmpty);
    await t.enterText(field, '1234');
    await settle(t);
    await t.tap(submit);
    await settle(t);
    expect(n.submissions.single.$2, '1234');
    expect(n.submissions.single.$3, isFalse);
    expect(find.text('Offline approval declined'), findsOneWidget);
    await close(t);
  });

  for (final signedIn in [false, true]) {
    testWidgets('turning off a connection asks for sign-out only for active accounts ($signedIn)', (t) async {
      final n = _Blue();
      await launch(t, n);
      Navigator.of(t.element(find.byType(BlueskySignInScreen))).pop();
      await settle(t);
      if (signedIn) n.state = InboxState.ready;
      final request = turnOffNetwork(t.element(find.text('Settings fixture')), n);
      await settle(t);
      expect(n.exits, 0);
      if (signedIn) await press(t, 'Turn off and sign out');
      await request;
      await settle(t);
      expect(n.exits, signedIn ? 1 : 0);
      expect(n.listStore?.choice('inbox_on_bluesky', ''), 'off');
      await close(t);
    });
  }
}
