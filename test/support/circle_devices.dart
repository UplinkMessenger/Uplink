import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show NetSigner;

import 'circle_records.dart';
import 'open_space_fakes.dart' show FakeHub, FakeRoute;

/// The circles of the device that [who] has in the rooms of [hub]. It has the keys that [kept] says.
Circles deviceOf(NetSigner who, FakeHub hub, {String kept = ''}) {
  final it = Circles.forTest(signer: who, route: FakeRoute(hub, who.id), keys: kept);
  addTearDown(it.clear);
  return it;
}

/// A circle as [from] has it, for another device.
Circle copyOf(Circles from, String seed) => circleOf(jsonDecode(jsonEncode(from.bySeed(seed)!.toJson())))!;

/// A device of [who]'s where nobody else is. It knows by the record that [owner] has of the circle that there is a newer
/// key than those it has, and is handed that one by another device of the owner's.
Future<({Circles circles, Future<void> Function() handed})> deviceBehind(NetSigner who, {required Circles owner, required String seed, String kept = ''}) async {
  final alone = FakeHub(), it = deviceOf(who, alone, kept: kept);
  final circle = await it.join(copyOf(owner, seed));
  expect(it.keys.lacking(seed), isTrue);
  return (
    circles: it,
    handed: () async {
      final other = deviceOf(owner.signer!, alone, kept: owner.keptKeys);
      other.noteSeen(await other.join(copyOf(owner, seed)), {who.id: 'Someone'});
      await _until(() => it.presentIn(circle).isNotEmpty);
      it.askKeyAgain(circle);
      await _until(() => !it.keys.lacking(seed));
    },
  );
}

Future<void> _until(bool Function() ok) async {
  for (var i = 0; i < 1000 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(ok(), isTrue);
}
