import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/account_crypto.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/curl_sync.dart';
import 'package:ghost_messaging/inbox/inbox.dart' show InboxState;
import 'package:ghost_messaging/me/me.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/plugins/plugin_sync.dart';
import 'package:ghost_relay/handles.dart';
import 'package:ghost_relay/hub.dart';
import 'package:ghost_relay/relay.dart';

import '../inbox/map_helper.dart' show MapHelper;

/// The counter `n` in the account's sealed blob (the extension's audit, 2026-12-11, finding L4): the blob said nothing
/// of which copy it was, so a relay could hand back an older one, and a service the person stopped syncing came back.
/// Against a real relay over a real socket, as test/net/curl_relay_test.dart is; the relay here is honest, so an older
/// copy is put there by a device that has seen nothing (which writes a low `n`), or raw, past Me.

Future<void> _until(bool Function() done, {String? reason}) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue, reason: reason);
}

/// Plugin sync's device, with one plugin switched on by hand, so it has a list to write.
class _Weather extends PluginSync {
  @override
  List<core.PluginHere> here() => const [(id: 'weather', on: true, signedIn: false, version: null, chosen: true)];
}

/// A network that is signed in to.
class _Slack with MapHelper {
  @override
  Stream<Map<String, Object?>> get heard => _out.stream;
  final _out = StreamController<Map<String, Object?>>.broadcast();
  @override
  void say(Map<String, Object?> line) => scheduleMicrotask(() => _out.add({'id': line['id'], 'ok': true, 'result': {'linked': true, 'connected': true, 'me': 'me-1', 'name': 'Matt', 'handle': 'matt'}}));
  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Relay relay;
  late int port;
  late Directory dir;
  final words = AccountCrypto.wordsOf(List.filled(16, 3));
  final key = Me.curlKeyOf(words);
  const wait = Duration(seconds: 5);

  // What a device keeps of the highest number it has seen, and where: by a name that says nothing of the account.
  final seenAs = 'curl_n_${NetCrypto.hex(NetCrypto.derive(key, 'curl counter')).substring(0, 16)}', seenAt = '${seenAs}_at';
  // From when a copy without a number is refused by a device that has seen one with it.
  final needed = DateTime.utc(2027, 2, 1);

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async => call.method == 'secretRead' && (call.arguments as Map)['name'] == 'account_words' ? words.join(' ') : null,
    );
    dir = Directory.systemTemp.createTempSync('curln');
    relay = Relay(hub: Hub(handles: Handles(dataDir: dir, config: const HandlesConfig(publicUrl: 'http://127.0.0.1'))));
    port = await relay.start(port: 0);
  });
  tearDown(() async {
    await relay.stop();
    dir.deleteSync(recursive: true);
  });

  // Every device is the one identity, one after the other: the relay takes each for the last come back, so only the
  // newest is connected. [back] connects one again.
  final keys = NetKeys.generate();
  HubCarrier? live;
  tearDown(() async {
    await live?.stop();
    live = null;
  });
  Future<(Me, AppState, Future<void> Function() back, HubCarrier Function() hub)> device({Map<String, String> had = const {}}) async {
    final me = Me.forTest();
    late HubCarrier hub;
    Future<void> connect() async {
      // The one before lets go first: left connected, it would come back by itself and put this one off in turn.
      await live?.stop();
      live = hub = HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys), now: () => me.curlNow());
      await hub.start();
      await _until(() => hub.state.value == CarrierState.up, reason: hub.problem);
    }

    await connect();
    final routes = ValueNotifier(0);
    final app = AppState()..set('acct_address', 'acct-1');
    had.forEach(app.set);
    await me.start(AppMeStore(app), routes, () => hub);
    addTearDown(() => me.seat.running.end());
    return (
      me,
      app,
      () async {
        await connect();
        routes.value++;
        await _until(() => me.reachable);
      },
      () => hub,
    );
  }

  /// [whole] put on the relay as it is, with no counter added: what an Uplink before this one, or a relay handing
  /// back an old copy, leaves there.
  Future<void> raw(Me by, HubCarrier hub, Object whole) async {
    expect(hub.sayHandles({'dir': 'curl-keep', 'blob': base64Encode(NetCrypto.seal(key, utf8.encode(whole is String ? whole : jsonEncode(whole))))}), isTrue);
    // The relay answers in order: once the reading after it is answered, the write is in.
    await by.curlKept().timeout(wait);
  }

  int seen(AppState app) => int.tryParse(app.choice(seenAs, '')) ?? 0;

  /// Signs in to Slack on the device of [me], and has that kept for the account.
  Future<void> share(Me me, AppState app) async {
    final folder = Directory('${dir.path}/slack')..createSync();
    File('${folder.path}/sessions.json').writeAsStringSync('[{"team":"T1","token":"xoxc","cookies":{"d":"dee"}}]');
    final slack = AccountHelper(slackService, link: () async => _Slack().lines, folder: folder.path);
    await slack.start(AppState());
    await _until(() => slack.state == InboxState.ready);
    final sync = CurlSync.forTest(networks: () => [slack])..begin(app, seat: me.seat)..share('slack', {'d': 'dee', 'token': 'xoxc'});
    await sync.pull().timeout(const Duration(seconds: 10));
  }

  /// Has each of what writes there try to: the plugins switched on, a sign-in, the profile's words.
  Future<void> all(Me me, AppState app) async {
    await share(me, app);
    me.setProfile(bio: 'hello');
    await me.syncOwnWords().timeout(const Duration(seconds: 10));
    await (_Weather()..begin(app, me.seat)).sync();
  }

  final discord = {
    'discord': {'cookies': {'token': 'x' * 40}, 'at': 1, 'from': 'Chrome'},
  };

  test('every writer raises the counter, and the sign-ins, the plugin list and the profile\'s words are all still there', () async {
    final (me, store, _, _) = await device();
    // A map made afresh, with no counter of its own.
    await me.curlKeep({'v': 1, 'entries': discord}).timeout(wait);
    var kept = (await me.curlKept(strict: true).timeout(wait))!;
    expect(kept['n'], 1);
    expect(seen(store), 1);

    // The plugins that are on.
    await (_Weather()..begin(store, me.seat)).sync();
    kept = (await me.curlKept(strict: true).timeout(wait))!;
    expect(kept['n'], 2);

    // The profile's words.
    me.setProfile(bio: 'hello');
    await me.syncOwnWords().timeout(const Duration(seconds: 10));
    kept = (await me.curlKept(strict: true).timeout(wait))!;
    expect(kept['n'], 3);

    // A sign-in made on this device.
    await share(me, store);
    kept = (await me.curlKept(strict: true).timeout(wait))!;
    expect(kept['n'], 4);
    expect(seen(store), 4);

    expect((kept['entries'] as Map)['discord'], discord['discord']);
    expect(((kept['entries'] as Map)['slack'] as Map)['cookies'], {'d': 'dee', 'token': 'xoxc'});
    expect((kept['plugins'] as Map)['list'], {'weather': {'on': true, 'at': isA<int>()}});
    expect((((kept['profile'] as Map)['words']) as Map)['t'], isA<int>());

    // A device that comes later takes the counter from what it reads, and writes above it.
    final (later, laterStore, _, _) = await device();
    expect(seen(laterStore), 0);
    kept = (await later.curlKept(strict: true).timeout(wait))!;
    expect(seen(laterStore), 4);
    await later.curlKeep({...kept, 'entries': const <String, Object?>{}}).timeout(wait);
    expect((await later.curlKept(strict: true).timeout(wait))!['n'], 5);
  });

  test('a copy older than one this device has seen is refused, not taken for none, and nothing is written over it', () async {
    final (phone, phoneStore, phoneBack, _) = await device();
    await phone.curlKeep({'v': 1, 'entries': const <String, Object?>{}}).timeout(wait);
    await phone.curlKeep({'v': 1, 'entries': const <String, Object?>{}}).timeout(wait);
    // The person stopped syncing Discord: the newest copy holds no sign-ins.
    await phone.curlKeep({'v': 1, 'entries': const <String, Object?>{}}).timeout(wait);
    expect(seen(phoneStore), 3);

    // The copy from before, with Discord in it, is what the relay holds again (n: 1, from a writer that saw nothing).
    final (other, _, _, otherHub) = await device();
    await raw(other, otherHub(), {'v': 1, 'n': 1, 'entries': discord});
    expect((await other.curlKept(strict: true).timeout(wait))!['n'], 1);

    await phoneBack();
    expect(await phone.curlKept().timeout(wait), isNull, reason: 'nothing is applied from it');
    await expectLater(phone.curlKept(strict: true).timeout(wait), throwsA(isA<MeError>()));
    expect(seen(phoneStore), 3);

    // None of the writers puts anything over what it couldn't read.
    await all(phone, phoneStore);
    final (reader, _, _, _) = await device();
    final there = (await reader.curlKept(strict: true).timeout(wait))!;
    expect(there, {'v': 1, 'entries': discord, 'n': 1});

    // A copy at least as new as the newest seen is read again.
    await reader.curlKeep({...there, 'n': 2, 'entries': const <String, Object?>{}}).timeout(wait);
    await phoneBack();
    expect((await phone.curlKept(strict: true).timeout(wait))!['n'], 3);
  });

  test('a copy with no counter is read for now; from the day it is needed, only by a device that has never seen one', () async {
    final (me, store, _, hub) = await device();
    await raw(me, hub(), {'v': 1, 'entries': discord});
    expect(await me.curlKept(strict: true).timeout(wait), {'v': 1, 'entries': discord});
    expect(seen(store), 0);
    // Written back, it has one.
    await me.curlKeep({'v': 1, 'entries': discord}).timeout(wait);
    expect(seen(store), 1);

    // Without one again (an Uplink before this one made the blob anew): still read, and the next write is above
    // what this device saw.
    await raw(me, hub(), {'v': 1, 'entries': discord});
    expect(await me.curlKept(strict: true).timeout(wait), {'v': 1, 'entries': discord});
    await me.curlKeep({'v': 1, 'entries': discord}).timeout(wait);
    expect((await me.curlKept(strict: true).timeout(wait))!['n'], 2);

    // From the day: refused here, read by a device that has seen none.
    await raw(me, hub(), {'v': 1, 'entries': discord});
    me.curlNow = () => needed;
    expect(await me.curlKept().timeout(wait), isNull);
    await expectLater(me.curlKept(strict: true).timeout(wait), throwsA(isA<MeError>()));
    me.curlNow = () => needed.subtract(const Duration(seconds: 1));
    expect(await me.curlKept(strict: true).timeout(wait), isNotNull);
    final (fresh, _, _, _) = await device();
    fresh.curlNow = () => needed;
    expect(await fresh.curlKept(strict: true).timeout(wait), {'v': 1, 'entries': discord});
  });

  test('"nothing is kept", from the relay a numbered copy was seen at, is not believed, and nothing is written over it', () async {
    final (me, store, _, hub) = await device();
    await me.curlKeep({'v': 1, 'entries': discord, 'plugins': {'kept': true}}).timeout(wait);
    expect(seen(store), 1);
    expect(store.choice(seenAt, ''), 'ws://127.0.0.1:$port/hub');

    // The relay's slot emptied, past Me: what a relay answering "none" looks like.
    expect(hub().sayHandles({'dir': 'curl-keep', 'blob': ''}), isTrue);
    expect(me.curlLost.value, isFalse);
    expect(await me.curlKept().timeout(wait), isNull);
    expect(me.curlLost.value, isTrue, reason: 'what Settings › Plugins says, since the writers fail quietly');
    await expectLater(me.curlKept(strict: true).timeout(wait), throwsA(isA<MeError>()));

    // None of the writers makes a blob anew in its place.
    await all(me, store);
    final (reader, _, _, _) = await device();
    expect(await reader.curlKept(strict: true).timeout(wait), isNull, reason: 'a device that has seen nothing reads none, and nothing was written');
  });

  test('on a relay moved to, where this device has seen no copy, nothing kept is nothing kept', () async {
    // This relay keeps nothing; the copy this device saw was at another.
    final (again, againStore, _, _) = await device(had: {seenAs: '1', seenAt: 'wss://elsewhere.example/hub'});
    expect(await again.curlKept(strict: true).timeout(wait), isNull);
    expect(again.curlLost.value, isFalse);
    await again.curlKeep({'v': 1, 'entries': discord}).timeout(wait);
    // Written above what it saw, and this relay is now the one.
    expect((await again.curlKept(strict: true).timeout(wait))!['n'], 2);
    expect(againStore.choice(seenAt, ''), 'ws://127.0.0.1:$port/hub');
  });

  test('a stale writer is rejected after reconnect and the first edit survives', () async {
    final (a, aStore, aBack, _) = await device();
    await a.curlKeep({'v': 1, 'entries': const <String, Object?>{}}).timeout(wait);
    final aRead = (await a.curlKept(strict: true).timeout(wait))!;
    final (b, bStore, _, _) = await device();
    final bRead = (await b.curlKept(strict: true).timeout(wait))!;
    await b.curlKeep({...bRead, 'entries': discord}).timeout(wait);
    await aBack();
    await expectLater(a.curlKeep({...aRead, 'entries': {'slack': 1}}).timeout(wait), throwsA(isA<MeError>().having((e) => e.code, 'code', 'conflict')));
    expect((seen(aStore), seen(bStore)), (2, 2), reason: "the reconnect refresh saw the accepted edit");
    final left = (await a.curlKept(strict: true).timeout(wait))!;
    expect(left, {'v': 1, 'entries': discord, 'n': 2});
    final (bAgain, _, _, _) = await device();
    expect((await bAgain.curlKept(strict: true).timeout(wait))!['n'], 2);
  });

  test('a blob that does not open is never taken for none by a writer', () async {
    final (me, store, _, hub) = await device();
    expect(hub().sayHandles({'dir': 'curl-keep', 'blob': base64Encode(utf8.encode('not sealed with the account\'s key at all'))}), isTrue);
    expect(await me.curlKept().timeout(wait), isNull);
    await expectLater(me.curlKept(strict: true).timeout(wait), throwsA(isA<MeError>()));
    await all(me, store);
    await expectLater(me.curlKept(strict: true).timeout(wait), throwsA(isA<MeError>()), reason: 'still the one that does not open');
  });
}
