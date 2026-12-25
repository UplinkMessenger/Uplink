// Call signs on film (lib/ui/calls/call_sign.dart). Each film also writes the notes it heard beside itself, as JSON, which
// tool/motion/call_sign.py makes into sound.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/island_notice.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/people/add_me.dart';
import 'package:ghost_messaging/ui/calls/call_sign.dart';

import '../studio/fixtures.dart';
import 'film.dart';

File _heardIn(String film) => File('build/motion/$film.notes.json')..parent.createSync(recursive: true);

void main() {
  late StudioData data;
  setUpAll(() async => data = await filmSet());
  tearDown(() => CallSign.on = false);

  film('call-sign', 'A sound and a mark that are only theirs', (f) async {
    CallSign.on = true;
    await f.open();
    f.app.openThread(1, [Person.from(person(0))]);
    await f.rest();
    f.hideHand();
    Future<void> say(int i, String words) async => IslandNotices.say(20 + i, names[i], words, people: [Person.from(person(i))]);
    for (final i in [4, 2, 1]) {
      await say(i, '');
      await f.rest();
      IslandNotices.latest.value = null;
      await f.rest();
    }
    final heard = <Map<String, Object?>>[];
    var clock = 0;
    SignMark.sounded = (name, wait) {
      final s = CallSign(name);
      heard.add({'at': clock + wait, 'name': name, 'notes': [for (final n in s.notes) {'at': n.at, 'long': n.long, 'hz': CallSign.hertz(n.step)}]});
    };
    addTearDown(() => SignMark.sounded = null);
    Future<void> roll(int ms) async {
      await f.roll(ms);
      clock += ms;
    }

    await f.shoot('call-sign', const Rect.fromLTWH(660, 0, 520, 300), () async {
      await roll(300);
      for (final (i, words) in [(4, 'The new icons look good.'), (2, 'Can we try a tighter crop?'), (1, 'I booked the room for Friday.')]) {
        await say(i, words);
        await roll(2000);
        IslandNotices.latest.value = null;
        await roll(500);
      }
    });
    _heardIn('call-sign').writeAsStringSync(jsonEncode(heard));
  }, () => data);

  film('call-sign-card', 'The same mark on your add-me card', (f) async {
    CallSign.on = true;
    await f.open();
    f.hideHand();
    final heard = <Map<String, Object?>>[];
    SignMark.sounded = (name, wait) {
      final s = CallSign(name);
      heard.add({'at': 300 + wait, 'name': name, 'notes': [for (final n in s.notes) {'at': n.at, 'long': n.long, 'hz': CallSign.hertz(n.step)}]});
    };
    addTearDown(() => SignMark.sounded = null);
    await f.shoot('call-sign-card', const Rect.fromLTWH(290, 40, 600, 680), () async {
      await f.roll(300);
      showAddMeCode(f.app.context, 'jordanlee');
      await f.roll(2700);
    });
    _heardIn('call-sign-card').writeAsStringSync(jsonEncode(heard));
  }, () => data);
}
