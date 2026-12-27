import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/relay_host/hub_manage_link.dart';
import 'package:ghost_messaging/relay_host/limits.dart';
import 'package:ghost_messaging/relay_host/manage.dart';
import 'package:uplink_core/uplink_core.dart' as core;

void main() {
  final data = jsonDecode(File('native/core/vectors/host_management_v1.json').readAsStringSync()) as Map;
  test('management links preserve explicit routes, defaults and idle waits', () {
    final link = HubManageLink();
    final rules = ManageOp.rules;
    expect([rules.direction, rules.request, rules.draws, rules.symbols], data['routing']);
    expect([link.wait.inMilliseconds, link.connectWait.inMilliseconds, HubManageLink.idle.inMilliseconds], data['durations']);
    for (final row in data['lease'] as List) {
      final step = core.hostingLease(event: core.HostLeaseEvent.values.byName(row[0]), active: row[1], present: row[2]);
      expect([step.active, step.dispose, step.idle], row.sublist(3));
    }
    for (final row in data['pairing'] as List) {
      expect(pairingVia(row[0]), row[1]);
      expect(RelayPairing.parse(row[0])?.$2, row[2]);
    }
    expect(core.hostingNewCode(Uint8List.fromList(List.generate(12, (i) => i))), data['code']);
  });

  test('dashboard state and weighted allocations retain the published values', () {
    final weights = data['weights'] as List;
    final limits = HostLimits(disk: 10, shares: HostLimits.sharesOf(weights.first));
    expect(limits.shareBytes((weights[1] as List).cast<String>()).values.toList(), weights[2]);
    for (final row in data['stats'] as List) {
      final body = core.hostingDashboardBody(stats: '{}', paused: row['paused'], drives: '[]');
      expect(jsonDecode(body), {...(row as Map), 'stats': {}, 'drives': []});
    }
  });
}
