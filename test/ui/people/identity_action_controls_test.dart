// The account key section of the profile (lib/ui/people/identity_ui.dart): copying the address, signing a statement and
// checking one. A late or refused answer never lands on words edited since.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/ui/people/identity_ui.dart';

import '../../support/list_harness.dart';

void main() {
  final account = NetKeys.generate();
  const address = '0x0123456789abcdef0123456789abcdef01234567';
  final copies = <String>[];
  late bool denied;
  late Completer<String> paste;
  late Completer<Uint8List> response;
  late int attempts;
  Finder key(String value) => find.byKey(ValueKey(value));
  setUp(() {
    ListPhone([]).install();
    denied = false;
    attempts = 0;
    copies.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          if (denied) throw PlatformException(code: 'blocked');
          copies.add(call.arguments['text'] as String);
        }
        if (call.method == 'Clipboard.getData') {
          if (denied) throw PlatformException(code: 'blocked');
          return {'text': await paste.future};
        }
        return null;
      },
    );
  });

  Future<void> profile(WidgetTester t) async {
    paste = Completer<String>();
    response = Completer<Uint8List>();
    await pumpScreen(
      t,
      await loadSheet(t),
      ListView(
        children: [
          AccountKeySection(
            identity: () async => (id: account.id, key: account.public),
            address: address,
            sign: (_) async {
              attempts++;
              return response.future;
            },
          ),
        ],
      ),
      AppState(),
      size: const Size(550, 1240),
    );
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.tap(target);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  for (final refuse in [false, true]) {
    testWidgets('Copy account address reports only the actual clipboard outcome (denied $refuse)', (t) async {
      denied = refuse;
      await profile(t);
      await tap(t, key('did-address'));
      expect(copies, [if (!refuse) address]);
      expect(find.textContaining("Copied your account's address"), refuse ? findsNothing : findsOneWidget);
      expect(find.textContaining("Couldn't copy to the clipboard"), refuse ? findsOneWidget : findsNothing);
      await close(t);
    });
  }

  testWidgets('An empty statement and a refused request leave no signed block', (t) async {
    await profile(t);
    await tap(t, key('proof-sign'));
    await t.enterText(key('proof-words'), '  ');
    await tap(t, key('proof-make'));
    expect(find.text('Write what you want to say first.'), findsOneWidget);
    expect(attempts, 0);
    await t.enterText(key('proof-words'), 'My new statement');
    await tap(t, key('proof-make'));
    expect(attempts, 1);
    response.completeError(StateError('Offline'));
    await settle(t);
    expect(find.textContaining("It couldn't be signed"), findsOneWidget);
    expect(key('proof-block'), findsNothing);
    expect(find.text('Sign it'), findsOneWidget);
    await close(t);
  });

  for (final fail in [false, true]) {
    testWidgets('A delayed response stays with the original statement after editing (failure $fail)', (t) async {
      await profile(t);
      await tap(t, key('proof-sign'));
      await tap(t, key('proof-make'));
      expect(attempts, 1);
      await t.enterText(key('proof-words'), 'New words while waiting');
      if (fail) {
        response.completeError(StateError('Offline'));
      } else {
        // The UI receives a canned platform result. No device key is accessed.
        response.complete(Uint8List(64));
      }
      await settle(t);
      expect(key('proof-block'), findsNothing);
      expect(find.textContaining("It couldn't be signed"), findsNothing);
      expect(t.widget<EditableText>(key('proof-words')).controller.text, 'New words while waiting');
      expect(find.text('Sign it'), findsOneWidget);
      await close(t);
    });
  }

  for (final outcome in ['pasted', 'denied', 'edited', 'closed']) {
    testWidgets('The statement checker respects a delayed clipboard result ($outcome)', (t) async {
      denied = outcome == 'denied';
      await profile(t);
      await tap(t, key('proof-check'));
      final field = key('check-words');
      await t.enterText(field, 'Existing text');
      await settle(t);
      await tap(t, find.text('Paste').first);
      if (outcome == 'closed') {
        Navigator.of(t.element(field)).pop();
        await settle(t);
        expect(field, findsNothing);
      }
      if (outcome == 'edited') await t.enterText(field, 'Edited while waiting');
      paste.complete('Clipboard statement');
      await settle(t);
      if (outcome != 'closed') {
        expect(t.widget<EditableText>(field).controller.text, switch (outcome) {
          'pasted' => 'Clipboard statement',
          'edited' => 'Edited while waiting',
          _ => 'Existing text',
        });
      }
      expect(find.textContaining("Couldn't read the clipboard"), denied ? findsOneWidget : findsNothing);
      expect(t.takeException(), isNull);
      await close(t);
    });
  }
}
