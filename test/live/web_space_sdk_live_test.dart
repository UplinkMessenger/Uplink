// A circle's space opened to websites (CircleSpace.webSince; Matt, 2026-12-12), on a relay: the app's people in it as
// the circle's, and a page's visitor with the SDK, holding the space's link alone. Each shows what the other writes; what
// the circle said before, and the circle's bans and automod rules, as test/circle_keys_test.dart has them.
//
//     UPLINK_SDK=<a checkout of uplink-sdk, npm ci run in js/> UPLINK_LIVE=1 flutter test test/live/web_space_sdk_live_test.dart
//
// UPLINK_TEST_HUB=ws://127.0.0.1:8811/hub runs it on a relay of your own instead of the box.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/automod/automod.dart';
import 'package:ghost_messaging/net/carrier.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';

import 'live_kit.dart';

final _sdk = Platform.environment['UPLINK_SDK'] ?? '';
final _hub = Platform.environment['UPLINK_TEST_HUB'] ?? box.hub;

Future<HangoutRoom> _app(VoiceChannel channel, NetKeys keys, String name) async {
  final hub = HubCarrier(url: _hub, signer: KeysSigner(keys));
  addTearDown(hub.stop);
  unawaited(hub.start());
  await until(() => hub.state.value == CarrierState.up, () => hub.problem ?? hub.state.value.name);
  final room = HangoutRoom(channel: channel, route: HubVoiceRoute(hub), name: name, signer: KeysSigner(keys));
  addTearDown(room.close);
  await room.open();
  await until(() => room.reached, () => '$name never got into the room');
  return room;
}

void main() {
  openNetwork();

  test('a circle\'s space opened to websites: the app and a page with the SDK read each other, and only since it was opened', () async {
    final ownerKeys = NetKeys.generate();
    final made = VoiceChannel.make('Website', owner: NetCrypto.hex(ownerKeys.public), kind: SpaceKind.text);
    VoiceChannel inCircle(int? web) => VoiceChannel(seed: made.seed, name: made.name, owner: made.owner, kind: made.kind, circle: circleSeed, web: web);
    final now = DateTime.now().millisecondsSinceEpoch;
    // Opened a moment from now, so that what is said first is from before.
    final opens = now + 4000;
    final owner = await _app(inCircle(opens), ownerKeys, 'Owner'), member = await _app(inCircle(opens), NetKeys.generate(), 'Member');
    expect(owner.send('said before it was opened'), isTrue);
    await until(() => member.messages.any((m) => m.text == 'said before it was opened'), () => 'the member never had the first words');
    await Future<void>.delayed(Duration(milliseconds: opens - DateTime.now().millisecondsSinceEpoch + 200));
    await owner.mirrorToWeb(removed: {'a' * 40}, rules: const AutomodRules(level: AutomodLevel.strict));

    final p = await Process.start('node', ['test/live/automod_sdk_peer.mjs', _sdk, owner.channel.link, _hub, 'Visitor']);
    addTearDown(p.kill);
    unawaited(p.stderr.transform(utf8.decoder).forEach(stderr.write));
    final lines = StreamIterator(p.stdout.transform(utf8.decoder).transform(const LineSplitter()));
    Future<Map<String, Object?>> answer() async {
      if (!await lines.moveNext().timeout(const Duration(seconds: 30))) fail('the page stopped');
      return (jsonDecode(lines.current) as Map).cast();
    }

    Future<Map<String, Object?>> say(Map<String, Object?> c) {
      p.stdin.writeln(jsonEncode(c));
      return answer();
    }

    Future<Map<String, Object?>> pageShows(bool Function(Map<String, Object?>) done, String why) async {
      final end = DateTime.now().add(const Duration(seconds: 20));
      for (var s = await say({'do': 'state'});; s = await say({'do': 'state'})) {
        if (done(s)) return s;
        if (DateTime.now().isAfter(end)) fail('$why: $s');
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }

    await answer();
    expect((await say({'do': 'send', 'text': 'hello from the website'}))['error'], isNull);
    await until(() => owner.messages.any((m) => m.text == 'hello from the website') && member.messages.any((m) => m.text == 'hello from the website'), () => 'the app never showed the page\'s words');
    expect(member.send('hello from the app'), isTrue);
    final s = await pageShows((s) => (s['texts'] as List).contains('hello from the app') && s['level'] == 'strict', 'the page never showed the app\'s words or took the circle\'s rules');
    expect(s['texts'], isNot(contains('said before it was opened')));

    // What a member takes back goes from the page.
    final mine = member.messages.firstWhere((m) => m.text == 'hello from the app');
    member.delete(mine);
    await pageShows((s) => !(s['shown'] as List).contains(mine.id), 'the page went on showing what was taken back');
  }, skip: live && _sdk.isNotEmpty ? false : 'needs UPLINK_LIVE=1 and UPLINK_SDK', timeout: const Timeout(Duration(minutes: 3)));
}

final circleSeed = NetCrypto.hex(NetCrypto.randomBytes(32));
