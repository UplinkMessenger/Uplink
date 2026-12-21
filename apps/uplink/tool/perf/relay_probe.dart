// Run from the app root with the relay's package configuration.
// dart --packages=relay/.dart_tool/package_config.json tool/perf/relay_probe.dart
// Characterization only. All state is synthetic, local and disposable.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:ghost_relay/circle_relays.dart';
import 'package:ghost_relay/handles.dart';
import 'package:ghost_relay/host_limits.dart';
import 'package:ghost_relay/hub.dart';
import 'package:ghost_relay/traffic.dart';
import 'package:ghost_relay/ws_door.dart';

import '../../services/relay/test/fed_support.dart'
    show FakeNet, Install, TestRelay, unhex;

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}

Future<Map<String, Object?>> request(
  Handles h,
  String id,
  String dir, [
  String? blob,
  String? base,
]) async {
  late Map<String, Object?> answer;
  await h.said(id, {'dir': dir, 'blob': ?blob, if (blob == null || base != null) 'v': 2, 'base': ?base}, (m) => answer = m);
  check(answer['dir'] == dir || answer['code'] == 'conflict', 'No $dir response');
  return answer;
}

Future<void> partition() async {
  const urls = ['wss://home.test/hub', 'wss://edge.test/hub'];
  final net = FakeNet()..down.add(urls.first);
  final edge = TestRelay(
    net,
    'edge.test',
    seed: 2,
    keep: urls,
    roomHome: urls.first,
  );
  final user = Install();
  final room = 'a' * 32;
  final join = {'join': room, 'token': 'b' * 64, 'after': 0};
  await user.signIn(edge, device: 'phone');
  check(!edge.fed.roomsAway, 'Expected isolated edge');
  user.say(join);
  user.say({'dir': 'curl-keep', 'blob': 'version-A'});
  await net.settle();
  check(user.said.any((m) => m['room'] == room && m['retry'] == true), 'Isolated join should be retried');
  final ack = user.said.lastWhere((m) => m['about'] == 'curl-keep')['retry'];
  check(ack == true, 'Isolated sync must be retried');
  user.socket.add(Uint8List.fromList([Hub.toRoomKept, ...unhex(room), 42]));
  await net.settle();
  final local = await request(edge.handles, user.id, 'curl-kept');
  check(local['blob'] == null && edge.hub.keptIn(room) == 0, 'Edge created a shadow copy');
  stdout.writeln(
    'Isolated edge: write retry=$ack, local read=${local["blob"]}, local room frames=${edge.hub.keptIn(room)}',
  );
  final home = TestRelay(net, 'home.test', keep: urls);
  net.down.clear();
  await net.pass(const Duration(minutes: 11));
  await net.settle();
  check(edge.fed.roomsAway, 'Expected restored home link');
  final code = user.socket.other.code;
  user.said.clear();
  user.frames.clear();
  await user.signIn(edge, device: 'phone');
  user.say(join);
  user.say({'dir': 'curl-kept'});
  await net.settle();
  check(user.said.any((m) => m['room'] == room && m['ok'] == true), 'rejoin');
  final found = user.said.lastWhere((m) => m['dir'] == 'curl-kept')['blob'];
  stdout.writeln(
    'After reconnect: close=$code, routed read=$found, replayed=${user.frames.length}, home frames=${home.hub.keptIn(room)}, edge frames=${edge.hub.keptIn(room)}',
  );
  user.leave();
  edge.hub.stop();
  home.hub.stop();
}

Future<void> disk(Directory root, {required bool low}) async {
  final dir = Directory('${root.path}/disk-$low');
  var now = DateTime.utc(2026, 12, 1);
  final traffic = Traffic(
    limits: const HostLimits(disk: 1 << 30),
    drivePath: dir.path,
    spaceOf: (p) async =>
        DriveSpace(mount: p, total: 1 << 30, free: low ? 1 : 1 << 29),
  );
  await traffic.lookAtDrive();
  check(traffic.diskLow == low, 'Bad disk fixture');
  Hub open() => Hub(
    wire: WireBudget(traffic: traffic),
    dataDir: dir,
    keepHeld: true,
    now: () => now,
  )..start();
  final hub = open();
  final since = hub.started;
  final held = hub.deliver('a' * 32, 'b' * 32, [5]) == false;
  final before = hub.heldCount;
  await hub.stopAsync();
  now = now.add(const Duration(minutes: 2));
  final next = open();
  stdout.writeln(
    'diskLow=$low held=$held before=$before restored=${next.heldCount} sameSince=${next.started == since}',
  );
  check(next.heldCount == (low ? 0 : 1), 'Unexpected restoration');
  check((next.started == since) != low, 'Continuity did not reflect volatile storage');
  await next.stopAsync();
  traffic.close();
}

Future<void> history() async {
  final now = DateTime.utc(2026, 12, 1);
  final hub = Hub(now: () => now, keptRoomsMost: 1)..start();
  final one = 'a' * 32, two = 'b' * 32, hash = 'c' * 64;
  Uint8List frame(String room) =>
      Uint8List.fromList([Hub.toRoom, ...unhex(room), ...unhex('d' * 32), 42]);
  hub.keepCopy(one, hash, frame(one), now);
  check(hub.keptIn(one) == 1, 'Missing first room');
  final accepted = hub.keepCopy(two, hash, frame(two), now);
  check(!accepted && hub.keptIn(two) == 0, 'False retention receipt');
  stdout.writeln(
    'Room budget: second keepCopy=$accepted, retained=${hub.keptIn(two)}',
  );
  await hub.stopAsync();
}

// Compare the receiver shape used by the CLI with the callbacks in the test
// fixture. This isolates admission, without starting a real CLI or federation.
Future<void> circleReceiver(Directory root) async {
  final now = DateTime.utc(2026, 12, 1);
  final at = now.millisecondsSinceEpoch;
  final circle = 'c' * 64, room = 'b' * 32, to = 'a' * 32;
  final sender = unhex('d' * 32);
  for (final wired in [false, true]) {
    final hub = Hub(now: () => now)..start();
    final receiver = CircleStore(
      dir: Directory('${root.path}/circle-$wired'),
      disk: () => 1 << 20,
      circles: () => {circle},
      keepCopy: wired ? hub.keepCopy : null,
      holdCopy: wired ? hub.holdCopy : null,
    );
    check(receiver.left(circle) > 0, 'No room in fixture');
    final history = ChunkFrames.keep(circle, room, 'e' * 64, at, [
      Hub.toRoom,
      ...unhex(room),
      ...sender,
      42,
    ]);
    final dm = ChunkFrames.hold(circle, to, at, [Hub.toPeer, ...sender, 43]);
    final kept = receiver.answer({...history, 'id': 1})?['a'];
    final held = receiver.answer({...dm, 'id': 2})?['a'];
    stdout.writeln(
      'Circle callbacks=$wired: history=$kept mailbox=$held '
      'retained=${hub.keptIn(room)}/${hub.heldCount}',
    );
    await hub.stopAsync();
  }
}

Future<void> versions(Directory root) async {
  final dir = Directory('${root.path}/writes');
  final h = Handles(dataDir: dir)..load();
  final id = 'c' * 32;
  await request(h, id, 'curl-keep', 'original');
  h.save();
  final a = await request(h, id, 'curl-kept');
  final b = await request(h, id, 'curl-kept');
  check(a['blob'] == b['blob'], 'Different bases');
  final ok1 = await request(h, id, 'curl-keep', 'A', a['rev'] as String);
  final ok2 = await request(h, id, 'curl-keep', 'B', b['rev'] as String);
  final cold = Handles(dataDir: dir)..load();
  final live = await request(h, id, 'curl-kept');
  final prior = await request(cold, id, 'curl-kept');
  check(ok1['ok'] == true && ok2['code'] == 'conflict' && live['blob'] == 'A' && prior['blob'] == 'A', 'Stale edit or missing commit');
  stdout.writeln(
    'Same base: accepted=${ok1["ok"]}, second=${ok2["code"]}, live=${live["blob"]}, cold before save=${prior["blob"]}',
  );
  h.save();
  final after = Handles(dataDir: dir)..load();
  stdout.writeln(
    'Cold after save=${(await request(after, id, "curl-kept"))["blob"]}',
  );
}

String ms(int us) => (us / 1000).toStringAsFixed(2);

// Use the real synchronous Handles.save() path, measuring a same-size edit.
// The first write warms up and creates the file. No sessions or network I/O.
Future<void> snapshots(Directory root, int mib) async {
  final dir = Directory('${root.path}/snapshots-$mib');
  final h = Handles(dataDir: dir)..load();
  const bytes = 64 << 10;
  String id(int i) => i.toRadixString(16).padLeft(32, '0');
  final blob = 'a' * bytes;
  for (var i = 0; i < mib * 16; i++) {
    await request(h, id(i), 'curl-keep', blob);
  }
  h.save();
  final times = <int>[];
  for (var i = 0; i < 7; i++) {
    await request(h, id(0), 'curl-keep', '${blob.substring(1)}$i');
    final sw = Stopwatch()..start();
    h.save();
    times.add(sw.elapsedMicroseconds);
  }
  times.sort();
  final file = File('${dir.path}/handles.json');
  check(file.lengthSync() >= mib << 20, 'Snapshot short');
  final sw = Stopwatch()..start();
  final restored = Handles(dataDir: dir)..load();
  final read = sw.elapsedMicroseconds;
  check(restored.keptBytes == h.keptBytes, 'Restore short');
  stdout.writeln(
    'Handles $mib MiB: file=${file.lengthSync()} B, synchronous save ms min/median/max=${ms(times.first)}/${ms(times[3])}/${ms(times.last)}, reload=${ms(read)} ms',
  );
}

Future<void> main() async {
  final dir = Directory.systemTemp.createTempSync('uplink-relay-probe-');
  try {
    await partition();
    await versions(dir);
    await history();
    await circleReceiver(dir);
    await disk(dir, low: false);
    await disk(dir, low: true);
    for (final size in [1, 8, 32]) {
      await snapshots(dir, size);
    }
  } finally {
    dir.deleteSync(recursive: true);
  }
}
