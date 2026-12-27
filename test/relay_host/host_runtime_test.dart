import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/relay_host/handover.dart';
import 'package:ghost_messaging/relay_host/limits.dart';
import 'package:ghost_messaging/relay_host/relay_host_io.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../support/host_support.dart';

void main() {
  final cases = jsonDecode(File('native/core/vectors/host_runtime_v1.json').readAsStringSync()) as Map<String, dynamic>;
  Iterable<List<dynamic>> rows(String key) => (cases[key] as List).cast<List<dynamic>>();

  test('host defaults, disk allocation and address check cadence match the previous adapter', () {
    final times = core.hostingTimings();
    final bounds = core.hostingDefaults();
    expect([
      RelayHost.handoverWait.inMilliseconds, RelayHost.awayFor.inMilliseconds, RelayHost.lookEvery.inMilliseconds,
      RelayHost.addressesEvery.inMilliseconds, RelayHost.doorWait.inMilliseconds, times.dial, times.hop, times.recheck, times.write,
    ], cases['timings']);
    expect([
      RelayHost.defaultPort, RelayHost.maxConnections, RelayHost.heldBytes, RelayHost.roomKeepBytes, RelayHost.wireMost, RelayHost.wireEach,
      RelayHost.maxSignsV2, RelayHost.newV2AnHourAll, RelayHost.homesOwn, RelayHost.homesOthers, RelayHost.doorMost, RelayHost.doorEach,
      RelayHost.doorThrough, RelayHost.viaQueue, bounds.links, bounds.peers, bounds.addresses,
    ], cases['limits']);
    for (final r in rows('boot')) {
      final limits = r[0] == null ? null : HostLimits(disk: HostLimits.leastDisk, drive: r[0]);
      final plan = core.hostingStartPlan(limits: limits?.record, folder: r[1], phone: r[2]);
      expect([plan.watch, plan.data, plan.held, plan.history, plan.files], r.sublist(3), reason: '$r');
    }
    for (final r in rows('inspection')) {
      final look = core.hostingInspect(tick: r[0], running: r[1], direct: r[2], handover: r[3]);
      expect(look == null ? null : [look.tick, look.addresses, look.direct, look.handover], r[4], reason: '$r');
    }
  });

  test('a failed lock attempt waits a full interval but never retries at the deadline', () {
    for (final r in rows('locks')) {
      expect(core.hostingLockRetry(deadline: r[0], at: r[1], interval: r[2]), r[3], reason: '$r');
    }
    for (final r in rows('restart')) {
      expect(core.hostingRetryAfter(r[0], r[1]), r[2], reason: '$r');
    }
    for (final r in rows('handover')) {
      expect(core.hostingResumed(enabled: r[0], running: r[1], holding: r[2]).name, r[3], reason: '$r');
    }
  });

  test('the LAN door retains its status, refusal text, close reason and exact line ending', () {
    for (final r in rows('ports')) {
      expect(core.hostingPortTaken(r[0]), r[1]);
    }
    for (final r in rows('door')) {
      final reply = core.hostingDoor(admitted: r[0], upgrade: r[1], hub: r[2], files: r[3], path: r[4], first: r[5], full: 'too many');
      expect([reply.endpoint.name, reply.code, reply.reason, reply.body], r.sublist(6), reason: '$r');
    }
  });

  test('Direct opens before a node check and cannot forward through a helpers-only route', () {
    for (final r in rows('channel')) {
      expect(core.hostingChannel(wanted: r[0], open: r[1], on: r[2], upping: r[3]).name, r[4], reason: '$r');
    }
    for (final r in rows('forward')) {
      expect(core.hostingCanForward(open: r[0], running: r[1], on: r[2], helpersOnly: r[3], directWhenDown: r[4]), r[5], reason: '$r');
    }
    for (final r in rows('peer')) {
      expect(core.hostingBridgePeer(source: r[0], resolved: r[1], connected: r[2]), r[3], reason: '$r');
    }
  });

  test('writes at the queue limit fit and the next byte closes the federation link', () {
    for (final r in rows('via')) {
      final next = core.hostingViaWrite(r[0], r[1]);
      expect([next.waiting, next.code, next.reason], r.sublist(2), reason: '$r');
    }
  });

  test('a stopped host sends only the agreed settings once per move and keeps one inspection timer', () async {
    final folder = Directory.systemTemp.createTempSync('relay-move-');
    addTearDown(() => folder.deleteSync(recursive: true));
    RelayHandover seat(RelaySide side) => RelayHandover(
      folder: () async => folder, side: side, now: () => DateTime.fromMillisecondsSinceEpoch(42),
    );
    final app = seat(RelaySide.app), window = seat(RelaySide.window);
    final kept = Kept();
    final alarms = <Duration>[];
    final host = makeHost(kept, folder: folder, handover: app, timer: (delay, _) {
      alarms.add(delay);
      return _PendingAlarm();
    });
    addTearDown(host.shutdown);
    kept.choices.addAll({RelayHost.idKey: 'a' * 32, RelayHost.placeKey: 'off', RelayHost.beforeKey: 'unrelated'});
    await window.setHome(RelaySide.window);
    await host.lookAtHandover();
    final first = await window.receive(commit: (_) async {});
    expect(first!.settings.keys.toList(), cases['moved']);
    expect(first.settings, {for (final key in cases['moved'] as List) key: kept.choices[key] ?? ''});
    expect(kept.choices[RelayHost.givenKey], '42');
    await host.lookAtHandover();
    expect(await window.receive(commit: (_) async {}), isNull);
    expect(alarms, [RelayHost.lookEvery]);
    await app.setHome(RelaySide.app);
    await host.lookAtHandover();
    expect(host.handedAway, isFalse);
    expect(host.hub, isNull);
  });
}

class _PendingAlarm implements Timer {
  @override
  bool isActive = true;
  @override
  int get tick => 0;
  @override
  void cancel() => isActive = false;
}
