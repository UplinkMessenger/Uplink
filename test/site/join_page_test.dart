// The website's join page reads the app's links as the app does: a blend's invite, and an open space's kind.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:uplink_crypto/crypto.dart';

import '../support/website.dart';

void main() {
  if (withoutWebsite != null) return test("the join page reads the app's links", () {}, skip: withoutWebsite);

  test('the join page reads an invite as the app does (website/public/join/voice.js)', () async {
    if ((await Process.run('which', ['node'])).exitCode != 0) return markTestSkipped('no node on this machine');
    final ownerKey = NetCrypto.hex(NetKeys.generate().public);
    final seed = NetCrypto.hex(NetCrypto.randomBytes(32)), secret = NetCrypto.hex(NetCrypto.randomBytes(32));
    final inv = BlendInvite(seed: seed, secret: secret, hostOwner: ownerKey, hostName: 'Night Öwls', hostHue: 'purple', name: 'Owls × Rockets ✨', kind: SpaceKind.text, made: 1764400000000);
    final old = 'https://gogho.st/join/#b.${base64Url.encode(utf8.encode(jsonEncode({'s': seed, 'x': secret, 'o': ownerKey, 'hn': 'Night Owls', 'hh': 'purple', 'n': 'Lounge'}))).replaceAll('=', '')}';
    const code = "const m = await import(process.argv[1]); console.log(JSON.stringify(process.argv.slice(2).map((l) => m.readBlendLink(l.slice(l.indexOf('#'))))));";
    final ran = await Process.run('node', ['--input-type=module', '-e', code, '${Directory.current.path}/website/public/join/voice.js', inv.link, old, 'https://gogho.st/join/#c.${'a' * 64}', '#$seed.TG91bmdl']);
    expect(ran.exitCode, 0, reason: '${ran.stderr}');
    final read = jsonDecode('${ran.stdout}'.trim()) as List;
    expect(read[0], {'name': 'Owls × Rockets ✨', 'host': 'Night Öwls', 'made': 1764400000000, 'relay': ''});
    expect(read[1], {'name': 'Lounge', 'host': 'Night Owls', 'made': 0, 'relay': ''});
    expect([read[2], read[3]], [null, null], reason: 'a circle\'s link and a space\'s are not a blend\'s invite');
    // And the page hands it on rather than calling it no space.
    final page = File('website/public/join/index.html').readAsStringSync();
    expect(page, contains('readBlendLink(location.hash)'));
    expect(page, contains("'ghostmsg://join/' + location.hash"));
  });

  test("the join page knows an open space's link, and offers its call", () {
    expect(File('website/public/voice.js').readAsStringSync(), contains('(voice|text|files|open)'));
    expect(File('website/public/join/index.html').readAsStringSync(), contains("link.kind !== 'voice' && link.kind !== 'open'"));
  });
}
