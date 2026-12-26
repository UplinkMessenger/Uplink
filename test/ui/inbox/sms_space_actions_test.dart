// The page for adding people by text to a circle's SMS space (lib/ui/inbox/sms_space_ui.dart).
// One member's phone does the texting; here its texts land in a list and are never sent.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/sms_space.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys, NetCrypto;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/sms.dart' show PhoneSide, Sms, SmsCalls;
import 'package:ghost_messaging/ui/inbox/sms_space_ui.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';

class _SmsOutbox implements SmsCalls, PhoneSide {
  final texts = <({String number, String body})>[];
  Completer<void>? delayed;
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic args]) async {
    if (method != 'send') return null;
    texts.add((number: (args['addresses'] as List).single as String, body: args['body'] as String));
    await delayed?.future;
    return texts.length as T?;
  }
}

void main() {
  final circles = Circles.instance;
  final sms = SmsSpaces.instance;
  const number = '+15550101234';
  final add = find.byKey(const ValueKey('texted-add'));
  final fields = find.byType(EditableText);
  late _SmsOutbox phone;
  late VoiceChannel channel;
  late NetKeys owner;
  late AppState app;

  Future<void> show(WidgetTester t, {bool linked = false}) async {
    final sheet = await loadSheet(t);
    final old = Sms.calls;
    phone = _SmsOutbox();
    Sms.calls = phone;
    addTearDown(() async {
      Sms.calls = old;
      sms.reset();
      circles.signerOverride = null;
      await circles.clear();
    });
    final me = NetKeys.generate();
    owner = NetKeys.generate();
    final pub = NetCrypto.hex(owner.public);
    circles.signerOverride = KeysSigner(me);
    final space = CircleSpace(
      seed: '8a' * 32,
      name: 'Travel',
      kind: SpaceKind.text,
      extra: {
        'sms': {'by': me.id},
      },
    );
    final circle = Circle(
      seed: '8' * 64,
      owner: pub,
      manifest: CircleManifest(owner: pub, version: 1, name: 'Family', spaces: [space]),
    );
    await circles.join(circle);
    channel = circles.bySeed(circle.seed)!.channelOf(space);
    app = AppState();
    sms
      ..reset()
      ..start(app);
    if (linked) {
      expect(await sms.add(channel, 'Ada', number, member: owner.id), isTrue);
    }
    await pumpScreen(t, sheet, TextedPeopleScreen(space: channel), app, size: const Size(950, 1250));
  }

  Future<void> enter(WidgetTester t, String name, String number) async {
    await t.enterText(fields.first, name);
    await t.enterText(fields.last, number);
    await t.pump();
  }

  Future<void> tap(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder);
    await settle(t);
    await t.tap(finder);
    await settle(t);
  }

  List<String> entries(WidgetTester t) => t.widgetList<EditableText>(fields).map((w) => w.controller.text).toList();

  testWidgets('the texting phone validates numbers, adds a recipient once and can remove them', (t) async {
    await show(t);
    expect(find.text('In the app'), findsOneWidget);
    await enter(t, 'Ada', ' ');
    await tap(t, add);
    expect(phone.texts, isEmpty);
    expect(find.textContaining('a number is needed'), findsOneWidget);
    await enter(t, ' Ada ', ' $number ');
    await tap(t, add);
    expect(entries(t), ['', '']);
    expect(phone.texts.single.number, number);
    expect(phone.texts.single.body, contains('Travel in Family'));
    expect(phone.texts.single.body, contains('Text STOP to leave'));
    expect(sms.people(channel.seed).single.name, 'Ada');
    await enter(t, 'Ada', number);
    await tap(t, add);
    expect(phone.texts, hasLength(1));
    await t.pump(const Duration(seconds: 7));
    await settle(t);
    await tap(t, find.byKey(const ValueKey('texted-$number')));
    await tap(t, find.text('Take out of the space'));
    expect(phone.texts, hasLength(2));
    expect(phone.texts.last.number, number);
    expect(phone.texts.last.body, contains('left Travel'));
    expect(sms.people(channel.seed), isEmpty);
    expect(sms.stopped(channel.seed), contains(number));
    expect(find.byKey(const ValueKey('texted-$number')), findsNothing);
  });

  testWidgets('linked members show both delivery methods on the texting phone', (t) async {
    await show(t, linked: true);
    final member = find.byKey(ValueKey('sms-member-${owner.id}'));
    expect(find.descendant(of: member, matching: find.text('By text, $number, and in the app')), findsOneWidget);
    expect(find.text('$number · a member, by their linked number'), findsOneWidget);
  });

  testWidgets('a pending add confirms the intended recipient and preserves the next unsent entry', (t) async {
    await show(t);
    phone.delayed = Completer<void>();
    await enter(t, 'Ada', number);
    await tap(t, add);
    expect(phone.texts.single.number, number);
    const next = '+15550105678';
    await enter(t, 'Sam', next);
    phone.delayed!.complete();
    await settle(t);
    expect(entries(t), ['Sam', next]);
    expect(find.text('Ada is texted now'), findsOneWidget);
    expect(find.text('Sam is texted now'), findsNothing);
    expect(sms.people(channel.seed).single.number, number);
    await tap(t, add);
    expect(phone.texts.map((m) => m.number), [number, next]);
    expect(entries(t), ['', '']);
  });
}
