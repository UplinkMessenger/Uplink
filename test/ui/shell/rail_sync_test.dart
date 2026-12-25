import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/own_room.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:ghost_messaging/ui/shell/rail_order.dart';
import 'package:ghost_messaging/ui/shell/rail_sync.dart';

/// The rail's order and folders on every device of the account (GMFB-157, @kevin): what is sent is carried between the
/// devices by the test, as the relay would.
class _Port implements RailSyncPort {
  final List<({Map<String, Object?> body, bool keep})> sent = [];
  String kept = '';
  bool up = true;
  int clock = 1000;
  @override
  String account = 'me';

  @override
  String read() => kept;
  @override
  void write(String json) => kept = json;
  @override
  int now() => clock;
  @override
  Future<bool> send(Map<String, Object?> body, {required bool keep}) async {
    if (!up) return false;
    sent.add((body: jsonDecode(jsonEncode(body)) as Map<String, Object?>, keep: keep));
    return true;
  }
}

class _Account extends Fake implements Buddies {
  @override
  ({String id, String key})? me;
}

class _Routes extends Fake implements Net {
  @override
  String? id = 'mine';

  late void Function(Received) deliver;
  final sent = <({Envelope envelope, String? room, bool relay})>[];

  @override
  void listen(void Function(Received) onReceived) => deliver = onReceived;

  @override
  Future<Delivery> sendMine(Envelope envelope, {bool hubOnly = false, String? room, bool relay = true}) async {
    sent.add((envelope: envelope, room: room, relay: relay));
    return const Delivery('delivered', via: 'test');
  }
}

class _Device {
  _Device([String order = '']) {
    app.keep(RailOrder.pref, order);
    rail = RailOrder(app);
    sync = RailSync(rail, port);
  }
  final app = AppState();
  final port = _Port();
  late RailOrder rail;
  late RailSync sync;

  /// The app closed and opened again: what was kept is all there is.
  void reopen() {
    sync.dispose();
    rail = RailOrder(app);
    sync = RailSync(rail, port);
  }
}

const _all = ['c:owls', 'c:book', 'w:slack:T1', 'w:discord:100'];

/// Every device hears what every other sent, until nobody says anything more.
void _settle(FakeAsync async, List<_Device> devices) {
  for (var round = 0; round < 20; round++) {
    async.flushMicrotasks();
    final going = [for (final d in devices) for (final m in d.port.sent) (d, m.body)];
    for (final d in devices) {
      d.port.sent.clear();
    }
    if (going.isEmpty) return;
    for (final (from, body) in going) {
      for (final d in devices) {
        if (!identical(d, from)) d.sync.heard(body);
      }
    }
  }
  fail('never settled');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null));

  test('equal timestamps and folder counts are resolved consistently across devices', () {
    final first = _Device('["c:book","c:owls"]');
    final other = _Device('["c:owls","c:book"]');
    final one = first.rail.shared, two = other.rail.shared;
    first.sync.heard({'at': 1, 'order': two});
    other.sync.heard({'at': 1, 'order': one});
    expect(first.rail.shared, two);
    expect(other.rail.shared, two);
    final longer = jsonEncode(_all);
    first.sync.heard({'at': 1, 'order': longer});
    first.sync.heard({'at': 1, 'order': two});
    expect(first.rail.shared, longer);
  });

  test('the app accepts only sealed rail updates from this account and answers its other devices', () async {
    final previous = Buddies.instance;
    final account = _Account();
    Buddies.instance = account;
    addTearDown(() => Buddies.instance = previous);
    final app = AppState();
    final routes = _Routes();
    final port = AppRailSyncPort(app, network: routes);
    final order = RailOrder(app);
    final sync = RailSync(order, port);
    addTearDown(sync.dispose);
    port.listen(sync);
    final update = Envelope(kind: RailSync.kind, body: {'at': 10, 'order': '["c:book","c:owls"]'});
    final mine = Peer(id: 'mine');
    routes.deliver(Received(mine, update, 'test'));
    expect(order.shared, '[]', reason: 'no account has loaded');
    account.me = (id: 'mine', key: 'local');
    routes.deliver(Received(mine, update, 'test', sealed: false));
    routes.deliver(Received(Peer(id: 'other'), update, 'test'));
    expect(order.shared, '[]');
    routes.deliver(Received(mine, update, 'test'));
    expect(order.shared, update.body['order']);
    final hello = Envelope(kind: OwnRoom.helloKind, body: {'d': 'desktop'});
    routes.deliver(Received(Peer(id: 'other'), hello, 'test'));
    expect(routes.sent, isEmpty);
    routes.deliver(Received(mine, hello, 'test'));
    await Future<void>.delayed(Duration.zero);
    expect(routes.sent.single.room, 'live');
    expect(routes.sent.single.relay, isFalse);
    expect(routes.sent.single.envelope.body['order'], order.shared);
    order.move(['c:book', 'c:owls'], 'c:book', 1);
    await sync.say();
    expect(routes.sent.last.room, 'kept');
    expect(routes.sent.last.relay, isTrue);
    expect(routes.sent.last.envelope.body['order'], '["c:owls","c:book"]');
  });

  test('an offline device keeps its unsent order until an account is available', () async {
    final app = AppState();
    final port = AppRailSyncPort(app);
    expect(port.account, isEmpty);
    expect(await port.send({'order': '[]'}, keep: false), isFalse);
    fakeAsync((async) {
      RailSync.startApp(app);
      expect(RailSync.instance?.said['order'], RailOrder.of(app).shared, reason: 'what the shared record asks');
      async.flushMicrotasks();
      final rail = RailOrder.of(app);
      final before = port.now();
      rail.combine(_all, 'c:book', 'c:owls');
      final saved = jsonDecode(port.read()) as Map;
      expect(saved['at'], greaterThanOrEqualTo(before));
      expect(saved['told'], 0);
      async.elapse(RailSync.sendAfter + RailSync.retry * (RailSync.tries + 1));
      expect(jsonDecode(port.read()), saved);
      expect(rail.folders.single.items, containsAll(['c:book', 'c:owls']));
      expect(async.nonPeriodicTimerCount, 0);
    });
  });

  test('a folder made, named, coloured and filled on one device is on the other; open or closed is each one\'s own', () {
    fakeAsync((async) {
      final mac = _Device(), phone = _Device();
      final id = mac.rail.combine(_all, 'w:discord:100', 'w:slack:T1')!;
      mac.rail.rename(id, 'Work');
      mac.rail.recolor(id, 'coral');
      expect(mac.port.sent, isEmpty, reason: 'a run of changes goes once');
      async.elapse(RailSync.sendAfter);
      expect(mac.port.sent.single.keep, isTrue, reason: 'for a phone that is away too');
      _settle(async, [mac, phone]);
      final f = phone.rail.folders.single;
      expect((f.name, f.hue), ('Work', 'coral'));
      expect(f.items, ['w:slack:T1', 'w:discord:100']);

      phone.rail.toggle(id);
      async.elapse(const Duration(minutes: 1));
      expect(phone.port.sent, isEmpty, reason: 'opening one is not said');
      mac.port.clock = 5000;
      mac.rail.place(_all, 'c:owls', folder: id);
      async.elapse(RailSync.sendAfter);
      _settle(async, [mac, phone]);
      expect(phone.rail.folder(id)!.items, contains('c:owls'));
      expect(phone.rail.folder(id)!.open, isTrue, reason: 'still open here');
      expect(mac.rail.folder(id)!.open, isFalse);
    });
  });

  test('a device that starts says its order to those there, and one with a newer answers; an older never undoes it', () {
    fakeAsync((async) {
      final mac = _Device(), phone = _Device();
      mac.rail.combine(_all, 'c:book', 'c:owls');
      async.elapse(RailSync.sendAfter);
      final old = mac.port.sent.single.body;
      mac.port.sent.clear();
      mac.port.clock = 9000;
      mac.rail.dissolve(mac.rail.folders.single.id);
      mac.rail.place(_all, 'w:slack:T1', before: 'c:owls');
      async.elapse(RailSync.sendAfter);
      mac.port.sent.clear(); // The phone missed both.

      phone.reopen();
      phone.sync.say();
      async.flushMicrotasks();
      expect(phone.port.sent.single.keep, isFalse, reason: 'nothing of its own to leave for the others');
      _settle(async, [mac, phone]);
      expect(phone.rail.shared, mac.rail.shared);
      phone.sync.heard(old);
      expect(phone.rail.folders, isEmpty, reason: 'what was kept from before comes late');
      expect(phone.rail.shared, mac.rail.shared);
    });
  });

  test('a change made with no network is sent once there is one, the app closed in between', () {
    fakeAsync((async) {
      final mac = _Device(), phone = _Device();
      mac.port.up = false;
      mac.rail.combine(_all, 'c:book', 'c:owls');
      async.elapse(const Duration(seconds: 10));
      mac.reopen();
      mac.port.up = true;
      mac.sync.say();
      async.flushMicrotasks();
      expect(mac.port.sent.single.keep, isTrue);
      _settle(async, [mac, phone]);
      expect(phone.rail.folders, hasLength(1));
    });
  });

  test('orders from before this was synced: both devices settle on the one with folders, and any change wins over it', () {
    fakeAsync((async) {
      final foldered = jsonEncode([{'id': 'f1', 'name': 'Work', 'hue': '', 'open': true, 'items': ['c:owls', 'c:book']}]);
      final mac = _Device(foldered), phone = _Device(jsonEncode(_all)), tablet = _Device();
      for (final d in [mac, phone, tablet]) {
        d.sync.say();
      }
      _settle(async, [mac, phone, tablet]);
      expect(phone.rail.shared, mac.rail.shared);
      expect(tablet.rail.shared, mac.rail.shared);
      expect(mac.rail.folders.single.open, isTrue);
      phone.rail.dissolve('f1');
      async.elapse(RailSync.sendAfter);
      _settle(async, [mac, phone, tablet]);
      expect(mac.rail.folders, isEmpty);
    });
  });

  test('signed in to another account, the order here gives way to that account\'s', () {
    fakeAsync((async) {
      final mac = _Device(), phone = _Device();
      mac.rail.combine(_all, 'c:book', 'c:owls');
      async.elapse(RailSync.sendAfter);
      mac.port.sent.clear();
      mac.port.account = phone.port.account = 'other';
      phone.port.clock = 10;
      phone.rail.place(_all, 'w:slack:T1', before: 'c:owls');
      async.elapse(RailSync.sendAfter);
      _settle(async, [mac, phone]);
      expect(mac.rail.shared, phone.rail.shared);
      expect(mac.rail.folders, isEmpty);
    });
  });

  test('what cannot be read is passed over', () {
    final mac = _Device();
    mac.rail.combine(_all, 'c:book', 'c:owls');
    final was = mac.rail.shared;
    for (final body in <Map<String, Object?>>[{}, {'at': 9999999}, {'at': 9999999, 'order': '{'}, {'at': 'x', 'order': '[]'}]) {
      mac.sync.heard(body);
    }
    expect(mac.rail.shared, was);
    mac.sync.dispose();
  });

  test('of two orders in the shared record the later is kept, and one that cannot be read gives way', () {
    final mac = _Device();
    mac.rail.combine(_all, 'c:book', 'c:owls');
    final folders = mac.rail.shared;
    mac.sync.dispose();
    Map<String, Object?> said(int at, String order) => {'at': at, 'order': order};

    expect(RailSync.newer(said(2, '[]'), said(1, folders)), isPositive);
    expect(RailSync.newer(said(1, folders), said(2, '[]')), isNegative);
    // At the same moment: the one with folders, whichever way round they are asked about.
    expect(RailSync.newer(said(1, folders), said(1, '[]')), isPositive);
    expect(RailSync.newer(said(1, '[]'), said(1, folders)), isNegative);
    expect(RailSync.newer(said(1, folders), said(1, folders)), 0);
    for (final unread in <Object?>[null, 'x', {}, {'at': 9}, {'at': 'x', 'order': '[]'}, {'at': 9, 'order': 1}]) {
      expect(RailSync.newer(unread, said(1, '[]')), isNegative, reason: '$unread');
      expect(RailSync.newer(said(1, '[]'), unread), isPositive, reason: '$unread');
      expect(RailSync.newer(unread, null), 0, reason: '$unread');
    }
  });
}
