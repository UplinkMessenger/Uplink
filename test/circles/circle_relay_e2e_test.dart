import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/relay_offers.dart';
import 'package:ghost_messaging/files/files_api.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/file_seal.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/relay_host/relay_host_io.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_relay/fed_dial.dart' show WebSocketHubSocket, linkMost;
import 'package:ghost_relay/files.dart' show Files;
import 'package:ghost_relay/ws_door.dart' show dialGuarded;

import '../support/chunk_seal.dart';
import '../support/circle_records.dart';
import '../support/host_support.dart';
import '../support/space_store.dart';

// The actual relay executable, isolated from the developer's accounts and
// relay settings. Only loopback traffic crosses the process boundary.
Future<Uri> _upstream(Directory dir) async {
  final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = probe.port;
  await probe.close();
  final via = Uri.parse('ws://127.0.0.1:$port/hub');
  final root = Platform.environment['FLUTTER_ROOT'];
  final proc = await Process.start(
    root == null ? 'dart' : '$root/bin/dart',
    [
      ...relayTestEntrypoint(external: const bool.hasEnvironment('UPLINK_TEST_RELAY_DIR')),
      '--config', '${dir.path}/relay.env', '--host', '127.0.0.1', '--port', '$port', '--data', dir.path,
    ],
    workingDirectory: const String.fromEnvironment('UPLINK_TEST_RELAY_DIR', defaultValue: 'services/relay'),
    includeParentEnvironment: false,
    environment: {'GHOST_FED': 'open', 'GHOST_FED_CIRCLES': 'on', 'GHOST_PUBLIC_HUB': '$via', 'GHOST_FILES_SPACE_QUOTA': '10000000'},
  );
  final ready = Completer<void>();
  final errors = StringBuffer();
  proc.stderr.transform(utf8.decoder).listen(errors.write);
  proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
    if (!ready.isCompleted && line.contains('listening on ws://127.0.0.1:$port')) ready.complete();
  });
  proc.exitCode.then((code) {
    if (!ready.isCompleted) ready.completeError('Relay exited with $code: $errors');
  });
  addTearDown(() async {
    proc.kill();
    await proc.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        proc.kill(ProcessSignal.sigkill);
        return proc.exitCode;
      },
    );
  });
  await ready.future.timeout(const Duration(minutes: 2));
  return via;
}

class _Client {
  _Client(this.name, this.via);
  final String name;
  final Uri via;
  final signer = KeysSigner(NetKeys.generate());
  late final hub = HubCarrier(url: '$via', signer: signer);
  late final route = HubVoiceRoute(hub);
  late final circles = Circles.forTest(signer: signer, route: route, name: name);

  Future<void> start() async {
    await hub.start();
    addTearDown(hub.stop);
    addTearDown(circles.clear);
    await waitFor(() => hub.state.value == CarrierState.up, '$name did not connect');
  }

  Future<void> join(Circle c) async {
    await circles.join(circleOf(jsonDecode(jsonEncode(c.toJson())))!);
    await waitFor(() => circles.bySeed(c.seed)!.line.open, '$name never came into the circle');
  }

  Future<HangoutRoom> chat(Circle c) async {
    final chat = HangoutRoom(channel: c.channels.first, route: route, name: name, signer: signer, store: MemoryHangoutStore());
    addTearDown(chat.close);
    await chat.open();
    return chat;
  }

  FilesApi files(Circle c) {
    final api = FilesApi(
      base: via.replace(scheme: 'http', path: '/files'),
      space: FileSeal.filesRoom(c.seed),
      token: FileSeal.filesToken(c.seed),
      signer: signer,
    );
    addTearDown(api.close);
    return api;
  }
}

Future<void> _say(HangoutRoom from, HangoutRoom to, String text) async {
  expect(await from.send(text), isTrue);
  await waitFor(() => to.messages.any((m) => m.text == text), 'message lost: $text');
}

Uint8List _sealed(int size) => sealRun(
    key: NetCrypto.randomBytes(32),
    prefix: NetCrypto.randomBytes(8),
    fileId: NetCrypto.hex(NetCrypto.randomBytes(16)),
    size: size,
    first: 0,
    plain: Uint8List(size),
  );

Future<String> _upload(FilesApi api, Uint8List data) async {
  final id = await api.newBlob(data.length);
  expect(await api.put(id, 0, data), data.length);
  await api.done(id);
  return id;
}

Future<void> _read(FilesApi api, String id, Uint8List expected, {void Function()? onFirst}) async {
  final bytes = BytesBuilder(copy: false);
  await (await api.read(id)).forEach((piece) {
    if (bytes.isEmpty && piece.isNotEmpty) onFirst?.call();
    bytes.add(piece);
  });
  expect(bytes.length, expected.length);
  expect(listEquals(bytes.takeBytes(), expected), isTrue, reason: 'download differs from upload');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => HttpOverrides.global = null);

  test('two live circles use one volunteer, survive its outage and reuse it after restart', () async {
    final tmp = await Directory.systemTemp.createTemp('uplink-circle-e2e-');
    addTearDown(() => tmp.delete(recursive: true));
    final via = await _upstream(Directory('${tmp.path}/upstream'));
    final ana = _Client('Ana', via), ben = _Client('Ben', via), hal = _Client('Hal', via);
    for (final client in [ana, ben, hal]) {
      await client.start();
    }
    final kept = Kept();
    final folder = Directory('${tmp.path}/volunteer')..createSync();
    var online = true;
    Socket? wire;
    RelayHost local() => makeHost(
      kept,
      folder: folder,
      via: '$via',
      viaPlain: true,
      viaPorts: {via.port},
      viaDial: (uri) async {
        if (!online) throw const SocketException('offline');
        final socket = await Socket.connect(InternetAddress.loopbackIPv4, via.port);
        wire = socket;
        final ws = await dialGuarded(socket, uri, most: linkMost);
        return WebSocketHubSocket(ws, onDone: socket.destroy);
      },
    );
    var host = local();
    addTearDown(() => host.shutdown());
    final offers = RelayOffers(hal.circles)..watch(here: () => host);
    addTearDown(offers.dispose);
    final spaces = <({Circle c, HangoutRoom sender, HangoutRoom reader, FilesApi write, FilesApi read})>[];
    for (final (owner, member) in [(ana, ben), (ben, ana)]) {
      final c = (await owner.circles.make(name: '${owner.name} club'))!;
      await waitFor(() => owner.circles.bySeed(c.seed)!.line.open, '${owner.name} never came into it');
      await member.join(c);
      await hal.join(c);
      final write = owner.files(c);
      expect((await write.ensure(owner: c.owner, circle: roomHashOf(c))).quota, 10000000);
      final sender = await owner.chat(c), reader = await member.chat(c);
      await _say(sender, reader, 'before hosting ${c.name}');
      spaces.add((c: c, sender: sender, reader: reader, write: write, read: member.files(c)));
      expect(await offers.setLocalCircle(host, roomHashOf(c), true), isNull);
      await waitFor(() => owner.circles.relays.waiting(c).isNotEmpty, 'no offer for ${c.name}');
      expect(await owner.circles.relays.accept(c, host.relayId!), isTrue);
    }
    final id = host.relayId!;
    final rooms = spaces.map((s) => roomHashOf(s.c)).toSet();
    Future<void> linked() => waitFor(
      () => host.federation?.acceptedGrantRooms?.containsAll(rooms) == true,
      'both rooms must be accepted by the upstream',
      most: const Duration(seconds: 45),
    );
    await linked();
    // A successful HTTP read alone could hide a broken return path if the
    // upstream silently used its own copy. Temporarily move only this test
    // space's fallback out of reach, leaving the published index in place.
    Future<int> fromVolunteer(FilesApi api, String room, String blob, Uint8List data) async {
      final chunks = Directory('${tmp.path}/upstream/files/${api.space}/chunks');
      final away = await chunks.rename('${chunks.path}.aside');
      final before = host.traffic!.usage.room(room).up;
      try {
        await _read(api, blob, data);
        final served = host.traffic!.usage.room(room).up - before;
        expect(served, greaterThanOrEqualTo(data.length), reason: 'no volunteer traffic for $room');
        return served;
      } finally {
        await away.rename(chunks.path);
      }
    }

    final blobs = <String, (String, Uint8List)>{};
    final served = <String, int>{};
    for (final s in spaces) {
      final room = roomHashOf(s.c);
      expect((await s.read.info()).quota, greaterThan(10000000));
      await _say(s.sender, s.reader, 'host online ${s.c.name}');
      final data = _sealed(s == spaces.first ? 2 * Files.chunkBytes + 317 : 65536);
      final blob = await _upload(s.write, data);
      blobs[room] = (blob, data);
      final original = File('${tmp.path}/upstream/files/${s.write.space}/blobs/$blob');
      await waitFor(
        () => host.federation!.circleStore!.chunksOf(room) == data.length && !original.existsSync(),
        'file never placed for $room',
        most: const Duration(seconds: 30),
      );
      served[room] = await fromVolunteer(s.read, room, blob, data);
    }
    for (final s in spaces) {
      await waitFor(() => host.hub!.keptIn(s.sender.hubRoom) > 0, 'already-open chat must replicate');
    }
    final first = roomHashOf(spaces.first.c);
    final (large, contents) = blobs[first]!;
    await expectLater(spaces.last.read.read(large), throwsA(isA<FilesError>().having((e) => e.status, 'status', 404)));
    // Drop TCP after the first HTTP bytes. Even with one chunk prefetched,
    // the last chunk must now come from the upstream's fallback.
    final start = host.traffic!.usage.room(first).up;
    await _read(
      spaces.first.read,
      large,
      contents,
      onFirst: () {
        online = false;
        wire!.destroy();
      },
    );
    await waitFor(() => host.federation?.acceptedGrantRooms == null, 'host never disconnected');
    final partial = host.traffic!.usage.room(first).up - start;
    expect(partial, greaterThan(0));
    expect(partial, lessThan(served[first]!), reason: 'outage must interrupt the transfer');
    await hal.hub.stop();
    final during = <String, (String, Uint8List)>{};
    for (final s in spaces) {
      final (blob, bytes) = blobs[roomHashOf(s.c)]!;
      expect((await s.read.info()).quota, 10000000);
      await _say(s.reader, s.sender, 'during outage ${s.c.name}');
      await _read(s.read, blob, bytes);
      final fresh = _sealed(4096);
      final added = await _upload(s.write, fresh);
      during[roomHashOf(s.c)] = (added, fresh);
      await _read(s.read, added, fresh);
    }
    online = true;
    await hal.hub.start();
    await linked();
    for (final s in spaces) {
      expect((await s.read.info()).quota, greaterThan(10000000));
    }
    await host.shutdown();
    host = local();
    offers.watch(here: () => host);
    await host.startIfOn();
    expect(host.relayId, id);
    await linked();
    for (final s in spaces) {
      final room = roomHashOf(s.c);
      final (blob, bytes) = blobs[room]!;
      final before = host.hub!.keptIn(s.sender.hubRoom);
      expect(before, greaterThan(0), reason: 'pre-outage history must survive a restart');
      await _say(s.sender, s.reader, 'after restart ${s.c.name}');
      await waitFor(() => host.hub!.keptIn(s.sender.hubRoom) > before, 'copies did not resume for $room');
      await fromVolunteer(s.read, room, blob, bytes);
      final (added, fresh) = during[room]!;
      await _read(s.read, added, fresh);
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}
