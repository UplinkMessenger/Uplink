import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:uplink_core/uplink_core.dart' as core;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('older channels and offers survive an update and a restart', () async {
    final day = DateTime.utc(2026, 1, 2), at = day.millisecondsSinceEpoch;
    final owner = '02${'7' * 64}';
    final own = {'s': '01' * 32, 'n': 'Lounge', 'm': 1, 'o': owner};
    final offered = {'s': '02' * 32, 'n': 'Studio', 'o': owner, 'k': 'open'};
    final next = {'s': '03' * 32, 'n': 'Library', 'k': 'files'};
    final channel = VoiceChannel.fromJson(own)!;
    expect(channel.toJson(), own);
    final first = {'c': offered, 'f': 'Sample', 'at': at};
    final saved = <String, String>{
      'voice_offers': jsonEncode([
        {'c': own, 'f': 'Sample', 'at': at},
        first,
      ]),
    };

    AppCore open() {
      final app = AppCore(now: () => day);
      app.running.add(core.CorePart(
        kept: saved,
        keep: (key, value) => saved[key] = value,
        begin: (running) => running.ringsBegin('test', [channel.seed]).ignore(),
      ));
      return app;
    }

    final app = open();
    final rings = await app.running.callRings().first;
    expect(VoiceChannel.of(rings.offers.single.channel).toJson(), offered);
    expect(rings.top?.name, 'Sample');
    await app.running.ringOffer(VoiceChannel.fromJson(next)!.wire, 'Other');
    await app.end();
    final second = {'c': next, 'f': 'Other', 'at': at};
    expect(jsonDecode(saved['voice_offers']!), [first, second]);

    final again = open();
    addTearDown(again.end);
    final after = await again.running.callRings().first;
    expect(after.offers.map((it) => it.name), ['Sample', 'Other']);
    await again.running.ringTaken(offered['s']!);
    expect(jsonDecode(saved['voice_offers']!), [second]);
  });
}
