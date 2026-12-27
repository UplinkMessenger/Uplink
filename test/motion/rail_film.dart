// The rail, on film.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' as core;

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
    final folder = core.railFolders(data.state.choice('rail_order', '')).first;
    f.place(const Offset(150, 420));
    await f.shoot('rail-folder', const Rect.fromLTWH(0, 60, 240, 340), () async {
      await f.roll(200);
      await f.click(find.byKey(ValueKey('rail-folder-${folder.id}')), ms: 340);
      await f.roll(700);
      await f.press();
      await f.roll(900);
    });
  }, () => data);

  film('connect-logos', 'Pieces: the apps Connect can bring in', (f) async {
    await f.open();
    final at = f.tester.getCenter(find.byKey(const ValueKey('rail-connect')));
    f.hideHand();
    await f.shoot('connect-logos', Rect.fromCenter(center: Offset(34, at.dy), width: 68, height: 150), () => f.roll(9 * 2500));
  }, () => data);

  film('logo-signal', 'Signal: the logo pointed at and pressed', (f) async {
    await f.open();
    final home = find.byKey(const ValueKey('rail-home'));
    await f.tester.tap(find.byKey(ValueKey('rail-circle-${data.circle.seed}')));
    await f.rest();
    f.place(const Offset(150, 200));
    await f.shoot('logo-signal', const Rect.fromLTWH(0, 0, 220, 140), () async {
      await f.roll(200);
      await f.moveTo(f.tester.getCenter(home), ms: 320);
      await f.roll(900);
      await f.press();
      await f.roll(1000);
      await f.moveTo(const Offset(150, 200), ms: 320);
      await f.roll(500);
      await f.moveTo(f.tester.getCenter(home), ms: 320);
      await f.roll(700);
      await f.moveTo(const Offset(150, 200), ms: 320);
      await f.roll(500);
    });
  }, () => data);
}
