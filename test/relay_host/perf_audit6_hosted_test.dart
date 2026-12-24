import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/relay_host/hosting.dart';
import 'package:ghost_messaging/relay_host/limits.dart';
import 'package:ghost_messaging/relay_host/relay_host_io.dart';
import 'package:ghost_relay/host_limits.dart' as relay;
import 'package:ghost_relay/traffic.dart';

import '../support/host_support.dart';

/// The sixth performance audit, batch "hosted": what a relay hosted in the app writes and starts while nothing passes
/// through it, and what its count of the month (`usage.json`) would lose if the app went at any second. In each budget,
/// what it was before.
///
/// Each measurement prints one line, `PERF|<finding>|<what>|<number>|<unit>`.
void _perf(String finding, String what, num n, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$n|$unit');
}

const _gb = 1000000000;

/// The disk as the relay's count sees it: every write of a file counted, its bytes, and whether it waited for the disk
/// itself (which this one is spared).
base class _Disk extends IOOverrides {
  int writes = 0, flushes = 0, bytes = 0, moves = 0;

  @override
  File createFile(String path) => _DiskFile(this, super.createFile(path));
}

class _DiskFile implements File {
  _DiskFile(this.disk, this.at);
  final _Disk disk;
  final File at;

  @override
  String get path => at.path;
  @override
  Directory get parent => at.parent;
  @override
  bool existsSync() => at.existsSync();
  @override
  String readAsStringSync({Encoding encoding = utf8}) => at.readAsStringSync(encoding: encoding);
  @override
  void writeAsStringSync(String contents, {FileMode mode = FileMode.write, Encoding encoding = utf8, bool flush = false}) {
    disk.writes++;
    if (flush) disk.flushes++;
    disk.bytes += encoding.encode(contents).length;
    at.writeAsStringSync(contents, mode: mode, encoding: encoding);
  }

  @override
  File renameSync(String newPath) {
    disk.moves++;
    return at.renameSync(newPath);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// What a relay cost over a stretch of time, and the most of its count that was not on the disk at the end of any
/// second of it, which is what a crash then would lose: in bytes, and the seconds the oldest of them had waited.
class _Cost {
  int writes = 0, flushes = 0, bytes = 0, looks = 0, lost = 0, waited = 0;
}

/// An hour of a hosted relay's count on a clock of the test's own, driven as the app drives it: its tick once a second,
/// and what its rooms keep handed in every [RelayHost.lookEvery]. [each] is what passes in each second, given the
/// second and what the rooms keep.
Future<_Cost> _hour({int rooms = 12, void Function(Traffic t, int second, Map<String, int> kept)? each}) async {
  final dir = Directory.systemTemp.createTempSync('perf-hosted-');
  final disk = _Disk(), cost = _Cost();
  try {
    await IOOverrides.runWithIOOverrides(() async {
      var clock = DateTime(2026, 12, 21, 12);
      final file = File('${dir.path}/${HostLimits.usageFileName}');
      final t = Traffic(
        limits: const relay.HostLimits(disk: 2 * _gb, month: 100 * _gb),
        usageFile: file,
        drivePath: dir.path,
        spaceOf: (_) async {
          cost.looks++;
          return const DriveSpace(mount: '/', total: 500 * _gb, free: 200 * _gb);
        },
        now: () => clock,
      );
      final kept = {for (var i = 0; i < rooms; i++) 'room$i'.padRight(32, '0'): 1000 * (i + 1)};
      // What it looks at as it starts is no part of the hour.
      await t.lookAtDrive();
      cost.looks = 0;
      var written = 0, saved = 0;
      int? since;
      for (var s = 1; s <= 3600; s++) {
        clock = clock.add(const Duration(seconds: 1));
        each?.call(t, s, kept);
        if (s % RelayHost.lookEvery.inSeconds == 0) t.roomsKeep(kept);
        t.tick();
        await Future<void>.delayed(Duration.zero);
        if (disk.moves != written) {
          written = disk.moves;
          saved = relay.HostUsage.decode(file.readAsStringSync())!.total;
        }
        final left = t.usage.total - saved;
        since = left > 0 ? since ?? s : null;
        cost.lost = max(cost.lost, left);
        cost.waited = max(cost.waited, since == null ? 0 : s - since);
      }
      cost
        ..writes = disk.writes
        ..flushes = disk.flushes
        ..bytes = disk.bytes;
      t.close();
      expect(relay.HostUsage.decode(file.readAsStringSync())!.total, t.usage.total, reason: 'closed, all of it is written');
    }, disk);
  } finally {
    dir.deleteSync(recursive: true);
  }
  return cost;
}

/// A linked relay's pings: one and its answer every 20 seconds (Federation.pingEvery), some 80 bytes there and back.
void _pings(Traffic t, int s) {
  if (s % 20 != 1) return;
  t.outWait(40);
  t.inWait(40);
}

/// A message a minute in one room, kept: in once, out to three, its room keeping that much more.
void _message(Traffic t, int s, Map<String, int> kept) {
  if (s % 60 != 5) return;
  final room = kept.keys.first;
  t.inWait(1500);
  t.outWait(4500);
  t.room(room, down: 1500, up: 4500);
  kept[room] = kept[room]! + 1500;
}

/// A relay hosted on this machine with the limits a circle's switch gives it, linked with nobody, that looks at itself
/// only when told ([RelayHost.lookAtStats]).
Future<RelayHost> _hosted(Directory dir) async {
  final host = makeHost(Kept(), folder: dir, timer: (_, _) => Timer(const Duration(days: 1), () {}));
  addTearDown(host.shutdown);
  expect(await host.setLimits(HostLimits.quick), isNull);
  await host.setOn(true);
  expect(host.state, HostState.up, reason: host.problem ?? '');
  return host;
}

/// Ten minutes of [host]'s own clocks with nothing passing: its count's tick each second, its look every two. All in
/// one go, so no real second comes between.
_Disk _tenMinutes(RelayHost host) {
  final disk = _Disk();
  IOOverrides.runWithIOOverrides(() {
    for (var s = 1; s <= 600; s++) {
      host.traffic!.tick();
      if (s % RelayHost.lookEvery.inSeconds == 0) host.lookAtStats();
    }
  }, disk);
  return disk;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('perf-hosted-host-'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('hosted1: the month\'s count is written when there is something to write', () {
    test('an hour with nothing passing', () async {
      final c = await _hour();
      _perf('hosted1', 'writes of the month\'s count in an hour with nothing passing', c.writes, 'writes');
      _perf('hosted1', 'of them, writes that wait for the disk itself, on the thread that draws', c.flushes, 'fsyncs');
      _perf('hosted1', 'bytes of the month\'s count written in an hour with nothing passing', c.bytes, 'bytes');
      expect(c.flushes, c.writes, reason: 'each as sure as it was');
      expect(c.writes, 1, reason: '360: one every ten seconds');
    });

    test('an hour linked to an official relay, whose pings alone pass', () async {
      final c = await _hour(each: (t, s, _) => _pings(t, s));
      _perf('hosted1', 'writes of the month\'s count in an hour with a link\'s pings alone passing', c.writes, 'fsynced writes');
      _perf('hosted1', 'most of the month\'s count a crash loses while only pings pass', c.lost, 'bytes');
      _perf('hosted1', 'longest a counted byte waits to be written while only pings pass', c.waited, 'seconds');
      expect(c.writes, lessThanOrEqualTo(13), reason: '360');
      expect(c.lost, lessThan(Traffic.worth));
    });

    test('an hour with a little passing', () async {
      final c = await _hour(each: (t, s, kept) {
        _pings(t, s);
        _message(t, s, kept);
      });
      _perf('hosted1', 'writes of the month\'s count in an hour with a message a minute passing', c.writes, 'fsynced writes');
      _perf('hosted1', 'most of the month\'s count a crash loses with a message a minute passing', c.lost, 'bytes');
      expect(c.writes, lessThanOrEqualTo(61), reason: '360');
    });

    test('an hour with bytes passing every second', () async {
      final c = await _hour(each: (t, s, _) => t.inWait(100000));
      _perf('hosted1', 'writes of the month\'s count in an hour with 100 KB passing every second', c.writes, 'fsynced writes');
      _perf('hosted1', 'most of the month\'s count a crash loses with 100 KB passing every second', c.lost, 'bytes');
      expect(c.writes, 360, reason: 'in use, as often as it was');
      expect(c.lost, lessThan(100000 * 10));
    });

    test('what a crash can lose beyond the last ten seconds, whatever the pace', () async {
      var worst = 0, waited = 0;
      for (final pace in const [1, 10, 100, 500, 1000, 1600, 2000, 5000, 20000]) {
        final c = await _hour(rooms: 1, each: (t, s, _) => t.inWait(pace));
        worst = max(worst, c.lost - pace * Traffic.saveEvery.inSeconds);
        waited = max(waited, c.waited);
      }
      _perf('hosted1', 'most of the month\'s count a crash can lose beyond the bytes of the last ten seconds, at nine paces', max(0, worst), 'bytes');
      _perf('hosted1', 'longest a counted byte can wait to be written, at nine paces', waited, 'seconds');
      expect(worst, lessThan(Traffic.worth));
      expect(waited, lessThan(Traffic.restEvery.inSeconds));
    });

    test('the relay this app hosts, at rest for ten minutes', () async {
      final host = await _hosted(dir);
      final disk = _tenMinutes(host);
      _perf('hosted1', 'writes of the month\'s count by a relay hosted here, ten minutes at rest', disk.writes, 'fsynced writes');
      expect(disk.writes, lessThanOrEqualTo(1), reason: '60');
    });
  });

  group('hosted2: a process is started when what it says matters', () {
    test('looks at the drive in an hour', () async {
      final rest = await _hour(), linked = await _hour(each: (t, s, _) => _pings(t, s));
      final little = await _hour(each: (t, s, kept) {
        _pings(t, s);
        _message(t, s, kept);
      });
      final busy = await _hour(each: (t, s, _) => t.inWait(1000));
      _perf('hosted2', 'looks at the drive in an hour with nothing passing', rest.looks, 'processes started');
      _perf('hosted2', 'looks at the drive in an hour with a link\'s pings alone passing', linked.looks, 'processes started');
      _perf('hosted2', 'looks at the drive in an hour with a message a minute passing', little.looks, 'processes started');
      _perf('hosted2', 'looks at the drive in an hour with 1 KB passing every second', busy.looks, 'processes started');
      expect([rest.looks, linked.looks], everyElement(lessThanOrEqualTo(13)), reason: '120: one every thirty seconds');
      expect(little.looks, lessThanOrEqualTo(40), reason: '120');
      expect(busy.looks, 120, reason: 'in use, as often as it was');
    });

    test('the relay this app hosts, at rest for ten minutes', () async {
      final host = await _hosted(dir);
      final before = DriveSpace.debugProcesses;
      _tenMinutes(host);
      _perf('hosted2', 'processes started by a relay hosted here to ask its drive\'s room, ten minutes at rest', DriveSpace.debugProcesses - before, 'processes');
      expect(DriveSpace.debugProcesses - before, lessThanOrEqualTo(host.traffic!.diskLow ? 20 : 3), reason: '20, as it still is where this drive is nearly full');
    });

    test('with its page open, the free space it shows is as fresh as it was', () async {
      final host = await _hosted(dir);
      void drawn() {}
      host.stats.addListener(drawn);
      addTearDown(() => host.stats.removeListener(drawn));
      final before = DriveSpace.debugProcesses;
      _tenMinutes(host);
      _perf('hosted2', 'processes started by a relay hosted here, ten minutes at rest with its page open', DriveSpace.debugProcesses - before, 'processes');
      expect(DriveSpace.debugProcesses - before, 20);
      // The page still there in a window put away, as Uplink Relay's is in the menu bar: nobody sees it.
      final binding = TestWidgetsFlutterBinding.instance;
      addTearDown(() => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      final shown = DriveSpace.debugProcesses;
      _tenMinutes(host);
      expect(DriveSpace.debugProcesses - shown, lessThanOrEqualTo(host.traffic!.diskLow ? 20 : 3));
    });
  });
}
