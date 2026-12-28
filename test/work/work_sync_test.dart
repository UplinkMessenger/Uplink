import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/switchboard.dart' show Received;
import 'package:uplink_crypto/packet.dart';
import 'package:uplink_routes/carrier.dart' show Peer;
import 'package:ghost_messaging/work/work.dart';
import 'package:ghost_messaging/work/work_link.dart';
import 'package:ghost_messaging/work/work_sync.dart';

class _Device {
  _Device({this.vault, this.owner = 'sam', this.bytes = 9}) {
    addTearDown(() {
      sync.stop();
      unawaited(edits.close());
      work.dispose();
    });
  }

  String? vault;
  final String owner;
  int? bytes;
  bool active = true, writable = true, online = true;
  final packets = <Map<String, Object?>>[];
  final edits = StreamController<Map<String, Object?>>.broadcast();

  late final work = Work(
    read: () async => vault,
    write: (next) async {
      if (!writable) throw StateError('vault unavailable');
      vault = next;
    },
    send: (_, _, _, _) async => (
      status: 200,
      wait: Duration.zero,
      body: jsonEncode({
        'data': {
          'meActor': {
            'id': 'member',
            'displayName': 'Demo',
            'accounts': [
              {'id': '1', 'name': 'demo'},
            ],
          },
        },
      }),
    ),
  );

  late final sync = WorkSync(
    work: work,
    owner: owner,
    key: () async => bytes == null ? null : Uint8List.fromList(List.filled(32, bytes!)),
    current: () => active,
    send: (body, {required keep}) async {
      packets.add(body);
      if (keep) edits.add(body);
      return online;
    },
  );
}

String _legacy(String service) => jsonEncode([
  {'service': service, 'id': 'member', 'name': 'Demo', 'token': 'example-token'},
]);

void main() {
  test('only a sealed copy from the current identity is accepted on the device route', () async {
    final net = Net.instance;
    final prior = net.id;
    addTearDown(() => net.id = prior);
    net.id = 'own';
    final phone = _Device(vault: _legacy('sentry'));
    final desktop = _Device();
    await phone.sync.start();
    await desktop.sync.start();
    final wire = Envelope(kind: WorkSync.kind, body: phone.packets.single).encode();
    final packet = Envelope.decode(wire)!;
    expect(utf8.decode(wire), isNot(contains('example-token')));
    await desktop.sync.received(Received(const Peer(id: 'contact'), packet, 'hub'));
    await desktop.sync.received(Received(const Peer(id: 'own'), packet, 'hub', sealed: false));
    expect(desktop.work.accounts, isEmpty);
    expect(desktop.vault, isNull);
    await desktop.sync.received(Received(const Peer(id: 'own'), packet, 'hub'));
    expect(desktop.work.accounts.single.token, 'example-token');
  });

  test('a partially unreadable vault cannot send an unintended disconnect', () async {
    final phone = _Device(vault: _legacy('vercel'));
    await phone.sync.start();
    final rows = jsonDecode(phone.vault!) as List;
    rows[0] = {'service': 'vercel'};
    final damaged = jsonEncode(rows);
    final restarting = _Device(vault: damaged);
    await restarting.sync.start();
    expect(restarting.sync.ready, isFalse);
    expect(restarting.vault, damaged);
    expect(restarting.packets, isEmpty);
  });

  test('a device that had no route resends its pending edit after reconnecting', () async {
    final phone = _Device()..online = false;
    await phone.sync.start();
    final saved = phone.edits.stream.first;
    await phone.work.connect(WorkService.expo, 'c' * 40, current: () => true);
    final pending = await saved;
    phone.online = true;
    final retry = phone.edits.stream.first;
    await phone.sync.refresh();
    expect((await retry)['copy'], pending['copy']);
    final desktop = _Device();
    await desktop.sync.start();
    await desktop.sync.receive(phone.packets.last);
    expect(desktop.work.accounts.single.token, 'c' * 40);
  });

  test('a phone shares its existing vault without an edit, and desktop restores from the account record offline', () async {
    for (final service in ['sentry', 'vercel', 'expo', 'notion', 'linear', 'figma']) {
      final phone = _Device(vault: _legacy(service));
      final desktop = _Device();
      await phone.sync.start();
      await desktop.sync.start();
      final record = phone.sync.read();
      expect(record, isNotEmpty);
      final sent = phone.packets.single;
      expect(sent['copy'], jsonEncode(record));
      for (final field in ['example-token', 'Demo', 'member', '"token"', '"service"']) {
        expect(jsonEncode(sent), isNot(contains(field)));
      }
      await desktop.sync.apply(record);
      expect(desktop.work.accounts.single.token, 'example-token');
      expect(desktop.work.accounts.single.service.name, service);
      final version = desktop.work.version;
      await desktop.sync.receive(sent);
      expect(desktop.work.version, version);
      expect(desktop.sync.read(), record);
      final olderReader = Work(read: () async => desktop.vault, write: (_) async {});
      addTearDown(olderReader.dispose);
      await olderReader.load();
      expect(olderReader.accounts.single.token, 'example-token');
    }
  });

  test('connect, rotate, disconnect, then restart and receive an old copy in reverse order', () async {
    final phone = _Device();
    final desktop = _Device();
    await phone.sync.start();
    await desktop.sync.start();
    final connected = phone.edits.stream.first;
    await phone.work.connect(WorkService.expo, 'a' * 40, current: () => true);
    final first = await connected;
    await desktop.sync.receive(first);
    expect(desktop.work.accounts.single.token, 'a' * 40);
    final rotated = desktop.edits.stream.first;
    await desktop.work.connect(WorkService.expo, 'b' * 40, current: () => true);
    final second = await rotated;
    await phone.sync.receive(second);
    expect(phone.work.accounts.single.token, 'b' * 40);
    final removal = phone.edits.stream.first;
    await phone.work.disconnect(phone.work.accounts.single);
    await desktop.sync.receive(await removal);
    expect(desktop.work.accounts, isEmpty);
    final restarted = _Device(vault: desktop.vault);
    await restarted.sync.start();
    await restarted.sync.receive(second);
    await restarted.sync.receive(first);
    expect(restarted.work.accounts, isEmpty);
    expect(restarted.sync.read(), phone.sync.read());
  });

  test('a failed write, missing device key, changed account or damaged copy cannot publish accounts', () async {
    final phone = _Device(vault: _legacy('sentry'));
    await phone.sync.start();
    final sent = phone.packets.single;
    for (final desktop in [_Device(owner: 'other'), _Device(bytes: 8), _Device()..active = false]) {
      await desktop.sync.start();
      await desktop.sync.receive(sent);
      expect(desktop.work.accounts, isEmpty);
      expect(desktop.vault, isNull);
    }
    final desktop = _Device(bytes: null);
    await desktop.sync.start();
    expect(desktop.sync.ready, isFalse);
    expect(desktop.packets, isEmpty);
    desktop.bytes = 9;
    await desktop.sync.refresh();
    await desktop.sync.receive({'copy': 'broken'});
    expect(desktop.vault, isNull);
    desktop.writable = false;
    await desktop.sync.receive(sent);
    expect(desktop.sync.read(), isEmpty);
    expect(desktop.work.accounts, isEmpty);
    desktop.writable = true;
    await desktop.sync.receive(sent);
    expect(desktop.work.accounts.single.token, 'example-token');
    desktop.sync.stop();
    expect(desktop.sync.read(), isEmpty);
  });
}
