import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/voice.dart';

class _Phone implements SmsCalls, OwnNetworkCalls {
  final requests = <Map>[];
  Map<String, Object?> list = {};

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method != 'voice') return null;
    final message = (arguments as Map)['what'] as Map;
    requests.add(message);
    return (message['op'] == 'list' ? list : {'ok': true}) as T;
  }
}

class _Route extends Fake implements VoiceRoute {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('paired channel list, stamps, missed removals and phone relays', () async {
    final voice = Voice.instance;
    final calls = Sms.calls;
    final a = VoiceChannel(seed: 'a' * 64, name: 'Music 🎶', mine: true, kind: SpaceKind.open);
    final b = VoiceChannel(seed: 'b' * 64, name: 'Lunch', group: 'group');
    final c = VoiceChannel(seed: 'c' * 64, name: 'Notes', kind: SpaceKind.text);
    final d = VoiceChannel(seed: 'd' * 64, name: 'Shared', circle: 'here');
    final e = VoiceChannel(seed: 'e' * 64, name: 'Files', kind: SpaceKind.files);
    addTearDown(() async {
      Sms.calls = calls;
      voice.deskClock = DateTime.now;
      voice.testRoute = null;
      await voice.clearTestSpaces();
    });
    voice.own = [a, b, c, d, a, e];
    final answer = await voice.answerDesk({'op': 'list'}) as Map;
    final recorded = <String, Object?>{
      'list': answer,
      'same': await voice.answerDesk({'op': 'list', 'have': answer['stamp']}),
      'relays': [
        for (final raw in [null, 7, '', 'relay.example.com', 'wss://relay.example.com/hub', Net.defaultHub, 'wss://satellite.im/hub', 'wss://${'x' * 300}.example.com/hub'])
          {'said': raw, 'answer': Voice.hubFromPhone(raw)},
      ],
    };
    recorded['invalid'] = await voice.answerDesk({'op': 'add', 's': 'bad', 'n': 'Invalid'});
    recorded['add'] = await voice.answerDesk({'op': 'add', 's': a.seed, 'n': a.name, 'k': 'open'});
    recorded['removed'] = await voice.answerDesk({'op': 'forget', 's': a.seed});
    recorded['stale'] = await voice.answerDesk({'op': 'add', 's': a.seed, 'n': a.name});
    final phone = _Phone();
    Sms.calls = phone;
    voice.own = [e];
    final sync = <Object>[];
    for (final second in [0, 8, 119, 120, 121, 3599, 3600, 3608]) {
      voice.deskClock = () => DateTime.utc(2025).add(Duration(seconds: second));
      phone.list = second == 0 || second == 3600
          ? {
              'channels': [
                {'s': b.seed, 'n': b.name, 'g': b.group},
                a.toJson(), c.toJson(), {'s': 'z' * 64, 'n': 'bad'}, null,
              ],
              'stamp': 'one',
              'name': 'House',
            }
          : {'same': 1, 'stamp': 'one'};
      phone.requests.clear();
      await voice.syncNow();
      sync.add({
        'second': second,
        'requests': [...phone.requests],
        'channels': [for (final channel in voice.channels) [channel.name, channel.group, channel.kind.name]],
      });
    }
    recorded['sync'] = sync;
    final refusals = <String>[];
    for (final channel in [a, c, e]) {
      voice.testRoute = channel == a ? null : _Route();
      try {
        await voice.join(channel);
        fail('unexpectedly joined');
      } on StateError catch (error) {
        refusals.add(error.message);
      }
    }
    recorded['refusals'] = refusals;
    final fixture = File('native/core/vectors/space_pairing_v1.json');
    expect(recorded, jsonDecode(fixture.readAsStringSync()));
  });

  test('sync offers the personal list published by a removal', () async {
    final voice = Voice.instance;
    final calls = Sms.calls;
    final phone = _Phone();
    final departed = VoiceChannel(seed: '1' * 64, name: 'Gone');
    final old = VoiceChannel(seed: '2' * 64, name: 'Old');
    final current = VoiceChannel(seed: '3' * 64, name: 'Current');
    addTearDown(() async {
      Sms.calls = calls;
      await voice.clearTestSpaces();
    });
    await voice.takeShared(departed);
    await voice.takeShared(current);
    // Model a stale view at the instant the answer arrives. Saving the phone's
    // removal publishes the actual list before any invitations are sent.
    voice.own = [departed, old];
    phone.list = {'gone': [departed.seed], 'channels': []};
    Sms.calls = phone;
    await voice.syncNow();
    expect(voice.removed(departed.seed), isTrue);
    expect(voice.own.map((c) => c.seed), [current.seed]);
    expect(phone.requests.first['op'], 'list');
    expect(phone.requests.skip(1), [
      {'op': 'add', 's': current.seed, 'n': current.name},
    ]);
  });
}
