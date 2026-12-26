// A circle's Notion connection (lib/ui/inbox/notion_settings.dart): adding, checking and removing the token, and who may. The
// saved token is never shown again, and a late answer from Notion cannot undo a newer choice.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/plugins/notion.dart';
import 'package:ghost_messaging/ui/inbox/notion_settings.dart';

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final circles = Circles.instance;
  final originalSend = NotionCircle.send;
  const sample = 'ntn_localOnlySampleDoNotUse1234';
  const updated = 'ntn_localOnlyOtherValue00000000';
  const accepted = (status: 200, body: '{"name":"Reading room"}');
  late Circle circle;
  late int calls;
  Circle current() => circles.bySeed(circle.seed)!;

  setUp(() async {
    final owner = NetKeys.generate();
    final pub = NetCrypto.hex(owner.public);
    final manifest = CircleManifest(owner: pub, version: 1, name: 'Library');
    circle = Circle(
      seed: '4' * 64,
      owner: pub,
      manifest: await manifest.signedBy(owner.id, owner.public, (bytes) async => NetCrypto.sign(owner, bytes)),
      mine: true,
    );
    circles.signerOverride = KeysSigner(owner);
    await circles.join(circle);
    calls = 0;
    NotionCircle.send = (_, _, _, _) async {
      calls++;
      return accepted;
    };
  });

  tearDown(() async {
    NotionCircle.send = originalSend;
    NotionCircle.forget();
    circles.signerOverride = null;
    await circles.clear();
  });

  Future<void> show(WidgetTester t, {bool edit = true}) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      ListenableBuilder(
        listenable: circles,
        builder: (_, _) => ListView(
          children: [if (circles.bySeed(circle.seed) != null) NotionCircleSection(circle: current(), edit: edit)],
        ),
      ),
      AppState(),
      size: const Size(540, 1000),
    );
    await settle(t);
  }

  Future<void> tap(WidgetTester t, String key) async {
    final target = find.byKey(ValueKey(key));
    await t.ensureVisible(target);
    await settle(t);
    await t.tap(target);
    await settle(t);
  }

  Future<void> enter(WidgetTester t, String value) async {
    await t.enterText(find.byType(EditableText), value);
    await tap(t, 'notion-token-save');
  }

  testWidgets('a circle can add and remove a Notion integration without displaying its saved value', (t) async {
    await show(t);
    await tap(t, 'circle-notion-token');
    expect(t.widget<EditableText>(find.byType(EditableText)).obscureText, isTrue);
    await enter(t, 'incomplete');
    expect(calls, 0);
    expect(find.textContaining("doesn't look like"), findsOneWidget);
    await enter(t, '  $sample  ');
    expect(calls, 1);
    expect(NotionCircle.tokenOf(current()), sample);
    expect(find.text('Ends in 1234'), findsOneWidget);
    expect(find.textContaining(sample), findsNothing);
    expect(find.textContaining('Reading room'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await tap(t, 'circle-notion-token');
    expect(find.text('Use this token instead'), findsOneWidget);
    expect(t.widget<EditableText>(find.byType(EditableText)).controller.text, isEmpty);
    await t.binding.handlePopRoute();
    await settle(t);
    await tap(t, 'circle-notion-remove');
    expect(NotionCircle.tokenOf(current()), sample);
    await t.tap(find.text('Take it away'));
    await settle(t);
    expect(NotionCircle.tokenOf(current()), isNull);
    expect(current().manifest.pluginOn('notion'), isFalse);
    expect(find.text('Notion token taken away'), findsOneWidget);
  });

  testWidgets('an old removal prompt cannot take away a newly selected integration', (t) async {
    await NotionCircle.keep(circle, sample);
    await show(t);
    await tap(t, 'circle-notion-remove');
    await NotionCircle.keep(current(), updated);
    await settle(t);
    await t.tap(find.text('Take it away'));
    await settle(t);
    expect(NotionCircle.tokenOf(current()), updated);
    expect(find.text("Couldn't change the circle"), findsOneWidget);
  });

  testWidgets('readers can see a missing integration but cannot open the token editor', (t) async {
    await show(t, edit: false);
    expect(find.textContaining('gives Library a Notion token.'), findsOneWidget);
    expect(find.text('None'), findsOneWidget);
    await tap(t, 'circle-notion-token');
    expect(find.byType(NotionTokenScreen), findsNothing);
    expect(calls, 0);
  });

  testWidgets('the keyboard validates and saves a Notion token once, using a stable page name', (t) async {
    await show(t);
    await tap(t, 'circle-notion-token');
    expect(t.widget<NotionTokenScreen>(find.byType(NotionTokenScreen)).usagePage, 'settings/notion-token');
    Future<void> submit(String input) async {
      await t.enterText(find.byType(EditableText), input);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settle(t);
    }

    await submit('   ');
    expect(calls, 0);
    expect(find.byKey(const ValueKey('notion-token-problem')), findsNothing);
    await submit('invalid');
    expect(calls, 0);
    expect(find.textContaining("doesn't look like"), findsOneWidget);
    await submit('  $sample  ');
    expect(calls, 1);
    expect(NotionCircle.tokenOf(current()), sample);
    expect(find.byType(NotionTokenScreen), findsNothing);
    expect(find.text('Ends in 1234'), findsOneWidget);
  });

  testWidgets('a reader has no controls for changing the integration', (t) async {
    await NotionCircle.keep(circle, sample);
    await show(t, edit: false);
    expect(find.text('Ends in 1234'), findsOneWidget);
    expect(find.byKey(const ValueKey('circle-notion-remove')), findsNothing);
    await tap(t, 'circle-notion-token');
    expect(find.byType(NotionTokenScreen), findsNothing);
    expect(calls, 1);
  });

  testWidgets('a refused request leaves the form editable and the circle unchanged', (t) async {
    NotionCircle.send = (_, _, _, _) async => (status: 401, body: '{}');
    await show(t);
    await tap(t, 'circle-notion-token');
    await enter(t, sample);
    expect(find.textContaining('Notion refused'), findsOneWidget);
    expect(NotionCircle.tokenOf(current()), isNull);
    expect(t.widget<EditableText>(find.byType(EditableText)).controller.text, sample);
  });

  for (final outcome in ['role change', 'replacement', 'dismissed']) {
    testWidgets('a late Notion response respects a subsequent $outcome', (t) async {
      final pending = Completer<({int status, String body})>();
      NotionCircle.send = (_, _, _, _) {
        calls++;
        return pending.future;
      };
      await show(t);
      await tap(t, 'circle-notion-token');
      await enter(t, sample);
      expect(find.text('Asking Notion…'), findsOneWidget);
      await tap(t, 'notion-token-save');
      expect(calls, 1);
      switch (outcome) {
        case 'role change':
          circles.signerOverride = KeysSigner(NetKeys.generate());
        case 'replacement':
          expect(await circles.setPlugin(current(), 'notion', on: true, choices: {'tok': updated}), isTrue);
        case 'dismissed':
          await t.binding.handlePopRoute();
          await settle(t);
          expect(find.byType(NotionTokenScreen), findsNothing);
      }
      pending.complete(accepted);
      await settle(t);
      expect(NotionCircle.tokenOf(current()), outcome == 'replacement' ? updated : null);
      if (outcome != 'dismissed') {
        expect(find.byKey(const ValueKey('notion-token-problem')), findsOneWidget);
      }
    });
  }
}
