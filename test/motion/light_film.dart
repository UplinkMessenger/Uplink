// The light a person gives, on film: in a call (lib/ui/people/person_light.dart) and on what they say (lib/ui/calls/voice_strands.dart).
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/kit/picture_decode.dart' show pictureBytes;
import 'package:ghost_messaging/ui/calls/call_layouts.dart';
import 'package:ghost_messaging/ui/people/person_light.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/motion/motion.dart';
import 'package:ghost_messaging/ui/space_designs/space_design.dart';
import 'package:ghost_messaging/ui/calls/voice.dart';
import 'package:ghost_messaging/voice/heard_shapes.dart';
import 'package:ghost_messaging/voice/voice_shape.dart';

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

  film('voice-strands', 'A voice message in the shape of what was said', (f) async {
    // As a voice goes: words, the breaths between them, and a longer stop.
    List<double> said(int seed, int n) {
      final r = math.Random(seed);
      final out = <double>[];
      while (out.length < n) {
        final word = 3 + r.nextInt(6), loud = .35 + .65 * r.nextDouble();
        for (var i = 0; i < word; i++) {
          out.add((loud * math.sin(math.pi * (i + .6) / (word + .2)) * (.7 + .3 * r.nextDouble())).clamp(.03, 1.0));
        }
        for (var i = 0; i < 1 + r.nextInt(3); i++) {
          out.add(.02 + .03 * r.nextDouble());
        }
      }
      return out.sublist(0, n);
    }

    for (final (part, seed) in [(901, 3), (902, 11), (903, 8)]) {
      HeardShapes.stand('text $part', VoiceShape.of(said(seed, part == 902 ? 44 : 70), Duration.zero));
    }
    Map<String, Object?> m(int id, String body, int minutes, bool out, [int? part]) => {
      'id': 700 + id, 'kind': 'mms', 'address': out ? '' : number(0), 'body': body, 'date': ago(minutes), 'outgoing': out,
      'state': out ? 'delivered' : 'received', if (part != null) 'parts': [{'id': part, 'type': 'audio/mp4', 'name': 'voice.m4a'}],
    };
    data.phone.history[1] = [
      m(5, '', 2, false, 903),
      m(4, 'Perfect. Send me the address?', 5, true),
      m(3, '', 8, true, 902),
      m(2, '', 12, false, 901),
      m(1, 'Too much to type, one sec', 13, false),
      m(0, 'How did it go with the venue?', 16, true),
    ];
    addTearDown(() => data.phone.history.remove(1));
    await f.open();
    await f.tester.tap(find.text(names[0]).first);
    await f.rest();
    void at(int ms, {bool playing = true}) => Sms.instance.voice.add(VoicePlayback(part: 903, playing: playing, position: Duration(milliseconds: ms), length: const Duration(milliseconds: 5200)));
    for (final (part, s) in [(901, 9), (902, 4), (903, 5)]) {
      Sms.instance.voice.add(VoicePlayback(part: part, playing: false, position: Duration.zero, length: Duration(seconds: s)));
    }
    await f.rest();
    f.place(const Offset(760, 420));
    await f.shoot('voice-strands', const Rect.fromLTWH(370, 200, 810, 560), () async {
      await f.roll(300);
      await f.click(find.descendant(of: find.byType(VoiceBubble).last, matching: find.byType(IconChange)), ms: 420);
      for (var ms = 0; ms <= 5200; ms += 200) {
        at(ms);
        await f.roll(200);
        if (ms == 200) f.place(const Offset(1500, 900));
      }
      at(0, playing: false);
      await f.roll(700);
    });
  }, () => data);
}
