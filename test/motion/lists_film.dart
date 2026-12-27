// Lists, on film: the chats, a circle's spaces, the rail and the members.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/ui/circles/members_drawer.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;

import '../studio/fixtures.dart';
import '../support/circle_records.dart';
import 'film.dart';
import 'more_film.dart' show Stage;
import '../support/space_store.dart';

void main() {
  late StudioData data;
  setUpAll(() async => data = await filmSet());
  Finder key(String k) => find.byKey(ValueKey(k));

  film('chats-load', 'Your chats come up through their places', (f) async {
    data.phone.reading = Completer<void>();
    await f.open();
    f.hideHand();
    await f.shoot('chats-load', const Rect.fromLTWH(60, 40, 330, 640), () async {
      await f.roll(700);
      data.phone.reading!.complete();
      await f.roll(1100);
    });
    data.phone.reading = null;
  }, () => data);

  film('select-chats', 'Roll and unfold: several chats at once', (f) async {
    await f.open();
    await f.rest();
    f.place(const Offset(560, 420));
    await f.shoot('select-chats', const Rect.fromLTWH(60, 0, 330, 560), () async {
      await f.roll(150);
      await f.menu(find.text('Maya Chen'), ms: 300);
      await f.roll(260);
      await f.click(find.text('Select'), ms: 260);
      await f.roll(500);
      for (final name in ['David Park', 'Jordan Lee', 'Ella Brooks']) {
        final row = find.text(name);
        if (row.evaluate().isEmpty) throw StateError('$name is not in the list: ${find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>().take(60).toList()}');
        await f.click(row, ms: 240);
        await f.roll(360);
      }
      await f.click(find.byWidgetPredicate((w) => w is IconTap && w.label == 'Stop selecting'), ms: 380);
      await f.roll(500);
    });
  }, () => data);

  film('space-moved', 'Settle: a space goes where it is dropped', (f) async {
    // Only a circle its owner has signed can be arranged.
    final me = KeysSigner(data.keys);
    final signed = await f.tester.runAsync(() => data.circle.manifest.next().signedBy(me.id, me.publicKey, me.sign));
    await Circles.instance.join(data.circle.copyWith(manifest: signed));
    await f.open();
    await f.tester.tap(key('rail-circle-${data.circle.seed}'));
    await f.rest();
    Finder space(int i) => key('circle-fold-${'a$i' * 32}');
    f.place(const Offset(560, 420));
    await f.shoot('space-moved', const Rect.fromLTWH(60, 40, 330, 640), () async {
      await f.roll(200);
      await f.drag(space(4), f.tester.getTopLeft(space(2)) + const Offset(120, 4));
      await f.real();
      await f.roll(900);
      await f.drag(space(0), f.tester.getBottomLeft(space(2)) + const Offset(120, -4));
      await f.real();
      await f.roll(900);
    });
  }, () => data);

  film('rail-drop', 'Settle: the rail makes room', (f) async {
    await f.open();
    final folder = core.railFolders(data.state.choice('rail_order', '')).first;
    f.place(const Offset(150, 420));
    await f.shoot('rail-drop', const Rect.fromLTWH(0, 60, 200, 340), () async {
      await f.roll(200);
      final head = key('rail-place-${folder.id}');
      await f.drag(key('rail-circle-${data.circle.seed}'), f.tester.getTopLeft(key('rail-entry-end')) + const Offset(32, 26));
      await f.roll(800);
      await f.drag(key('rail-circle-${data.circle.seed}'), f.tester.getTopLeft(head) + const Offset(32, 5));
      await f.roll(800);
    });
  }, () => data);

  film('roles-fold', 'Unfold: a role closes under its heading', (f) async {
    for (final ch in data.circle.channels) {
      if (Voice.instance.heldHangout(ch) != null) continue;
      final store = MemoryHangoutStore()
        ..keepRoster(ch.chatRoom, Roster.first(ch.owner, kind: ch.kind))
        ..keepMessages(ch.chatRoom, [HangoutMessage(id: 'f', from: 'p0', name: names[0], text: 'Files are up.', at: 1)]);
      Voice.instance.putHangout(HangoutRoom(channel: ch, route: LocalRoute(data.keys.id), name: names[3], signer: KeysSigner(data.keys), store: store));
    }
    await f.open(size: const Size(340, 620), screen: Stage(child: (_) => CircleMembersAside(seed: data.circle.seed, onClose: () {})));
    final heads = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('circle-member-group-'));
    f.place(const Offset(250, 480));
    await f.shoot('roles-fold', const Rect.fromLTWH(0, 0, 340, 620), () async {
      await f.roll(200);
      await f.click(heads.at(heads.evaluate().length > 2 ? 1 : 0), ms: 340);
      await f.roll(620);
      await f.press();
      await f.roll(620);
      await f.click(heads.at(0), ms: 280);
      await f.roll(620);
      await f.press();
      await f.roll(620);
    });
  }, () => data);
}
