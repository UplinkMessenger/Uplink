import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/updates.dart';
import 'package:uplink_core/uplink_core.dart' as core;

void main() {
  final cases = jsonDecode(File('native/core/vectors/desktop_flow_v1.json').readAsStringSync()) as Map;
  test('a build opt-out wins over a URL and only a Mac selects a processor', () {
    for (final r in cases['environment'] as List) {
      final config = core.updateDesktopConfig((
        build: r[0], setting: r[1], scheme: r[2], host: r[3], windows: r[4], linux: r[5], runtime: r[6], restart: r[7],
        windowsFeed: 'windows', linuxFeed: 'linux', macFeed: 'mac',
      ));
      expect([config?.feed, config?.own, config?.restart], r.sublist(8));
    }
  });

  test('feed, signing and installer choices match the platform host', () {
    final mac = core.updateDesktopTarget('mac');
    final updates = MacUpdates();
    addTearDown(updates.dispose);
    expect([updates.every.inMilliseconds, mac.connect, mac.timeout], cases['timing']);
    expect(core.updateWindowsArgs(), cases['installer']);
    for (final r in cases['platform'] as List) {
      final target = core.updateDesktopTarget(r[0]);
      expect([target.signature, target.part], r.sublist(1));
    }
    for (final r in cases['linux'] as List) {
      final plan = core.updateLinuxStage(kind: r[0], folder: '/home/app', parent: '/home', tool: r[1]);
      expect(plan.action.name, r[2]);
      expect(plan.aside, '/home/app.old');
    }
    for (final r in cases['deb'] as List) {
      final hash = r[2] == null ? null : r[2] == true ? 'abc' : 'different';
      expect(core.updateDebElevation(tool: r[0], exists: r[1], expected: 'abc', digest: hash).name, r[3]);
    }
  });

  test('incremental failure resets the partial transfer and respects a rejected range', () {
    for (final r in cases['fallback'] as List) {
      final plan = core.updateDesktopFile((
        bytes: 7, found: null, chunks: true, bases: true, digest: null, expected: 'abc',
        assembled: r[0] as bool, noRanges: r[1] as bool,
      ));
      expect([plan.step.name, plan.discard], r.sublist(2));
      expect(plan.fetch, !r[0]);
      expect(plan.ranges, r[2] == 'ranges');
    }
  });
}
