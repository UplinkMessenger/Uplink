import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/shared_choices.dart';
import 'package:ghost_messaging/account/shared_parts.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/own_room.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:ghost_messaging/ui/shell/rail_order.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:uplink_routes/carrier.dart';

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
  late final part = RailPart(rail);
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
    expect(mac.rail.said!.order, '[]');
    expect(mac.routes.sent, isEmpty);
    deliver(order);
    expect(mac.rail.said, (at: 10, order: '["c:book","c:owls"]'));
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

  test('the account\'s record has the order once there is one, and a newer from there is this device\'s at once', () => run((async, mac, phone) {
    expect(mac.part.read(), isEmpty);
    mac.rail.change.railPlace(present: _all, id: 'c:owls');
    async.elapse(const Duration(seconds: 2));
    final lines = mac.part.read();
    phone.part.apply(lines);
    expect(phone.part.read(), lines, reason: 'before the core has answered: else it would count as the person\'s doing');
    async.flushMicrotasks();
    expect(phone.part.read(), lines);
    expect(phone.rail.arrange(_all).last.items, ['c:owls']);
    phone.part.apply({'order': {'at': 1, 'order': '["c:owls"]'}});
    expect(phone.part.read(), lines);
  }));

  test('of two orders in the record the later is kept, and one that cannot be read gives way', () {
    final part = _Device().part;
    Map<String, Object?> said(int at, String order) => {'at': at, 'order': order};
    expect(part.newer('order', said(2, '[]'), said(1, '["c:a"]')), isPositive);
    expect(part.newer('order', said(1, '[]'), said(1, '["c:a"]')), isNegative);
    for (final unread in <Object?>[null, 'x', {}, {'at': 9}, {'at': 'x', 'order': '[]'}, {'at': 9, 'order': 1}]) {
      expect(part.newer('order', unread, said(1, '[]')), isNegative);
      expect(part.newer('order', said(1, '[]'), unread), isPositive);
      expect(part.newer('order', unread, null), 0);
    }
  });

  test('nothing is said to other devices, nor in the record, where the app runs no network of the account\'s', () => fakeAsync((async) {
    final app = AppState(), routes = _Routes();
    final rail = RailOrder(AppCore(network: routes)..keepRail(app), app);
    rail.change.railPlace(present: _all, id: 'c:owls');
    async.elapse(const Duration(minutes: 1));
    expect((rail.said, routes.sent.length, async.nonPeriodicTimerCount), (null, 0, 0));
    SharedChoices.changed();
  }));
}
