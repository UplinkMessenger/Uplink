// Two real account routes over the in-memory hub and the test Iroh transport.
// The Files queue, storage, Direct proofs and sealed chunks are the app's.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/ui/files_screen.dart';
import 'package:ghost_messaging/files/files_http.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/net/p2p/node.dart';
import 'package:ghost_messaging/net/p2p/p2p.dart' show DirectNode, DirectFileLinks;
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/file_seal.dart';

import '../support/direct_world.dart';
import '../support/space_store.dart' show ChangedRoster;
import '../support/fake_p2p.dart';
import '../support/list_harness.dart';
import 'file_turns.dart';

// The widget clock should not run the switchboard or the network. Capture
// the exact handoff into Direct here; the transfer tests exercise the routes.
class _MenuNode extends Fake implements DirectNode {
  _MenuNode(this.me);

  @override
  final String me;
  @override
  final _MenuLinks files = _MenuLinks();

  @override
  Future<void> up() async {}
}

class _MenuLinks extends Fake implements DirectFileLinks {
  Object? provider;
  @override
  bool get enabled => true;
  @override
  bool get mayMeet => true;
  @override
  final friends = [NetKeys.generate().id];
  @override
  void refresh() {}

  @override
  bool serve(Object provider, Future<void> Function(P2pStream) receive, VoidCallback ended, {Set<String> Function()? members}) {
    expect(this.provider, isNull);
    this.provider = provider;
    return true;
  }

  @override
  void stop(Object provider) {
    expect(this.provider, same(provider));
    this.provider = null;
  }
}

class _Relay implements FilesHttp {
  _Relay(this.bytes);
  final Uint8List bytes;
  final ranges = <String>[];

  @override
  Future<FilesAnswer> send(String method, Uri url, Map<String, String> headers, List<int>? body) async {
    final range = headers['range']!;
    ranges.add(range);
    final pair = range.substring('bytes='.length).split('-');
    final start = int.parse(pair.first), end = int.parse(pair.last);
    return (status: 206, body: Stream<List<int>>.value(bytes.sublist(start, end + 1)));
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late World world;
  late Directory temp;
  late CoreInstall laptop, desktop;
  late FilesStore from, to;
  late VoiceChannel channel;
  late SpaceFile file;
  late Uint8List original, encrypted;
  late File copy;
  late _Relay relay;
  late bool signedIn;

  late Roster sourceRoster, readerRoster;
  Future<Roster> signed(Roster roster) {
    final signer = KeysSigner(desktop.account.keys);
    return roster.signedBy(signer.id, signer.publicKey, signer.sign);
  }

  Future<void> start({int chunk = 4096, int count = 7, bool withRelay = true, bool members = false, bool friends = false}) async {
    world = World();
    signedIn = true;
    temp = await Directory.systemTemp.createTemp('uplink-private-files-');
    addTearDown(() => temp.delete(recursive: true));
    final account = world.account('owner');
    laptop = CoreInstall(world, members ? world.account('reader') : account);
    desktop = CoreInstall(world, account);
    if (friends) {
      laptop.add(account);
      desktop.add(laptop.account);
    }
    for (final device in [desktop, laptop]) {
      await device.start();
      addTearDown(device.stop);
    }
    if (!members) {
      await world.until(() => laptop.direct.ownDevices == 1 && desktop.direct.ownDevices == 1, 'both signed device cards');
    } else if (friends) {
      await world.until(() => laptop.direct.friendsDevices == 1 && desktop.direct.friendsDevices == 1, 'friend cards');
    }
    channel = VoiceChannel.make('Files', owner: NetCrypto.hex(account.keys.public), kind: SpaceKind.files);
    if (members) {
      final first = Roster.first(channel.owner, kind: SpaceKind.files);
      sourceRoster = readerRoster = await signed(first.next(assigned: {if (!friends) laptop.account.id: Role.member}));
    }
    original = Uint8List.fromList(List.generate((count - 1) * chunk + 17, (i) => (31 * i + 13) & 255));
    file = SpaceFile(
      id: 'ac' * 16, name: 'private.pdf', mime: 'application/pdf', size: original.length,
      key: NetCrypto.randomBytes(32), prefix: NetCrypto.randomBytes(8), chunk: chunk,
      sha: NetCrypto.hex(NetCrypto.sha256(original)), by: account.id, byName: 'Owner', at: world.clock.ms,
    );
    encrypted = await core.sealChunks(file: file.sealed, first: 0, plain: original);
    relay = _Relay(encrypted);
    FilesStore store(CoreInstall device, String dir, bool http) {
      final store = FilesStore.forTest(
        base: http ? Uri.parse('https://relay.invalid/files') : null,
        data: Directory('${temp.path}/$dir'),
        signer: KeysSigner(device.account.keys), direct: device.direct, http: () => relay,
        route: members ? HubVoiceRoute(device.hub) : null,
        roster: members ? (_) => device == desktop ? sourceRoster : readerRoster : null,
        signerReady: () => device != desktop || signedIn,
      );
      addTearDown(store.clear);
      store.put(channel, [file]);
      return store;
    }
    from = store(desktop, 'desktop', false);
    to = store(laptop, 'laptop', withRelay);
    copy = File(from.cachedPath(file));
    await copy.parent.create(recursive: true);
    await copy.writeAsBytes(original);
    expect(from.canKeepDirect(channel, file), isTrue);
    expect(from.sharingDirect(channel, file), isFalse);
  }

  Future<void> share() async {
    await from.keepDirect(channel, file, bytesPerSecond: 32 << 20);
    expect(from.sharingDirect(channel, file), isTrue);
    final peers = await laptop.direct.files.peers();
    expect(peers, contains(desktop.direct.nodeId));
    await world.until(
      () => (desktop.direct.node as FakeP2pNode).allowed[laptop.direct.nodeId]?.contains(P2pChannel.files) ?? false,
      'both sides proved the account',
    );
  }

  group('Files menu', () {
    late _MenuNode node;
    setUp(() {
      ListPhone(const []).install();
      final signer = KeysSigner(NetKeys.generate());
      node = _MenuNode(signer.id);
      channel = VoiceChannel.make('Private', owner: NetCrypto.hex(signer.publicKey), kind: SpaceKind.files);
      original = Uint8List.fromList(List.generate(8193, (i) => i & 255));
      file = SpaceFile(
        id: 'ab' * 16, name: 'sample.pdf', mime: 'application/pdf', size: original.length,
        key: NetCrypto.randomBytes(32), prefix: NetCrypto.randomBytes(8), chunk: 4096,
        sha: NetCrypto.hex(NetCrypto.sha256(original)), by: signer.id, byName: 'Owner', at: 1700000000000,
      );
      temp = Directory.systemTemp.createTempSync('uplink-private-menu-');
      addTearDown(() => temp.deleteSync(recursive: true));
      from = FilesStore.forTest(base: null, data: temp, signer: signer, direct: node);
      from.put(channel, [file]);
      copy = File(from.cachedPath(file))
        ..createSync(recursive: true)
        ..writeAsBytesSync(original);
    });

    testWidgets('a member download waits for consent and reuses a copy that arrives during confirmation', (t) async {
      try {
        copy.deleteSync();
        await pumpScreen(t, await loadSheet(t), FilesSpaceScreen(channel: channel, store: from), AppState(), size: const Size(700, 1120));
        await t.longPress(find.text(file.name).first);
        await settle(t);
        await t.tap(find.text('Download from members'));
        await settle(t);
        expect(find.textContaining('Peers may see your IP address.'), findsOneWidget);
        expect(from.transfers, isEmpty);
        expect(copy.existsSync(), isFalse);
        copy.writeAsBytesSync(original);
        await t.tap(find.text('Download').last);
        await settle(t);
        expect(find.text('File downloaded.'), findsOneWidget);
        expect(from.transfers, isEmpty);
        expect(copy.readAsBytesSync(), original);
        expect(node.files.provider, isNull);
      } finally {
        await t.pumpWidget(const SizedBox());
        await finishFileTurns(t, from.clear());
      }
    });

    testWidgets('offers two private limits, then Stop without deleting the copy', (t) async {
      try {
        final sheet = await loadSheet(t);
        await pumpScreen(
          t, sheet, FilesSpaceScreen(channel: channel, store: from), AppState(), size: const Size(700, 1120),
        );
        Future<void> menu() async {
          await t.longPress(find.text(file.name).first);
          await settle(t);
        }
        Future<void> choose(String label) async {
          await t.tap(find.text(label).last);
          await settle(t);
        }

        for (final duration in ['For one hour', 'For 24 hours']) {
          await menu();
          expect(find.text('Stop sharing with my devices'), findsNothing);
          await choose('Keep available on this device');
          expect(find.textContaining('Only your paired devices'), findsOneWidget);
          expect(find.text('Up to 256 KiB/s'), findsOneWidget);
          expect(find.text('Up to 1 MiB/s'), findsOneWidget);
          await choose(duration);
          final ready = find.text('Available to your other devices.');
          for (var turn = 0; turn < 200 && ready.evaluate().isEmpty; turn++) {
            await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
            await t.pump(const Duration(milliseconds: 10));
          }
          expect(ready, findsOneWidget);
          expect(node.files.provider, isNotNull);
          expect(from.sharingDirect(channel, file), isTrue);
          expect(from.sharingWithMembers(channel, file), isFalse);
          await menu();
          expect(find.text('Share with space members'), findsNothing);
          expect(find.text('Keep available on this device'), findsNothing);
          await choose('Stop sharing with my devices');
          expect(find.text('Sharing stopped. Copies already saved stay on your devices.'), findsOneWidget);
          expect(from.sharingDirect(channel, file), isFalse);
          expect(node.files.provider, isNull);
          expect(copy.readAsBytesSync(), original);
          await t.pump(const Duration(seconds: 12));
          await settle(t);
        }
        await menu();
        await choose('Share with space members');
        expect(find.textContaining('Peers may see your IP address.'), findsOneWidget);
        expect(node.files.provider, isNull);
        await choose('For one hour');
        final ready = find.text('Available to members with file access.');
        for (var turn = 0; turn < 200 && ready.evaluate().isEmpty; turn++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
          await t.pump(const Duration(milliseconds: 10));
        }
        expect(ready, findsOneWidget);
        expect(node.files.provider, isNotNull);
        expect(from.sharingWithMembers(channel, file), isTrue);
        await menu();
        expect(find.text('Stop sharing with my devices'), findsNothing);
        await choose('Stop sharing with members');
        expect(find.text('Sharing stopped. Copies already saved stay on those devices.'), findsOneWidget);
        expect(from.sharingWithMembers(channel, file), isFalse);
        expect(node.files.provider, isNull);
        expect(copy.readAsBytesSync(), original);
      } finally {
        await t.pumpWidget(const SizedBox());
        await finishFileTurns(t, from.clear());
      }
    }, timeout: const Timeout(Duration(seconds: 40)));
  });

  for (final friends in [false, true]) {
    final route = friends ? 'a verified friend with the default role' : 'a signed non-contact in a private meeting';
    test('$route needs both opt-ins and proves access to the exact file', () async {
      await start(members: true, friends: friends, withRelay: false);
      expect(from.canKeepForMembers(channel, file), isTrue);
      expect(to.canFetchFromMembers(channel, file), isTrue);
      await from.keepDirect(channel, file);
      expect(from.sharingWithMembers(channel, file), isFalse);
      await expectLater(to.fetchFromMembers(channel, file), throwsA(isA<FilesError>()));
      from.stopDirect(channel, file);
      await from.keepDirect(channel, file, includeMembers: true);
      await expectLater(to.fetch(channel, file), throwsA(isA<FilesError>()));
      final sent = <Uint8List>[], asks = <Uint8List>[];
      final expected = friends ? P2pChannel.files : P2pChannel.spaceFiles;
      world.mesh.onFrame = (sender, kind, data) {
        if (kind == expected) (sender == desktop.direct.node ? sent : asks).add(data);
      };
      final result = await to.fetchFromMembers(channel, file);
      expect(await File(result).readAsBytes(), original);
      expect(sent.first, hasLength(32));
      expect(sent.skip(1).expand((part) => part), orderedEquals(encrypted));
      expect(core.irohFileRead(asks.single), isNull);
      expect(core.irohMatchProof(
        key: file.sealed.key, room: FileSeal.filesRoom(channel.seed), blob: file.id,
        sender: desktop.direct.nodeId!, reader: laptop.direct.nodeId!, challenge: sent.first, proof: asks.single,
      )?.count, 7);
      if (!friends) {
        expect(desktop.direct.links, isEmpty);
        expect(laptop.direct.links, isEmpty);
        expect(world.mesh.dials.every((d) => d.channel == P2pChannel.spaceFiles), isTrue);
      }
      from.stopDirect(channel, file);
      final allowed = (desktop.direct.node as FakeP2pNode).allowed[laptop.direct.nodeId];
      expect(allowed?.contains(expected) ?? false, isFalse);
    });

    test('$route loses access mid-stream when banned, even if the reader kept an earlier roster', () async {
      await start(members: true, friends: friends);
      final banned = await signed(sourceRoster.next(banned: {laptop.account.id}));
      await from.keepDirect(channel, file, includeMembers: true);
      var sent = 0;
      world.mesh.onFrame = (sender, kind, data) {
        if (kind != (friends ? P2pChannel.files : P2pChannel.spaceFiles) || sender != desktop.direct.node) return;
        if (++sent == 3) sourceRoster = banned; // challenge, then two chunks
      };
      final result = await to.fetchFromMembers(channel, file);
      expect(sent, 3);
      expect(await File(result).readAsBytes(), original);
      expect(relay.ranges, ['bytes=${2 * (file.chunk + 16)}-${encrypted.length - 1}']);
      expect(from.canKeepForMembers(channel, file), isFalse);
    });
  }

  test('a non-owner can seed a verified download to a third member with the original offline', () async {
    await start(members: true, withRelay: false);
    final third = CoreInstall(world, world.account('third'));
    sourceRoster = readerRoster = await signed(sourceRoster.next(assigned: {
      laptop.account.id: Role.member, third.account.id: Role.member,
    }));
    await from.keepDirect(channel, file, includeMembers: true);
    final saved = await to.fetchFromMembers(channel, file);
    expect(await File(saved).readAsBytes(), original);
    expect(to.sharingDirect(channel, file), isFalse);
    expect(file.by, isNot(laptop.account.id));

    desktop.direct.setOn(false);
    await world.until(() => desktop.direct.node.state.value == P2pState.off, 'the original provider went offline');
    expect(from.sharingDirect(channel, file), isFalse);
    await third.start();
    addTearDown(third.stop);
    final receiver = FilesStore.forTest(
      base: null, signer: KeysSigner(third.account.keys), direct: third.direct,
      data: Directory('${temp.path}/third'), route: HubVoiceRoute(third.hub), roster: (_) => readerRoster,
    );
    addTearDown(receiver.clear);
    receiver.put(channel, [file]);
    await expectLater(receiver.fetchFromMembers(channel, file), throwsA(isA<FilesError>()));
    expect(receiver.cached(file), isNull);

    final sent = <Uint8List>[];
    world.mesh.onFrame = (sender, kind, data) {
      if (kind == P2pChannel.spaceFiles && sender == laptop.direct.node) sent.add(data);
    };
    await to.keepDirect(channel, file, includeMembers: true);
    expect(to.sharingWithMembers(channel, file), isTrue);
    final path = await receiver.fetchFromMembers(channel, file);
    expect(await File(path).readAsBytes(), original);
    expect(sent.first, hasLength(32));
    expect(sent.skip(1).expand((part) => part), orderedEquals(encrypted));
    expect(world.mesh.dials.last.from, same(third.direct.node));
    expect(world.mesh.dials.last.to, laptop.direct.nodeId);
    expect(third.direct.links, isEmpty);
    expect(relay.ranges, isEmpty);
    to.stopDirect(channel, file);
    expect(await File(saved).readAsBytes(), original);
  });

  test('a verified friend without the exact file key gets only a fresh challenge', () async {
    await start(members: true, friends: true, withRelay: false);
    await from.keepDirect(channel, file, includeMembers: true);
    final wrong = SpaceFile(
      id: file.id, name: file.name, size: file.size, mime: file.mime, chunk: file.chunk,
      sha: file.sha, key: NetCrypto.randomBytes(32), prefix: file.prefix, by: file.by, byName: file.byName, at: file.at,
    );
    to.put(channel, [wrong]);
    final sent = <Uint8List>[];
    world.mesh.onFrame = (sender, kind, data) {
      if (kind == P2pChannel.files && sender == desktop.direct.node) sent.add(data);
    };
    for (var attempt = 0; attempt < 2; attempt++) {
      await expectLater(to.fetchFromMembers(channel, wrong), throwsA(isA<FilesError>()));
      expect(to.cached(wrong), isNull);
    }
    expect(sent, hasLength(2));
    expect(sent, everyElement(hasLength(32)));
    expect(sent.last, isNot(orderedEquals(sent.first)));
  });

  test('going invisible leaves the private room immediately', () async {
    await start(members: true, withRelay: false);
    final meeting = core.irohFileMeeting(key: file.key, room: FileSeal.filesRoom(channel.seed), blob: file.id)!;
    await from.keepDirect(channel, file, includeMembers: true);
    expect(desktop.hub.joins(meeting.room), isTrue);
    desktop.direct.setMode('invisible');
    expect(desktop.hub.joins(meeting.room), isFalse);
    expect(from.canKeepForMembers(channel, file), isFalse);
    await expectLater(to.fetchFromMembers(channel, file), throwsA(isA<FilesError>()));
    expect(world.mesh.dials, isEmpty);
  });

  test('revoked, unsigned and forged names cannot obtain a room grant', () async {
    await start(members: true, withRelay: false);
    await from.keepDirect(channel, file, includeMembers: true);
    final signer = KeysSigner(laptop.account.keys);
    final next = sourceRoster.next();
    final forged = await next.signedBy(signer.id, signer.publicKey, signer.sign);
    final revoked = await signed(sourceRoster.next(assigned: const {}));
    for (final record in [revoked, next, forged]) {
      sourceRoster = record;
      expect(from.canKeepForMembers(channel, file), isFalse);
      await expectLater(to.fetchFromMembers(channel, file), throwsA(isA<FilesError>()));
      expect(to.cached(file), isNull);
      expect(world.mesh.dials, isEmpty);
    }
  });

  test('a temporary room is withdrawn when the offer expires', () async {
    await start(members: true, withRelay: false);
    final meeting = core.irohFileMeeting(key: file.sealed.key, room: FileSeal.filesRoom(channel.seed), blob: file.id)!;
    await from.keepDirect(channel, file, includeMembers: true, forHowLong: const Duration(milliseconds: 700));
    expect(desktop.hub.joins(meeting.room), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 750));
    expect(desktop.hub.joins(meeting.room), isFalse);
    expect(from.sharingWithMembers(channel, file), isFalse);
    await expectLater(to.fetchFromMembers(channel, file), throwsA(isA<FilesError>()));
    expect(world.mesh.dials, isEmpty);
  });

  test('one complete chunk on disk resumes from a paired device without any Files relay', () async {
    await start(chunk: 128 << 10, count: 19, withRelay: false);
    await share();
    final paths = core.filesCachePaths(root: '${temp.path}/laptop/cache', id: file.id, name: file.name);
    await File(paths.part).parent.create(recursive: true);
    await File(paths.part).writeAsBytes(original.sublist(0, file.chunk + 7));
    final asks = <core.IrohFileRequest>[];
    final frames = <Uint8List>[];
    world.mesh.onFrame = (sender, kind, data) {
      if (kind != P2pChannel.files) return;
      if (sender == laptop.direct.node) {
        asks.add(core.irohFileRead(data)!);
      } else {
        frames.add(data);
      }
    };
    final result = await to.fetch(channel, file);
    expect(await File(result).readAsBytes(), original);
    expect(asks.map((r) => r.first), unorderedEquals([1, 17]));
    expect(asks.map((r) => r.count), unorderedEquals([16, 2]));
    expect(frames.every((part) => part.length <= core.irohFileLimits().frame), isTrue);
    expect(frames.fold<int>(0, (n, part) => n + part.length), encrypted.length - file.chunk - 16);
    expect(relay.ranges, isEmpty);
    expect(to.transfers, isEmpty);
    expect(File(paths.part).existsSync(), isFalse);
  });

  for (final failure in ['disconnect', 'bad tag', 'stop']) {
    test('after $failure the encrypted relay supplies only the missing suffix', () async {
      await start();
      await share();
      var sent = 0;
      world.mesh.onFrame = (sender, kind, data) {
        if (kind != P2pChannel.files || sender != desktop.direct.node) return;
        sent++;
        if (sent == 3 && failure == 'disconnect') world.mesh.cut(sender, laptop.direct.node as FakeP2pNode);
        if (sent == 3 && failure == 'stop') from.stopDirect(channel, file);
        if (sent == 4 && failure == 'bad tag') data[0] ^= 1;
      };
      final result = await to.fetch(channel, file);
      expect(await File(result).readAsBytes(), original);
      expect(sent, greaterThanOrEqualTo(3));
      expect(relay.ranges, ['bytes=${3 * (file.chunk + 16)}-${encrypted.length - 1}']);
      if (failure == 'stop') {
        expect(from.sharingDirect(channel, file), isFalse);
        expect(sent, 3);
      }
    });
  }

  test('when the only source stops, a later fetch resumes from the verified prefix on disk', () async {
    await start(withRelay: false);
    await share();
    var sent = 0;
    world.mesh.onFrame = (sender, kind, data) {
      if (kind == P2pChannel.files && sender == desktop.direct.node && ++sent == 3) from.stopDirect(channel, file);
    };
    await expectLater(to.fetch(channel, file), throwsA(isA<FilesError>()));
    expect(to.cached(file), isNull);
    final paths = core.filesCachePaths(root: '${temp.path}/laptop/cache', id: file.id, name: file.name);
    expect(await File(paths.part).readAsBytes(), original.sublist(0, 3 * file.chunk));
    await share();
    final asks = <core.IrohFileRequest>[];
    world.mesh.onFrame = (sender, kind, data) {
      if (kind == P2pChannel.files && sender == laptop.direct.node) asks.add(core.irohFileRead(data)!);
    };
    expect(await File(await to.fetch(channel, file)).readAsBytes(), original);
    expect(asks.single.first, 3);
    expect(asks.single.count, 4);
    expect(relay.ranges, isEmpty);
  });

  test('a second paired computer can complete the missing pieces before the relay is needed', () async {
    await start();
    await share();
    final other = CoreInstall(world, laptop.account);
    await other.start();
    addTearDown(other.stop);
    final spare = FilesStore.forTest(
      base: null, data: Directory('${temp.path}/spare'), signer: KeysSigner(other.account.keys), direct: other.direct,
    );
    addTearDown(spare.clear);
    spare.put(channel, [file]);
    await File(spare.cachedPath(file)).create(recursive: true);
    await File(spare.cachedPath(file)).writeAsBytes(original);
    await spare.keepDirect(channel, file);
    await world.until(() => laptop.direct.ownDevices == 2, 'both computers are known');
    await laptop.direct.files.peers();
    final computers = {desktop.direct.node: from, other.direct.node: spare};
    await world.until(
      () => computers.keys.every((node) => (node as FakeP2pNode).allowed[laptop.direct.nodeId]?.contains(P2pChannel.files) ?? false),
      'both providers have the account proof',
    );
    final asks = <core.IrohFileRequest>[];
    final sources = <FakeP2pNode>{};
    var sent = 0;
    world.mesh.onFrame = (sender, kind, data) {
      if (kind != P2pChannel.files) return;
      if (sender == laptop.direct.node) {
        asks.add(core.irohFileRead(data)!);
      } else {
        sources.add(sender);
        if (++sent == 3) computers[sender]!.stopDirect(channel, file);
      }
    };
    expect(await File(await to.fetch(channel, file)).readAsBytes(), original);
    expect(asks.map((ask) => ask.first), [0, 3]);
    expect(asks.map((ask) => ask.count), [7, 4]);
    expect(sources, unorderedEquals(computers.keys));
    expect(relay.ranges, isEmpty);
  });

  test('a different account, a different room and an unshared file cannot get a piece', () async {
    await start();
    final friend = CoreInstall(world, world.account('friend'));
    friend.add(desktop.account);
    desktop.add(friend.account);
    await desktop.contacts();
    await friend.start();
    addTearDown(friend.stop);
    await world.until(() => desktop.direct.friendsDevices != 0 && friend.direct.friendsDevices != 0, 'friend cards');
    await share();
    final target = desktop.direct.node;
    final outsider = friend.direct.node;
    await expectLater(outsider.open(target.nodeId!, P2pChannel.files, hint: target.whereabouts.value), throwsA(isA<P2pError>()));
    expect(await friend.direct.core.irohFilePeers(false), isEmpty);
    final room = FileSeal.filesRoom(channel.seed);
    for (final ask in [
      core.irohFileAsk((room: '00' * 16, blob: file.id, first: 0, count: 1))!,
      core.irohFileAsk((room: room, blob: '00' * 16, first: 0, count: 1))!,
      core.irohFileAsk((room: room, blob: file.id, first: 7, count: 1))!,
      Uint8List.fromList([1, 2, 3]),
    ]) {
      final line = (await laptop.direct.files.open(target.nodeId!))!;
      await line.add(ask);
      expect(await line.frames.toList(), isEmpty);
      await line.close();
    }
    from.stopDirect(channel, file);
    expect((target as FakeP2pNode).allowed[laptop.direct.nodeId], {P2pChannel.packets});
    await expectLater(laptop.direct.files.open(target.nodeId!), throwsA(isA<P2pError>()));
  });

  test('Stop cancels a pending grant and it can never publish after a replacement', () async {
    await start();
    final preparing = from.keepDirect(channel, file);
    expect(from.sharingDirect(channel, file), isTrue);
    final competing = from.keepDirect(channel, file);
    from.stopDirect(channel, file);
    expect(from.sharingDirect(channel, file), isFalse);
    final stopped = expectLater(preparing, throwsA(isA<FilesError>().having((e) => e.status, 'stopped', -1)));
    final rejected = expectLater(competing, throwsA(isA<FilesError>()));
    await share();
    await Future.wait([stopped, rejected]);
    expect(from.sharingDirect(channel, file), isTrue);
    expect(await File(await to.fetch(channel, file)).readAsBytes(), original);
    expect(relay.ranges, isEmpty);
  });

  test('changed cache bytes cannot be sealed under the old key and nonce', () async {
    await start();
    final changed = Uint8List.fromList(original);
    changed[0] ^= 1;
    await copy.writeAsBytes(changed);
    await expectLater(from.keepDirect(channel, file), throwsA(isA<FilesError>()));
    expect(from.sharingDirect(channel, file), isFalse);
    await copy.writeAsBytes(original);
    await share();
    await copy.writeAsBytes(changed);
    final result = await to.fetch(channel, file);
    expect(await File(result).readAsBytes(), original);
    expect(relay.ranges, ['bytes=0-${encrypted.length - 1}']);
    expect(from.sharingDirect(channel, file), isFalse);
  });

  test('losing the account while serving a file cuts off even the current request', () async {
    await start();
    await share();
    var sent = 0;
    world.mesh.onFrame = (sender, kind, data) {
      if (kind == P2pChannel.files && sender == desktop.direct.node && ++sent == 2) signedIn = false;
    };
    expect(await File(await to.fetch(channel, file)).readAsBytes(), original);
    expect(sent, 2);
    expect(relay.ranges, ['bytes=${2 * (file.chunk + 16)}-${encrypted.length - 1}']);
    expect(from.sharingDirect(channel, file), isFalse);
    expect(from.canKeepDirect(channel, file), isFalse);
    signedIn = true;
    expect(from.sharingDirect(channel, file), isFalse);
  });

  test('switching Direct off closes admission and does not republish the offer on reconnect', () async {
    await start();
    await share();
    desktop.direct.setOn(false);
    expect(from.sharingDirect(channel, file), isFalse);
    expect(from.canShareDirect, isFalse);
    await world.settle();
    desktop.direct.setOn(true);
    await world.settle();
    expect(from.canShareDirect, isTrue);
    expect(from.sharingDirect(channel, file), isFalse);
    expect((desktop.direct.node as FakeP2pNode).allowed.values.any((set) => set.contains(P2pChannel.files)), isFalse);
  });

  test('removal, expiry and leaving the account each revoke the offer', () async {
    await start();
    await share();
    from.put(channel, []);
    expect(from.sharingDirect(channel, file), isFalse);
    expect(from.canKeepDirect(channel, file), isFalse);
    from.put(channel, [file]);
    await from.keepDirect(channel, file, forHowLong: const Duration(milliseconds: 350));
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(from.sharingDirect(channel, file), isFalse);
    await share();
    await from.leaveDrives();
    expect(from.sharingDirect(channel, file), isFalse);
    await expectLater(from.keepDirect(channel, file, bytesPerSecond: 0), throwsA(isA<FilesError>()));
    await expectLater(from.keepDirect(channel, file, forHowLong: Duration.zero), throwsA(isA<FilesError>()));
  });
}
