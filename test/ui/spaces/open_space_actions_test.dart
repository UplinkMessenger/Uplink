// What a person can do on an open space's floor (lib/ui/spaces/open_space_view.dart): walk, drag, chat and make groups. Most
// cases change space, account or call halfway through, so nothing typed or held carries over to the wrong one.
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/ui/spaces/open_space_view.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/open_space.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../support/list_harness.dart';
import '../../support/open_space_fakes.dart';
import '../../support/space_call_harness.dart';
import '../../support/space_store.dart';

Finder _key(String value) => find.byKey(ValueKey(value));

class _Space {
  _Space(WidgetTester t, String name, {VoiceChannel? channel, NetKeys? account}) {
    key = account ?? NetKeys.generate();
    final c = channel ?? VoiceChannel.make(name, owner: NetCrypto.hex(key.public), kind: SpaceKind.open);
    final route = FakeRoute(FakeHub(), key.id);
    session = VoiceSession(channel: c, route: route, media: FakeMedia(), name: 'Ari')..joined = true;
    room = HangoutRoom(channel: c, route: route, name: 'Ari', store: MemoryHangoutStore(), signer: KeysSigner(key));
    floor = OpenSpace(session, store: FakeStore(), random: math.Random(5), now: () => t.binding.clock.now());
    floor.walkTo(const Offset2(1100, 830));
    while (floor.walking) {
      floor.step(10);
    }
    Voice.instance.putHangout(room);
  }
  late final NetKeys key;
  late final VoiceSession session;
  late final HangoutRoom room;
  late final OpenSpace floor;
  Future<void> close() async {
    if (!floor.gone) floor.dispose();
    await room.close();
    await session.leave();
  }
}

void main() {
  const size = Size(1140, 800);
  late _Space first, second;
  late ValueNotifier<_Space> current;
  Future<void> show(WidgetTester t) async {
    final h = await SpaceHarness.load(t);
    first = _Space(t, 'Studio');
    second = _Space(t, 'Lunch');
    current = ValueNotifier(first);
    await pumpScreen(
      t,
      h.sheet,
      ValueListenableBuilder<_Space>(
        valueListenable: current,
        builder: (_, s, _) => OpenSpaceView(session: s.session, floor: s.floor, sayBeside: 18),
      ),
      AppState(),
      size: size,
      platform: 'desktop',
    );
    await settle(t);
  }

  void floorTest(String name, Future<void> Function(WidgetTester) run) {
    testWidgets(name, (t) async {
      await show(t);
      try {
        await run(t);
      } finally {
        await t.pumpWidget(const SizedBox());
        Voice.instance.clearHangouts();
        await first.close();
        await second.close();
        current.dispose();
        await t.pump(const Duration(milliseconds: 300));
      }
    });
  }

  floorTest('leaving the call while a movement key is held can dispose the floor before the page', (t) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await t.pump(const Duration(milliseconds: 200));
    expect(first.floor.me.walking, isTrue);
    first.floor.dispose();
    await t.pumpWidget(const SizedBox());
    await t.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    expect(t.takeException(), isNull);
  });

  floorTest('the previous space cannot leave an unsent message in another space', (t) async {
    final field = find.byType(EditableText);
    await t.enterText(field, 'Private note for the studio');
    await settle(t);
    current.value = second;
    await settle(t);
    final edit = t.widget<EditableText>(field);
    expect(edit.controller.text, isEmpty);
    await t.enterText(field, 'A new lunch note');
    await settle(t);
    edit.undoController!.undo();
    await settle(t);
    edit.undoController!.undo();
    await settle(t);
    expect(edit.controller.text, isEmpty);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(t);
    expect(second.room.messages, isEmpty);
    expect(first.room.messages, isEmpty);
  });

  for (final sameAccount in [false, true]) {
    floorTest('rejoining one room ${sameAccount ? "keeps the same user’s" : "clears the previous user’s"} draft', (t) async {
      final field = find.byType(EditableText);
      await t.enterText(field, 'Back in five minutes');
      await settle(t);
      await second.close();
      second = _Space(t, 'Studio', channel: first.session.channel, account: sameAccount ? first.key : null);
      current.value = second;
      await settle(t);
      expect(first.session.channel.chatRoom, second.session.channel.chatRoom);
      expect(first.session.route.me == second.session.route.me, sameAccount);
      expect(t.widget<EditableText>(field).controller.text, sameAccount ? 'Back in five minutes' : '');
    });
  }

  floorTest('a held movement key stops when typing in the floor chat', (t) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyD);
    await t.pump(const Duration(milliseconds: 190));
    expect(first.floor.walking, isTrue);
    await t.enterText(find.byType(EditableText), 'waiting');
    await t.pump();
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyD);
    final at = first.floor.me.at;
    await t.pump(const Duration(milliseconds: 250));
    expect(first.floor.walking, isFalse);
    expect(first.floor.me.at, at);
  });

  floorTest('changing spaces while walking releases the previous floor', (t) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
    await t.pump(const Duration(milliseconds: 260));
    expect(first.floor.walking, isTrue);
    current.value = second;
    await settle(t);
    await t.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
    expect(first.floor.walking, isFalse);
    expect(second.floor.walking, isFalse);
  });

  floorTest('the floor chat sends trimmed messages over their group, then alongside the dock after removal', (t) async {
    final field = find.byType(EditableText);
    await t.tap(_key('open-new-group'));
    await settle(t);
    await t.tap(find.text('Name it yourself'));
    await settle(t);
    await t.enterText(field, '   Book Club ');
    await t.tap(_key('open-group-name-done'));
    await settle(t);
    final g = first.floor.groups.single;
    expect(g.name, 'Book Club');
    expect(t.getCenter(field).dx, greaterThan(size.width / 2));
    await t.enterText(field, '   ');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await settle(t);
    expect(first.room.messages, isEmpty);
    await t.enterText(field, '  Read it yet?  ');
    await settle(t);
    await t.testTextInput.receiveAction(TextInputAction.send);
    await settle(t);
    expect(first.room.messages.single.text, 'Read it yet?');
    expect(t.widget<EditableText>(field).controller.text, isEmpty);
    expect(_key('open-bubbles-${g.id}'), findsOneWidget);
    first.floor.removeGroup(g.id);
    await settle(t);
    expect(_key('open-bubbles-${g.id}'), findsNothing);
    expect(find.textContaining('Read it yet?'), findsOneWidget);
  });

  floorTest('declining the payment for a floor message puts its words back in the box', (t) async {
    final room = first.room;
    room.facts = () => (
      open: true, but: [], removed: [], admins: [], moderators: [], changedBy: '', automod: null,
      paid: true, canPay: true, circles: [], host: '', tag: null, outOfBlend: false,
    );
    var declined = false;
    room.stamp = (id) {
      declined = true;
      return null;
    };
    final field = find.byType(EditableText);
    await t.enterText(field, 'Try this next');
    await settle(t);
    await t.testTextInput.receiveAction(TextInputAction.send);
    await settle(t);
    expect(declined, isTrue);
    expect(room.messages, isEmpty);
    expect(t.widget<EditableText>(field).controller.text, 'Try this next');
  });

  floorTest('a full space keeps its groups and explains why another cannot be created', (t) async {
    for (int i = 0; i < OpenWorld.mostGroups; i++) {
      expect(first.floor.addGroup('Group $i'), isNotNull);
    }
    await settle(t);
    await t.tap(_key('open-new-group'));
    await settle(t);
    expect(find.textContaining('all the groups it can hold'), findsOneWidget);
    expect(first.floor.groups, hasLength(OpenWorld.mostGroups));
    expect(find.text('Name it yourself'), findsNothing);
  });

  floorTest('dragging the floor gives a new movement target', (t) async {
    final start = first.floor.me.at;
    await t.dragFrom(const Offset(690, 350), const Offset(165, -90));
    await settle(t);
    expect(first.floor.me.at.x, greaterThan(start.x));
    expect(first.floor.me.at.y, lessThan(start.y));
  });

  for (final mouse in [false, true]) {
    floorTest('participant controls open on ${mouse ? "a secondary click" : "a long press"}', (t) async {
      final s = first.session;
      s.members['j'] = VoiceMember('j', name: 'Jo');
      s.onPlace!('j', {'t': 'os', 'x': 1300, 'y': 830});
      await settle(t);
      final jo = _key('open-person-j');
      if (mouse) {
        final p = await t.startGesture(t.getCenter(jo), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
        await p.up();
      } else {
        await t.longPress(jo);
      }
      await settle(t);
      expect(find.text('Whisper'), findsOneWidget);
    });
  }

  for (final rename in [true, false]) {
    floorTest('a group ${rename ? "rename" : "creation"} cannot change the floor after leaving the call', (t) async {
      if (rename) {
        first.floor.addGroup('Before');
        await settle(t);
        await t.tap(find.text('Before'));
        await settle(t);
        await t.tap(find.text('Rename'));
      } else {
        await t.tap(_key('open-new-group'));
        await settle(t);
        await t.tap(find.text('Name it yourself'));
      }
      await settle(t);
      await t.enterText(find.byType(EditableText), 'After');
      first.floor.dispose();
      await t.tap(_key('open-group-name-done'));
      await settle(t);
      expect(t.takeException(), isNull);
      expect(first.floor.groups.map((g) => g.name), rename ? ['Before'] : isEmpty);
    });
  }
}
