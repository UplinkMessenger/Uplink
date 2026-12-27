import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/relay_host/direct_link.dart';
import 'package:ghost_messaging/relay_host/limits.dart';
import 'package:uplink_core/uplink_core.dart' as core;

void main() {
  final data = jsonDecode(File('native/core/vectors/host_lifecycle_v1.json').readAsStringSync()) as Map;

  test('startup, background, connectivity and handover timers retain their order', () {
    var state = core.hostingInitial();
    for (final row in data['lifecycle'] as List) {
      final bool? flag = row[1];
      final step = core.hostingAdvance(state, (
        signal: core.HostSignal.values.byName(row[0]), home: flag, runner: flag, online: flag, away: flag,
        seat: true, missingPass: flag == true, phone: true, enabled: true, wifiOnly: false,
        running: state.phase == core.HostStage.up, starting: state.phase == core.HostStage.starting,
      ));
      state = step.state;
      expect([state.phase.name, state.elsewhere, state.offNetwork, state.background, step.delay, step.event], row.sublist(2));
    }
  });

  test('seat ownership and drive health gate secret changes and writes', () {
    for (final r in data['access'] as List) {
      final access = core.hostingAccess(power: r[0] ? 'on' : '', configured: r[1], phone: r[2], side: r[3], home: r[4]);
      expect([access.enabled, access.setUp, access.mayHandOver, access.clearShared], r.sublist(5));
    }
    for (final r in data['disks'] as List) {
      expect(core.hostingAccepting(low: r[0], capped: r[1], degraded: r[2]), r[3]);
    }
  });

  test('quick setup inspects the saved file and drive before writing defaults', () {
    for (final row in data['setup'] as List) {
      final step = core.hostingPrepare((
        configured: row[0], elsewhere: row[1], file: row[2],
        drives: row[3] ? [if (row[4] != null) (own: true, free: row[4] as int, total: row[5] as int)] : null,
        enabled: row[6], id: row[7], phone: true,
      ));
      expect(step.stage.name, row[8]);
      expect({for (final item in step.choices) item.key: item.value}, row[8] == 'fresh' ? data['defaults'] : isEmpty);
      if (row[8] == 'fresh' || row[8] == 'existing') {
        final limits = HostLimits.fromRecord(step.limits!);
        expect(limits, HostLimits.quick.copyWith(wifiOnly: true));
        expect([limits.disk, limits.up, limits.down, limits.month], [1000000000, 1000000, 1000000, 100000000000]);
      } else {
        expect(step.limits, isNull);
      }
    }
  });

  test('locked runner fallback and choice filtering preserve the transfer file', () {
    for (final row in data['handover'] as List) {
      final text = jsonEncode({'v': 1, 'by': row[1]});
      expect(core.hostingRunner(text, row[0]), row[2]);
    }
    final choices = data['choices'] as List;
    final raw = core.hostingGive(side: 'app', at: 42, settings: jsonEncode(choices.first))!;
    expect(core.hostingReceive(raw: raw, side: 'window', choicesOnly: true)!.settings, choices.last);
    expect(core.hostingReceive(raw: raw, side: 'window', choicesOnly: false)!.settings, jsonEncode(choices.first));
  });

  test('only an actual change to existing limits creates activity', () {
    final limits = HostLimits.quick;
    expect(limits.weightOf('missing'), 1);
    for (final r in data['adjustments'] as List) {
      final after = switch (r[3]) {
        'direct' => limits.copyWith(directWhenDown: true),
        'drive' => limits.copyWith(drive: '/tmp/volume'),
        'rate' => limits.copyWith(up: 4),
        _ => limits,
      };
      final plan = core.hostingAdjust(
        before: r[3] == 'new' ? null : limits.record, after: after.record,
        running: r[0], metered: r[1], quick: r[2] ? 'on' : '',
      );
      expect([plan.change.name, plan.event], r.sublist(4));
    }
  });

  test('the tag counts against write capacity and UTF-8 stays intact', () {
    for (final row in data['outbound'] as List) {
      expect(core.hostingOutbound(text: row[0], body: row[1], limit: row[2]), row[3]);
    }
    expect(DirectFrames.outbound('☺'), [0, 226, 152, 186]);
    expect(DirectFrames.outbound(Uint8List(DirectFrames.most + 1)), isNull);
  });

  test('positive room totals, chunk accounting and activity ordering are preserved', () {
    for (final row in data['charged'] as List) {
      final charge = core.hostingChunkCharge(op: row[0], received: row[1], sent: row[2]);
      expect([charge?.history, charge?.total ?? 0], row.sublist(3));
    }
    final readings = core.hostingReadings(
      before: (month: 'a', capped: false, low: false), after: (month: 'b', capped: true, low: true),
      rooms: [for (final r in data['rooms'] as List) (key: r[0] as String, disk: r[1] as int, up: r[2] as int, down: r[3] as int)],
    );
    expect({for (final item in readings.disk) item.key: item.bytes}, data['disk']);
    expect({for (final item in readings.traffic) item.key: item.bytes}, data['traffic']);
    expect(readings.events, data['events']);
    var raw = '[]';
    for (var n = 1; n <= 51; n++) {
      raw = core.hostingAppendActivity(raw, (event: 'started', at: n, circle: null));
    }
    expect((jsonDecode(raw) as List).length, 50);
    expect(jsonDecode(raw)[0], {'at': 51, 'e': 'started'});
  });

  test('grants retain their order and unchanged LAN addresses need no update', () {
    final grants = data['grantRooms'] as List;
    final rooms = (grants.first as List).cast<String>();
    expect(core.hostingGrantRooms(rooms: rooms, quick: 'on', chosen: jsonEncode(grants[1])), grants[2]);
    expect(core.hostingGrantRooms(rooms: rooms, quick: '', chosen: '[]'), rooms);
    const found = ['192.168.2.1', 'fd00::1'];
    final changed = core.hostingAddresses(found: found, port: 7787)!;
    expect(changed.urls, data['lan']);
    expect(core.hostingAddresses(found: found, port: 7787, before: changed.urls), isNull);
  });

  test('only the selected hosted address takes a quick relay out of circles-only mode', () {
    final id = 'a' * 32;
    for (final r in data['routes'] as List) {
      final routes = core.hostingRoutes((
        quick: r[0], lan: r[1], live: null, saved: id, current: r[2] ? 'ghost-relay://$id' : '',
        directWhenDown: r[3], shared: r[4], public: false, handedAway: false,
        built: true, directOn: false, routeOn: true,
      ));
      expect([routes.circlesOnly, routes.direct], r.sublist(5));
    }
  });
}
