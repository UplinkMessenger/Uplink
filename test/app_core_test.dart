import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/own_room.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:ghost_messaging/ui/shell/rail_order.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:uplink_routes/carrier.dart';

import 'support/shared_record.dart';

/// What the app gives its core and hears from it. What the core makes of it is tested in native/core: here it is the rail's
/// order (GMFB-157), on every device of the account.
class _Account extends Fake implements Buddies {
  @override
  ({String id, String key})? me = (id: 'mine', key: 'local');
}

class _Routes extends Fake implements Net {
  @override
  String? id = 'mine';
  bool up = true;
  late void Function(Received) deliver;
  final sent = <({Envelope envelope, String? room, bool relay})>[];

  @override
  void listen(void Function(Received) onReceived) => deliver = onReceived;

  @override
  Future<Delivery> sendMine(Envelope envelope, {bool hubOnly = false, String? room, bool relay = true}) async {
    if (!up) throw Exception('no network');
    sent.add((envelope: envelope, room: room, relay: relay));
    return const Delivery('delivered', via: 'test');
  }
}

class _Device {
  _Device([String order = '']) {
    app.keep('rail_order', order);
  }
  final app = AppState();
  final routes = _Routes();
  late final core = AppCore(network: routes)
    ..keepRail(app)
    ..start();
  late final rail = RailOrder(core, app);
  String get kept => app.choice('rail_order', '');
}

const _all = ['c:owls', 'c:book', 'w:slack:T1'];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final previous = Buddies.instance;
  late _Account account;
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
    Buddies.instance = account = _Account();
  });
  tearDown(() => Buddies.instance = previous);

  void run(void Function(FakeAsync, _Device mac, _Device phone) what) => fakeAsync((async) {
    final mac = _Device(), phone = _Device();
    for (final it in [mac, phone]) {
      it.rail;
      it.core;
    }
    async.flushMicrotasks();
    mac.routes.sent.clear();
    phone.routes.sent.clear();
    what(async, mac, phone);
    expect(async.nonPeriodicTimerCount, 0);
  });

  test('a folder made on one is on the other, sent once and kept for it; open or closed is each one\'s own', () => run((async, mac, phone) {
    String? id;
    mac.rail.change.railCombine(present: _all, key: 'c:book', onto: 'c:owls').then((it) => id = it);
    async.flushMicrotasks();
    mac.rail.change.railRename(id!, 'Work');
    mac.rail.change.railToggle(id!);
    async.elapse(const Duration(seconds: 2));
    final sent = mac.routes.sent.single;
    expect((sent.envelope.kind, sent.envelope.ack, sent.room, sent.relay), ('rail-mine', true, 'kept', true));
    phone.routes.deliver(Received(Peer(id: 'mine'), sent.envelope, 'test'));
    async.flushMicrotasks();
    final there = phone.rail.folder(id!)!;
    expect(there.items, ['c:owls', 'c:book']);
    expect((there.name, there.open), ('Work', false));
    expect(mac.rail.folder(id!)!.open, isTrue);
    expect(phone.app.choice('rail_order', ''), contains('Work'));
  }));

  test('only what is sealed and from this account is heard, and another device that says it is here is answered', () => run((async, mac, phone) {
    final order = Envelope(kind: 'rail-mine', body: {'at': 10, 'order': '["c:book","c:owls"]'}), hello = Envelope(kind: OwnRoom.helloKind, body: {'d': 'desktop'});
    void deliver(Envelope what, {String from = 'mine', bool sealed = true}) {
      mac.routes.deliver(Received(Peer(id: from), what, 'test', sealed: sealed));
      async.flushMicrotasks();
    }

    account.me = null;
    deliver(order);
    account.me = (id: 'mine', key: 'local');
    deliver(order, sealed: false);
    deliver(order, from: 'other');
    deliver(hello, from: 'other');
    for (final body in <Map<String, Object?>>[{}, {'at': 99}, {'at': 'x', 'order': '[]'}, {'at': 99, 'order': '{'}]) {
      deliver(Envelope(kind: 'rail-mine', body: body));
    }
    expect(mac.kept, '');
    expect(mac.routes.sent, isEmpty);
    deliver(order);
    expect(mac.kept, '["c:book","c:owls"]');
    deliver(hello);
    expect((mac.routes.sent.single.room, mac.routes.sent.single.relay), ('live', false));
    expect(mac.routes.sent.single.envelope.body, {'at': 10, 'order': '["c:book","c:owls"]', 'ask': 1});
  }));

  test('a change made with no network is sent once there is one', () => run((async, mac, phone) {
    mac.routes.up = false;
    mac.rail.change.railPlace(present: _all, id: 'c:owls');
    async.elapse(const Duration(seconds: 10));
    expect(jsonDecode(mac.app.choice('rail_order_sync', '')), containsPair('told', 0));
    mac.routes.up = true;
    async.elapse(const Duration(seconds: 5));
    expect(mac.routes.sent.single.envelope.body['order'], '["c:book","w:slack:T1","c:owls"]');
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

  test('nothing is said to other devices where the app runs no network of the account\'s', () => fakeAsync((async) {
    final app = AppState(), routes = _Routes();
    final rail = RailOrder(AppCore(network: routes)..keepRail(app), app);
    rail.change.railPlace(present: _all, id: 'c:owls');
    async.elapse(const Duration(minutes: 1));
    expect((routes.sent.length, async.nonPeriodicTimerCount), (0, 0));
  }));
}
