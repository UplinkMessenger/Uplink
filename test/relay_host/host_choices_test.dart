import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:ghost_messaging/relay_host/relay_host_io.dart';
import 'package:ghost_messaging/relay_host/handover.dart';
import 'package:ghost_messaging/relay_host/direct_link.dart';

import '../support/host_support.dart';

void main() {
  test('relay choices match the saved Dart decisions and notifications', () async {
    final kept = Kept();
    final host = makeHost(kept, via: 'wss://relay.example.com/hub');
    addTearDown(host.shutdown);
    var notices = 0;
    host.addListener(() => notices++);
    final rows = <Object>[];
    for (final value in ['', 'off', 'on', '0', '  +1234 ', '-17', '0x1e6b', 'a' * 32, '😀' * 16]) {
      for (final key in [RelayHost.onKey, RelayHost.portKey, RelayHost.placeKey, RelayHost.lanKey, RelayHost.idKey]) {
        kept.choices[key] = value;
      }
      rows.add([value, host.on, host.port, host.placeShown, host.lan, host.relayId]);
    }
    kept.choices.clear();
    void changed(String key, Object? input, [String? problem]) {
      rows.add([key, input, kept.choices[key], notices, problem]);
      notices = 0;
    }
    for (final value in [true, false, false, true]) {
      await host.setPlaceShown(value);
      changed(RelayHost.placeKey, value);
      await host.setLan(value);
      changed(RelayHost.lanKey, value);
    }
    for (final value in [-1, 0, 1023, 1024, 7787, 65535, 65536]) {
      changed(RelayHost.portKey, value, await host.setPort(value));
    }
    for (final value in ['bad address', 'other.example.com', 'other.example.com', 'wss://relay.example.com/hub', '']) {
      changed(RelayHost.viaKey, value, await host.setVia(value));
    }
    for (final value in ['  example phrase  ', '  ', null]) {
      await host.setPass(value);
      rows.add(['phrase', value, host.ownPass, notices]);
      notices = 0;
    }
    await host.setOn(false);
    changed(RelayHost.onKey, false);
    final dir = Directory.systemTemp.createTempSync('grant-record');
    addTearDown(() => dir.deleteSync(recursive: true));
    final writer = makeHost(Kept(), folder: dir);
    addTearDown(writer.shutdown);
    for (final keeper in [null, <String, Object?>{'t':'relay-keeper','v':1}]) {
      await writer.setGrants([{'room':'one','note':'x \u2600','n':2}, {'room':'two'}], keeper:keeper);
      rows.add(['grants', File('${dir.path}/grants.json').readAsStringSync()]);
    }
    final seat = RelayHandover(folder: () async => dir, side: RelaySide.window, now: () => DateTime.fromMillisecondsSinceEpoch(123456));
    final home = File('${dir.path}/home.json');
    for (final text in ['{}','{"v":2,"home":"window","at":7}', '{"v":1,"home":"window","at":8.7}', '{"v":1,"home":"unknown","at":1}']) {
      home.writeAsStringSync(text);
      rows.add(['home', text, (await seat.home()).name, await seat.homeAt()]);
    }
    await seat.setHome(RelaySide.window);
    rows.add(['homeBytes', home.readAsStringSync()]);
    expect(await seat.take(), isTrue);
    try {
      final runner = File('${dir.path}/runner.json').readAsStringSync();
      rows.add(['runner', runner.replaceFirst('"pid":$pid', '"pid":42')]);
    } finally {
      await seat.release();
    }
    for (final shared in [0, 25]) {
      final keptRooms = {'one': 7, 'two': 0};
      final stored = {'one': 4, 'three': 12};
      final copies = {'one': 8, 'public': 2};
      List<core.HostBytes> bytes(Map<String, int> raw) => [for (final e in raw.entries) (key: e.key, bytes: e.value)];
      final result = core.hostingStoredBytes(rooms: bytes(keptRooms), files: bytes(stored), copies: bytes(copies), shared: shared, uploaded: 16, replicas: 10);
      final local = {for (final e in result.local) e.key: e.bytes};
      final byKey = {for (final e in result.copies) e.key: e.bytes};
      rows.add(['kept', keptRooms, stored, copies, shared, local, byKey]);
    }
    for (final value in <Object>['', 'plain', '星🌙', [0, 1, 128, 255]]) {
      rows.add(['send', value, DirectFrames.encode(value)]);
    }
    for (final input in <List<int>>[[],[0],[1],[0, 255],[0, 239, 187, 191, 65],[2, 3],[1, 7, 9],[0, 97]]) {
      rows.add(['receive', input, DirectFrames.decode(Uint8List.fromList(input))]);
    }
    final file = File('native/core/vectors/host_choices_v1.json');
    expect(rows, jsonDecode(file.readAsStringSync()));
  });
}
