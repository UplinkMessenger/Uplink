// The light that shows a friend has this chat open too (lib/ui/chat/both_here.dart), and who is told that yours is
// (lib/chat/here.dart). Only friends are told, and nobody with the switch off.
import 'dart:ui' show PictureRecorder;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/here.dart';
import 'package:ghost_messaging/chat/typing.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/sms.dart' show Person;
import 'package:ghost_messaging/ui/chat/both_here.dart';
import 'package:ghost_messaging/ui/people/person_light.dart' show PersonLight;
import 'package:ghost_messaging/ui/chat/thread.dart';

import '../../support/list_harness.dart';

class _Port extends Fake implements FriendsPort {
  @override
  bool get internet => true;
}

class _Friends extends Friends {
  _Friends() : super(_Port());
  final said = <bool>[];
  @override
  bool isFriend(String address) => address == '@maya';
  @override
  bool get available => true;
  @override
  Future<void> look() async {}
  @override
  Future<void> sendTyping(String address, bool on) async {}
  @override
  Future<void> sendHere(String address, bool here, {required bool typing}) async => said.add(here);
}

void main() {
  late _Friends friends;
  late AppState app;
  final chat = Typing.friendChat('@maya');
  BothHereLight? light(WidgetTester t) => t.widgetList<CustomPaint>(find.byKey(const ValueKey('both-here'))).firstOrNull?.painter as BothHereLight?;

  setUp(() {
    Friends.instance = friends = _Friends();
    app = AppState();
    ListPhone([]).install();
    addTearDown(() {
      Friends.instance = null;
      Here.open.clear();
      Typing.instance.clear();
    });
  });

  Future<void> open(WidgetTester t, {String address = '@maya', bool still = false}) async {
    await pumpScreen(t, await loadSheet(t), MediaQuery(
      data: MediaQueryData(size: const Size(460, 992), disableAnimations: still),
      child: ThreadScreen(thread: 9, people: [Person(address: address, name: 'Maya')]),
    ), app, size: const Size(460, 992));
    await t.pump();
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    Here.open.clear();
    Typing.instance.clear();
    await t.pump(const Duration(seconds: 6));
  }

  test('a friend whose app went away without a word is no longer here after a while', () {
    var now = DateTime(2026, 12, 22, 12);
    final open = Typing(now: () => now, life: Here.life)..heard(chat, 'maya', on: true);
    addTearDown(open.clear);
    now = now.add(Here.every * 2);
    expect(open.inChat(chat), ['maya'], reason: 'one word lost on the way is not enough');
    now = now.add(Here.every);
    expect(open.inChat(chat), isEmpty);
  });

  testWidgets('a friend is told while their chat is open and in front, again as it stays so, and as it is left', (t) async {
    await open(t);
    expect(friends.said, [true]);
    await t.pump(Here.every);
    expect(friends.said, [true, true]);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    expect(friends.said, [true, true, false], reason: 'another window is in front');
    await t.pump(Here.every * 2);
    expect(friends.said, hasLength(3));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(friends.said.last, isTrue);
    await close(t);
    expect(friends.said.last, isFalse);
  });

  testWidgets('nobody else is told, and with the switch off no one is told or shown', (t) async {
    await open(t, address: '+15550100123');
    expect(friends.said, isEmpty);
    await close(t);
    app.setFlag(Here.setting, false);
    await open(t);
    Here.open.heard(chat, 'maya', on: true);
    await t.pump(const Duration(seconds: 3));
    expect(friends.said, isEmpty);
    expect(light(t), isNull);
    // On, both begin; off again, both stop.
    app.setFlag(Here.setting, true);
    await t.pump();
    await t.pump(const Duration(seconds: 3));
    expect(friends.said, [true]);
    expect(light(t)!.here, 1);
    app.setFlag(Here.setting, false);
    await t.pump();
    await t.pump(const Duration(seconds: 2));
    expect(friends.said, [true, false]);
    expect(light(t), isNull);
    await close(t);
  });

  testWidgets('the light comes slowly, is nearer as they write, lies still, and goes with them', (t) async {
    await open(t);
    expect(light(t), isNull);
    Here.open.heard(chat, 'maya', on: true);
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(light(t)!.here, lessThan(.05), reason: 'too slowly to be seen arriving');
    await t.pump(const Duration(milliseconds: 1700));
    await t.pump();
    expect((light(t)!.here, light(t)!.writing), (1, 0));
    expect(t.binding.transientCallbackCount, 0, reason: 'nothing runs while it lies there');
    Typing.instance.heard(chat, 'maya', on: true);
    await t.pump();
    await t.pump(const Duration(milliseconds: 1300));
    expect(light(t)!.writing, 1);
    Here.open.heard(chat, 'maya', on: false);
    await t.pump();
    await t.pump(const Duration(seconds: 2));
    await t.pump();
    expect(light(t), isNull);
    await close(t);
  });

  testWidgets('with animations off it is there or not', (t) async {
    await open(t, still: true);
    Here.open.heard(chat, 'maya', on: true);
    await t.pump();
    await t.pump();
    expect(light(t)!.here, 1);
    await close(t);
  });

  testWidgets('it is faint, and on their messages\' side, whichever way the page is read', (t) async {
    Future<Color> at(BothHereLight p, Offset spot) async {
      const size = Size(400, 800);
      return (await t.runAsync(() async {
        final r = PictureRecorder();
        final canvas = Canvas(r)..drawRect(Offset.zero & size, Paint()..color = const Color(0xff101216));
        p.paint(canvas, size);
        final image = await r.endRecording().toImage(400, 800), data = await image.toByteData();
        final i = (spot.dy.round() * 400 + spot.dx.round()) * 4;
        return Color.fromARGB(255, data!.getUint8(i), data.getUint8(i + 1), data.getUint8(i + 2));
      }))!;
    }

    double off(Color c) => (c.r - 0x10 / 255 + c.g - 0x12 / 255 + c.b - 0x16 / 255) / 3;
    for (final mirrored in [false, true]) {
      final p = BothHereLight(PersonLight.plain, PersonLight.plain, 1, 1, ground: const Color(0xff101216), mirrored: mirrored);
      final theirs = off(await at(p, Offset(mirrored ? 398 : 2, 304))), none = off(await at(p, Offset(mirrored ? 2 : 398, 60))), mine = off(await at(p, Offset(mirrored ? 2 : 398, 512)));
      expect(theirs, inInclusiveRange(.05, .14));
      expect(mine, inInclusiveRange(.03, .07));
      expect(none, lessThan(.01));
      for (final y in [0.0, 799.0]) {
        for (final x in [2.0, 200.0, 398.0]) {
          expect(off(await at(p, Offset(x, y))), lessThan(.006), reason: 'nothing is cut off at $x, $y');
        }
      }
    }
  });
}
