// The rail, on film.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/rail_order.dart';

import '../studio/fixtures.dart';
import 'film.dart';

void main() {
  late StudioData data;
  setUpAll(() async => data = await filmSet());

  film('rail-ring', 'Travel: the open place on the rail', (f) async {
    await f.open();
    final circle = find.byKey(ValueKey('rail-circle-${data.circle.seed}'));
    final slack = find.byKey(const ValueKey('rail-workspace-slack:T1')), discord = find.byKey(const ValueKey('rail-workspace-discord:100'));
    await f.tester.tap(circle);
    await f.rest();
    f.place(const Offset(150, 420));
    await f.shoot('rail-ring', const Rect.fromLTWH(0, 60, 386, 380), () async {
      await f.roll(200);
      await f.click(slack, ms: 340);
      await f.roll(600);
      await f.click(discord, ms: 260);
      await f.roll(600);
      await f.click(circle, ms: 340);
      await f.roll(700);
    });
  }, () => data);

  film('rail-folder', 'Unfold: a folder on the rail', (f) async {
    await f.open();
    final folder = RailOrder.of(data.state).folders.first;
    f.place(const Offset(150, 420));
    await f.shoot('rail-folder', const Rect.fromLTWH(0, 60, 240, 340), () async {
      await f.roll(200);
      await f.click(find.byKey(ValueKey('rail-folder-${folder.id}')), ms: 340);
      await f.roll(700);
      await f.press();
      await f.roll(900);
    });
  }, () => data);
}
