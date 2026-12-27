// Choosing who a new message goes to (lib/ui/chat/compose.dart) while the phone's answers come late or fail: an answer about
// someone since removed must not open their chat.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/chat/compose.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:glacier/glacier.dart' show TokenSheet;

import '../../support/list_harness.dart';

class _Device implements SmsCalls, PhoneSide {
  _Device(this.phone);
  final SmsCalls phone;
  final requests = <List<String>>[];
  Completer<String>? contact;
  Completer<int>? thread;
  bool contactDenied = false;
  bool threadUnavailable = false;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'contact') {
      if (contactDenied) throw PlatformException(code: 'denied');
      final name = await contact?.future ?? 'Alex';
      return {'name': name, 'address': arguments['address']} as T;
    }
    if (method == 'threadFor') {
      requests.add(List<String>.from(arguments['addresses'] as List));
      if (threadUnavailable) throw PlatformException(code: 'unavailable');
      return (await thread?.future ?? 9) as T;
    }
    return phone.invokeMethod<T>(method, arguments);
  }
}

void main() {
  const alex = '+15550000111', sam = '+15550000222';
  late _Device device;
  final field = find.byType(EditableText);
  final next = find.text('Next');

  /// The row that offers what was typed, and not the field it was typed in.
  Finder row(String address) => find.descendant(of: find.byType(ListView), matching: find.text(address));
  setUp(() {
    final calls = Sms.calls;
    final inbox = Inbox.instance;
    ListPhone([ListPhone.conversation(9, alex, 'Hello', name: 'Alex')]).install();
    Sms.calls = device = _Device(calls);
    Inbox.instance = Inbox.of([]);
    addTearDown(() {
      Sms.calls = calls;
      Inbox.instance = inbox;
    });
  });

  Future<void> open(WidgetTester t, {List<String> addresses = const [], bool dialup = false}) async {
    final sheet = await loadSheet(t);
    final theme = dialup
        ? TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules])
        : sheet;
    await pumpScreen(
      t,
      theme,
      ComposeScreen(addresses: addresses, body: 'Bring lunch'),
      AppState(),
      size: const Size(570, 970),
    );
    await settle(t);
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.tap(target.first);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('Compose ignores a contact lookup after removing the initial recipient', (t) async {
    device.contact = Completer<String>();
    await open(t, addresses: [alex]);
    await tap(t, find.text(alex));
    device.contact!.complete('Alex');
    await settle(t);
    expect(t.takeException(), isNull);
    expect(find.text('Alex'), findsNothing);
    await tap(t, next);
    expect(device.requests, isEmpty);
    await close(t);
  });
  testWidgets('Compose keeps a supplied address when the phone refuses its display name', (t) async {
    device.contactDenied = true;
    await open(t, addresses: [alex]);
    expect(t.takeException(), isNull);
    expect(find.text(alex), findsOneWidget);
    await tap(t, next);
    expect(device.requests, [
      [alex],
    ]);
    expect(t.widget<ThreadScreen>(find.byType(ThreadScreen)).draft, 'Bring lunch');
    await close(t);
  });
  testWidgets('Compose discards an old thread request after choosing another recipient', (t) async {
    device.thread = Completer<int>();
    await open(t, addresses: [alex]);
    await tap(t, next);
    await tap(t, find.text('Alex'));
    await t.enterText(field, sam);
    await settle(t);
    await tap(t, row(sam));
    device.thread!.complete(9);
    await settle(t);
    expect(find.byType(ThreadScreen), findsNothing);
    expect(find.text(sam), findsOneWidget);
    expect(device.requests, [
      [alex],
    ]);
    device.thread = Completer<int>()..complete(10);
    await tap(t, next);
    final thread = t.widget<ThreadScreen>(find.byType(ThreadScreen));
    expect(thread.thread, 10);
    expect(thread.people.single.address, sam);
    await close(t);
  });
  testWidgets('Compose submits a delayed request once, even on repeated Next presses', (t) async {
    device.thread = Completer<int>();
    await open(t, addresses: [alex]);
    await tap(t, next);
    await tap(t, next);
    expect(device.requests, [
      [alex],
    ]);
    device.thread!.complete(9);
    await settle(t);
    expect(find.byType(ThreadScreen), findsOneWidget);
    await close(t);
  });
  testWidgets('Compose offers another attempt after a failed thread lookup', (t) async {
    device.threadUnavailable = true;
    await open(t, addresses: [alex]);
    await tap(t, next);
    expect(find.textContaining("Couldn't open the conversation"), findsOneWidget);
    expect(find.text('Alex'), findsOneWidget);
    device.threadUnavailable = false;
    await tap(t, next);
    expect(t.widget<ThreadScreen>(find.byType(ThreadScreen)).thread, 9);
    await close(t);
  });
  testWidgets('Compose only treats formatted addresses containing three or more digits as numbers', (t) async {
    await open(t);
    for (final invalid in ['+()', '12-']) {
      await t.enterText(field, invalid);
      await settle(t);
      expect(row(invalid), findsNothing);
      await tap(t, next);
      expect(device.requests, isEmpty);
    }
    await t.enterText(field, '(123)');
    await settle(t);
    expect(row('(123)'), findsOneWidget);
    await close(t);
  });
  testWidgets('Compose uses the keyboard to choose a second recipient and carry the original draft', (t) async {
    await open(t, addresses: [alex]);
    await t.enterText(field, sam);
    await settle(t);
    await t.testTextInput.receiveAction(TextInputAction.next);
    await settle(t);
    expect(find.text(sam), findsOneWidget);
    expect(device.requests, isEmpty);
    await t.showKeyboard(field);
    await t.testTextInput.receiveAction(TextInputAction.next);
    await settle(t);
    expect(device.requests, [
      [alex, sam],
    ]);
    expect(t.widget<ThreadScreen>(find.byType(ThreadScreen)).draft, 'Bring lunch');
    await close(t);
  });
  testWidgets('Compose in Dial-Up accepts an email address directly from the results list', (t) async {
    await open(t, dialup: true);
    const email = 'luna@example.invalid';
    await t.enterText(field, email);
    await settle(t);
    await tap(t, row(email));
    await tap(t, next);
    expect(device.requests, [
      [email],
    ]);
    expect(find.byType(ThreadScreen), findsOneWidget);
    await close(t);
  });
}
