import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:uplink_crypto/crypto.dart';

import '../support/circle_records.dart';
import '../support/open_space_fakes.dart' show FakeHub, FakeRoute;

/// The keys of the app's circles are kept in the system's key store, and nowhere else.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('keys that change together are written together, and the next start has them', () async {
    final written = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'secretKeep' && call.arguments['name'] == CircleKeys.secretsName) written.add(call.arguments['value'] as String);
      return null;
    });
    final app = AppState(), alice = KeysSigner(NetKeys.generate()), hub = FakeHub();
    final circles = Circles.instance..signerOverride = alice;
    await circles.start(app);
    final many = [for (var i = 0; i < 12; i++) (await circles.make(name: 'Circle $i'))!];
    await pumpEventQueue();

    written.clear();
    expect(await Future.wait([for (final c in many) circles.renewKeyNow(c)]), everyElement(isTrue));
    await circles.settled;
    await pumpEventQueue();
    expect([for (final c in many) circles.keyOf(c)], everyElement(1));
    expect(written, isNotEmpty);
    expect(written.length, lessThan(many.length));
    for (final c in many) {
      expect(written.last, contains(c.seed));
      expect(app.choice('circles', ''), isNot(contains((jsonDecode(written.last) as Map)['c'][c.seed].toString())));
    }

    final sealed = circles.keys.seal(many.first.seed, many.first.key, 'space', [1, 2, 3])!;
    final again = Circles.forTest(signer: alice, route: FakeRoute(hub, alice.id), keys: written.last);
    addTearDown(again.clear);
    final c = await again.join(circleOf(jsonDecode(jsonEncode(circles.bySeed(many.first.seed)!.toJson())))!);
    expect(again.keys.open(c.seed, c.key, 'space', sealed).clear, [1, 2, 3]);

    // Signed out, no key is left there.
    await circles.keys.wipe();
    for (final c in many) {
      expect((jsonDecode(written.last) as Map)['c'], isNot(contains(c.seed)));
    }
  });

  test('an explicit flush reports a store failure and a later save still runs', () async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('ghost_messaging/sms');
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var blocked = false;
    var writes = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'secretKeep' && call.arguments['name'] == CircleKeys.secretsName) {
        if (blocked) throw PlatformException(code: 'blocked');
        writes++;
      }
      return null;
    });
    final circles = Circles.forTest(signer: KeysSigner(NetKeys.generate()));
    addTearDown(circles.clear);
    await circles.start(AppState());
    await pumpEventQueue();
    blocked = true;
    await expectLater(circles.keys.wipe(), throwsA(isA<PlatformException>()));
    blocked = false;
    final before = writes;
    await circles.keys.wipe();
    expect(writes, greaterThan(before));
  });

  test('where the key store cannot be read nothing is sealed, and nothing written over what it has', () async {
    final written = <Object?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'secretRead') throw PlatformException(code: 'locked');
      if (call.method == 'secretKeep') written.add(call.arguments);
      return null;
    });
    final circles = Circles.forTest(signer: KeysSigner(NetKeys.generate()));
    addTearDown(circles.clear);
    await circles.start(AppState());
    final c = (await circles.make(name: 'Larks'))!;
    await circles.renewKeyNow(c);
    await pumpEventQueue();
    expect(circles.keys.seal(c.seed, c.key, 'space', [1]), isNull);
    expect(written, isEmpty);
  });
}
