import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/own_room.dart';
import 'package:ghost_messaging/ui/shell/rail_order.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:uplink_core/uplink_core.dart' show OwnHow;
import 'package:uplink_crypto/crypto.dart';

import 'support/hub_pair.dart';
import 'support/network.dart';
import 'support/shared_record.dart';

/// Rail messages now travel inside the core, without Net.listen or Net.sendMine.
/// Observe their sealed frames at the in-memory hub used by the network tests.
class _Identity extends Fake implements Net {
  _Identity(this.id);
  @override
  final String id;
}

class _Device extends Device {
  _Device(MemoryHub hub, FakeAsync async, NetKeys keys, String name)
      : super(hub, device: name, keys: keys, mine: NetCrypto.sha256(const [1]), pace: saysNothing,
          core: () => AppCore(network: _Identity(keys.id), now: async.getClock(DateTime.now()).now)) {
    use(hub);
    core.keepRail(app);
    rail = RailOrder(core, app);
    connect();
  }

  final app = AppState();
  late final RailOrder rail;
  String get kept => app.choice('rail_order', '');
  List<Went> get sends => went.where((it) => it.envelope.kind == 'rail-mine').toList();

  Future<void> close() async {
    await leave();
    await core.end();
  }
}

const _all = ['c:owls', 'c:book', 'w:slack:T1'];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
  });

  Future<void> run(void Function(FakeAsync, _Device mac, _Device phone) what, {bool start = true}) async {
    var closed = 0;
    final clock = FakeAsync();
    clock.run((async) {
      final keys = NetKeys.generate(), hub = MemoryHub();
      final mac = _Device(hub, async, keys, 'mac'), phone = _Device(hub, async, keys, 'phone');
      async.flushMicrotasks();
      for (final it in [mac, phone]) {
        expect(it.own!.joined, isTrue);
        if (start) it.core.start();
      }
      // A room keeps the order only once another device has been heard there.
      phone.board!.sendToOwn(Envelope(kind: 'words', ack: false), key: phone.mine, room: OwnHow.live, relay: false);
      async.flushMicrotasks();
      expect(mac.own!.siblings, isTrue);
      mac.went.clear();
      phone.went.clear();
      what(async, mac, phone);
      // HubCarrier acknowledges replay on the next event, after its
      // listeners have stored the packets. Finish it before closing.
      async.elapse(Duration.zero);
      mac.close().then((_) => closed++);
      phone.close().then((_) => closed++);
      hub.hub.stop();
    });
    // Stream cancellations may complete in the outer zone. Drain both
    // queues without advancing the devices' clocks past any alarm.
    clock.elapse(Duration.zero);
    for (var i = 0; closed != 2 && i < 10; i++) {
      await pumpEventQueue(times: 1);
      clock.elapse(Duration.zero);
    }
    expect(closed, 2);
    expect(clock.nonPeriodicTimerCount, 0, reason: clock.pendingTimersDebugString.join('\n'));
  }

  test('a folder made on one is on the other, sent once and kept for it; open or closed is each one\'s own', () => run((async, mac, phone) {
    String? id;
    mac.rail.change.railCombine(present: _all, key: 'c:book', onto: 'c:owls').then((it) => id = it);
    async.flushMicrotasks();
    mac.rail.change.railRename(id!, 'Work');
    mac.rail.change.railToggle(id!);
    async.elapse(const Duration(seconds: 2));
    final sent = mac.told.where((e) => e.kind == 'rail-mine').single;
    expect(sent.ack, isTrue);
    expect(mac.sends.map((s) => s.room), unorderedEquals([OwnHow.kept, null]));
    expect(mac.sends.every((s) => s.sealed && s.envelope.id == sent.id), isTrue);
    final there = phone.rail.folder(id!)!;
    expect(there.items, ['c:owls', 'c:book']);
    expect((there.name, there.open), ('Work', false));
    expect(mac.rail.folder(id!)!.open, isTrue);
    expect(phone.app.choice('rail_order', ''), contains('Work'));
  }));

  test('only what is sealed and from this account is heard, and another device that says it is here is answered', () => run((async, mac, phone) {
    final order = Envelope(kind: 'rail-mine', body: {'at': 10, 'order': '["c:book","c:owls"]'}), hello = Envelope(kind: OwnRoom.helloKind, body: {'d': 'desktop'});
    final other = NetKeys.generate();
    mac.knows(other);
    mac.board!.know();
    void deliver(Envelope what, {String from = 'mine', bool sealed = true}) {
      // Separate packet IDs ensure a refused attempt cannot mask the next check.
      mac.given(from == 'mine' ? mac.keys : other, Envelope(kind: what.kind, body: what.body), sealed: sealed, device: 'desktop');
      async.flushMicrotasks();
    }

    mac.core.running.netKeys(false, [(who: mac.id, key: null)]);
    deliver(order);
    mac.core.running.netKeys(false, [(who: mac.id, key: mac.mine)]);
    deliver(order, sealed: false);
    deliver(order, from: 'other');
    deliver(hello, from: 'other');
    for (final body in <Map<String, Object?>>[{}, {'at': 99}, {'at': 'x', 'order': '[]'}, {'at': 99, 'order': '{'}]) {
      deliver(Envelope(kind: 'rail-mine', body: body));
    }
    expect(mac.kept, '');
    expect(mac.sends, isEmpty);
    deliver(order);
    expect(mac.kept, '["c:book","c:owls"]');
    deliver(hello);
    expect((mac.sends.single.room, mac.sends.single.sealed), (OwnHow.live, true));
    expect(mac.sends.single.envelope.body, {'at': 10, 'order': '["c:book","c:owls"]', 'ask': 1});
  }));

  test('a change made with no network is sent once there is one', () => run((async, mac, phone) {
    mac.relay.down = true;
    mac.pair!.cut();
    async.flushMicrotasks();
    mac.rail.change.railPlace(present: _all, id: 'c:owls');
    async.elapse(const Duration(seconds: 10));
    expect(jsonDecode(mac.app.choice('rail_order_sync', '')), containsPair('told', 0));
    expect(mac.sends, isEmpty);
    mac.relay.down = false;
    async.elapse(const Duration(seconds: 5));
    expect(mac.told.where((e) => e.kind == 'rail-mine').single.body['order'], '["c:book","w:slack:T1","c:owls"]');
  }));

  recordTest('the order is in the account\'s record once there is one, and a newer from there is this device\'s', (async, relay) {
    (SharingDevice, RailOrder) device() {
      final it = SharingDevice(relay, parts: (_) => const [])..open();
      return (it, RailOrder(it.seat..keepRail(it.app), it.app));
    }

    final (mac, macRail) = device();
    final (phone, phoneRail) = device();
    passRecord(async, [mac, phone]);
    expect(relay.lines, isEmpty);
    macRail.change.railPlace(present: _all, id: 'c:owls');
    passRecord(async, [mac, phone]);
    expect(phoneRail.arrange(_all).last.items, ['c:owls']);
    // An older one of another device doesn't stand over it.
    final whole = relay.value, writes = relay.writes;
    (whole['items'] as Map)['own:rail:order'] = {'n': 1, 'd': 'z', 'at': 1, 'value': {'at': 1, 'order': '["c:owls"]'}};
    relay.value = whole;
    passRecord(async, [mac, phone]);
    expect(phoneRail.arrange(_all).last.items, ['c:owls']);
    expect(relay.writes, writes + 1, reason: 'and the record has the newer again');
  });

  test('nothing is said to other devices where the app runs no network of the account\'s', () => run((async, mac, phone) {
    mac.rail.change.railPlace(present: _all, id: 'c:owls');
    async.elapse(const Duration(minutes: 1));
    expect(mac.sends, isEmpty);
    expect(phone.kept, '');
  }, start: false));
}
