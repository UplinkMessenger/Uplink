// Faults found in the relay audit (docs/reports/audit/relay.md), each kept as a test: two devices writing at once, a history
// frame lost on the way in, and a slow or broken link when the app picks its relay.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/chat/kept_lists.dart';
import 'package:ghost_messaging/net/auto_relay.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/official_relays.dart';
import 'package:ghost_messaging/plugins/plugin_sync.dart';
import 'package:ghost_relay/hub.dart';

import '../plugins/plugin_sync_test.dart' show FakeDevice, FakeRelay;
import '../support/hub_pair.dart';

class _Switching extends FakeDevice {
  _Switching(super.relay);

  @override
  Future<void> turn(String id, bool on) async {
    await super.turn(id, on);
    // A second writer commits its profile while the first applies a switch.
    await keep({
      ...relay.opened()!,
      'profile': {
        'words': {'t': 101, 'name': 'New'},
      },
    });
  }
}

Future<void> _up(HubCarrier c) async {
  await c.start();
  for (var i = 0; i < 200 && c.state.value != CarrierState.up; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(c.state.value, CarrierState.up);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a plugin write preserves an intervening profile edit', () async {
    final relay = FakeRelay(NetCrypto.randomBytes(32));
    final device = _Switching(relay)
      ..plugins.addAll({'translate': false, 'quiet': true})
      ..explicit.add('quiet');
    device.sync = PluginSync(host: device);
    await device.keep(
      PluginSyncList.blobWith(
        {
          'profile': {
            'words': {'t': 100, 'name': 'Old'},
          },
        },
        {'translate': const SyncedPlugin(on: true, at: 90)},
      ),
    );
    await device.sync!.sync();
    expect(device.turns, ['translate on']);
    expect(relay.writes, 3);
    expect(
      PluginSyncList.parse(relay.opened()!['plugins']).keys,
      contains('quiet'),
    );
    expect(((relay.opened()!['profile'] as Map)['words'] as Map)['t'], 101);
  });

  test('list sync ignores scalar switches', () async {
    final app = AppState()..set('inbox_on_slack', 'off');
    final lists = KeptLists.forTest(
      read: () async => {
        'v': 1,
        'inbox': {'inbox_on_slack': 'on'},
      },
      write: (_) async {},
    )..app = app;
    await lists.pull();
    expect(app.choice('inbox_on_slack', ''), 'off');
  });

  test('desktop preserves phone edits while saving a link', () async {
    const pin = 'inbox_telegram_pinned';
    Map<String, Object?> cloud = {
      'v': 1,
      'inbox': {pin: 'one'},
    };
    final app = AppState();
    final lists =
        KeptLists.forTest(
            read: () async => cloud,
            write: (v) async => cloud = v,
          )
          ..app = app
          ..shares = (k) => k == ChatLinks.key;
    await lists.pull();
    cloud = {
      'v': 1,
      'inbox': {pin: 'one\u001ftwo'},
    };
    app.set(ChatLinks.key, '10\u001em:telegram:one\u001ep1');
    await lists.push();
    expect((cloud['inbox'] as Map)[pin], 'one\u001ftwo');
    expect((cloud['inbox'] as Map)[ChatLinks.key], isNotEmpty);
  });

  test('selection leaves a broken edge even for a slower home', () {
    final edge = officialRelays.firstWhere((r) => r.code == 'fra');
    RelayStatus? sample(OfficialRelay relay) {
      if (relay == edge) {
        return RelayStatus(
          up: true,
          ms: 15,
          links: {'sea': (up: false, ms: null)},
          at: DateTime.now(),
        );
      }
      if (relay.home) {
        return RelayStatus(up: true, ms: 95, at: DateTime.now());
      }
      return null;
    }

    expect(fasterRelay(edge.hub, sample), officialRelays.first);
  });

  test(
    'a short first hop loses even with a larger second hop to the room server',
    () {
      final home = officialRelays.first;
      final edge = officialRelays.firstWhere((r) => r.code == 'fra');
      RelayStatus? sample(OfficialRelay relay) {
        if (relay == edge) {
          return RelayStatus(
            up: true,
            ms: 20,
            links: {'sea': (up: true, ms: 155)},
            at: DateTime.now(),
          );
        }
        if (relay.home) {
          return RelayStatus(up: true, ms: 95, at: DateTime.now());
        }
        return null;
      }

      expect(fasterRelay(home.hub, sample), isNull);
    },
  );

  test(
    'ordinary join recovers an undelivered history frame on reconnect',
    () async {
      var now = DateTime.utc(2026, 12, 1);
      final memory = MemoryHub(Hub(now: () => now));
      HubCarrier make() => HubCarrier(
        url: memory.url,
        signer: KeysSigner(NetKeys.generate()),
        dial: memory.dial,
      );
      final a = make(), b = make();
      addTearDown(a.stop);
      addTearDown(b.stop);
      final room = 'a' * 32, token = 'b' * 64;
      await _up(a);
      await a.join(room, token);
      a.sendRoom(room, Uint8List.fromList([42]), keep: true);
      expect(await a.alive(), isTrue);
      expect(memory.hub.keptIn(room), 1);
      now = now.add(const Duration(minutes: 1));
      final got = <int>[];
      var saved = 0;
      b.rememberJoinedAt = (_, at) => saved = at;
      final sub = b.roomPackets.listen((p) => got.addAll(p.bytes));
      addTearDown(sub.cancel);
      await _up(b);
      // Model an interrupted binary backlog. The join reply gets through.
      final first = memory.pairs.last
        ..dropToApp = (v) => v is List<int> && v.first == 2;
      await b.join(room, token);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(first.dropped, 1);
      expect(saved, 0);
      await b.stop();
      // Reconnection automatically rejoins each subscribed room once.
      await _up(b);
      expect(await b.alive(), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(got, [42]);
      expect(saved, now.millisecondsSinceEpoch);
    },
  );
}
