// The light a person gives in a call, on film (lib/ui/person_light.dart).
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/kit/picture_decode.dart' show pictureBytes;
import 'package:ghost_messaging/ui/call_layouts.dart';
import 'package:ghost_messaging/ui/person_light.dart';
import 'package:ghost_messaging/ui/space_designs/space_design.dart';

import '../studio/fixtures.dart';
import 'film.dart';

void main() {
  late StudioData data;
  late List<Buddy> known;
  setUpAll(() async {
    data = await filmSet();
    known = [
      for (var i = 0; i < names.length; i++)
        Buddy(username: names[i].toLowerCase().replaceAll(' ', ''), id: 'p$i', key: '', name: names[i], picture: base64Encode(studioFace(i)!)),
    ];
    for (final b in known) {
      await PersonLight.learn(pictureBytes(b.picture)!);
    }
  });

  for (final (name, layout) in [('call-light', CallLayout.grid), ('call-light-faces', CallLayout.faces)]) {
    film(name, 'Everyone in the call lights it as they talk', (f) async {
      final levels = ValueNotifier<Map<String, double>>({});
      Buddies.instance.all = known;
      addTearDown(() {
        Buddies.instance.all = [];
        levels.dispose();
      });
      await f.open(
        size: const Size(1180, 760),
        screen: ColoredBox(color: const Color(0xff000000), child: Padding(
          padding: const EdgeInsets.all(26),
          child: CallGround(child: CallPeople(
            layout: layout,
            call: SpaceCall(
              channel: data.room.channel, room: data.room, levels: levels, changes: levels,
              // The last of them has no picture.
              people: [for (final i in [0, 1, 2, 4, 5]) SpacePerson(id: 'p$i', name: names[i]), const SpacePerson(id: 'nobody', name: 'Theo Marsh')],
              since: DateTime.now().subtract(const Duration(minutes: 14)),
              onMute: () {}, onDeafen: () {}, onVideo: () {}, onLeave: () {},
            ),
          )),
        )),
      );
      f.hideHand();
      final words = math.Random(4);
      Future<void> talk(List<String> who, int tenths) async {
        for (var i = 0; i < tenths; i++) {
          levels.value = {for (final w in who) w: .18 + .5 * words.nextDouble()};
          await f.roll(100);
        }
      }

      await f.shoot(name, const Rect.fromLTWH(0, 0, 1180, 760), () async {
        await f.roll(300);
        await talk(['p0'], 15);
        await talk(['p2'], 15);
        await talk(['p4', 'p5'], 14);
        await talk(['nobody'], 12);
        levels.value = {};
        await f.roll(900);
      });
    }, () => data);
  }
}
