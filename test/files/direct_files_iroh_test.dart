// Like test/net/p2p_node_ffi_test.dart, this uses the machine's own addresses.
// The hub for account cards is in memory. No Files server, public account,
// external discovery or Iroh link helper participates in the transfer.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/net/p2p/node.dart';
import 'package:ghost_messaging/net/p2p/node_ffi.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/file_seal.dart';

import '../support/direct_world.dart';
import '../support/space_store.dart' show ChangedRoster;

Future<void> _until(bool Function() ready, String reason) async {
  for (var turn = 0; !ready() && turn < 6000; turn++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(ready(), isTrue, reason: reason);
}

void main() {
  final skip = IrohNode.available ? false : 'Set GHOST_P2P_LIB to the native Direct library.';
  test('a signed pair transfers the original sealed Files chunks over two native Iroh nodes', () async {
    final root = await Directory.systemTemp.createTemp('uplink-iroh-files-');
    addTearDown(() => root.delete(recursive: true));
    final world = World();
    final account = world.account('paired');
    final ipv4 = RegExp(r'^\d+\.\d+\.\d+\.\d+:\d+$');
    Future<CoreInstall> start() async {
      final node = IrohNode.make()!;
      addTearDown(node.dispose);
      final device = CoreInstall(world, account, node: node);
      await device.start();
      addTearDown(device.stop);
      await device.direct.up();
      expect(device.direct.helpers, isEmpty);
      await _until(() => node.whereabouts.value?.addresses.any(ipv4.hasMatch) ?? false, 'native node address');
      expect(node.whereabouts.value!.helper, isNull);
      await world.settle();
      return device;
    }

    final source = await start(), reader = await start();
    final a = source.direct, b = reader.direct;
    expect(a.nodeId, isNot(b.nodeId));
    await _until(() => a.ownDevices == 1 && b.ownDevices == 1, 'the account cards must arrive before dialing');
    final channel = VoiceChannel.make('Private', owner: NetCrypto.hex(account.keys.public), kind: SpaceKind.files);
    const chunk = 256 << 10;
    final bytes = Uint8List.fromList(List.generate(3 * chunk + 137, (i) => (i * 17 + i ~/ 8192) & 255));
    final file = SpaceFile(
      id: NetCrypto.hex(NetCrypto.randomBytes(16)), name: 'sample.bin', mime: 'application/octet-stream',
      size: bytes.length, sha: NetCrypto.hex(NetCrypto.sha256(bytes)), chunk: chunk,
      key: NetCrypto.randomBytes(32), prefix: NetCrypto.randomBytes(8), by: account.id, byName: 'Owner', at: world.clock.ms,
    );
    FilesStore local(CoreInstall device, String name) {
      final store = FilesStore.forTest(
        base: null, signer: KeysSigner(account.keys), direct: device.direct, data: Directory('${root.path}/$name'),
      );
      addTearDown(store.clear);
      store.put(channel, [file]);
      return store;
    }
    final from = local(source, 'source'), to = local(reader, 'reader');
    final original = File(from.cachedPath(file));
    await original.create(recursive: true);
    await original.writeAsBytes(bytes);
    await from.keepDirect(channel, file);
    await b.core.irohFilePeers(true);
    await _until(
      () => a.links.any((link) => link.account == account.id && link.node == b.nodeId) &&
          b.links.any((link) => link.account == account.id && link.node == a.nodeId),
      'both native nodes must have proved the same account',
    );
    expect(await b.files.permits(a.nodeId!), isTrue);
    expect(await a.files.permits(b.nodeId!), isTrue);
    await world.relayGone();
    expect(world.mesh.dials, isEmpty);

    // Fetch one range explicitly and compare the ciphertext to the exact
    // representation a Files relay stores, including its authentication tag.
    final line = (await b.files.open(a.nodeId!))!;
    expect(line.channel, P2pChannel.files);
    final request = core.irohFileAsk((room: FileSeal.filesRoom(channel.seed), blob: file.id, first: 0, count: 1))!;
    final frames = line.frames.toList();
    await line.add(request);
    final parts = await frames.timeout(const Duration(seconds: 15));
    await line.close();
    expect(parts, hasLength(5));
    expect(parts.every((part) => part.length <= core.irohFileLimits().frame), isTrue);
    final combined = BytesBuilder(copy: false);
    for (final part in parts) {
      combined.add(part);
    }
    final sealed = combined.takeBytes();
    final first = Uint8List.sublistView(bytes, 0, chunk);
    expect(sealed, await core.sealChunks(file: file.sealed, first: 0, plain: first));
    final opened = await core.openChunks(file: file.sealed, first: 0, sealed: sealed);
    expect(opened, first);

    // The app's normal queue must pick up at the next chunk, verify the
    // completed file, remove the partial and leave the provider's copy alone.
    final paths = core.filesCachePaths(root: '${root.path}/reader/cache', id: file.id, name: file.name);
    final partial = File(paths.part);
    await partial.create(recursive: true);
    await partial.writeAsBytes(opened!);
    expect(to.cached(file), isNull);
    final complete = await to.fetch(channel, file);
    expect(await File(complete).readAsBytes(), bytes);
    expect(await partial.exists(), isFalse);
    expect(to.transfers, isEmpty);
    await _until(() => b.node.pathTo(a.nodeId!)?.kind == P2pPathKind.direct, 'the local QUIC path must be direct');
    from.stopDirect(channel, file);
    expect(from.sharingDirect(channel, file), isFalse);
    expect(await original.readAsBytes(), bytes);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 3)));

  test('two named members transfer a Files item over native Iroh without becoming contacts', () async {
    final root = await Directory.systemTemp.createTemp('uplink-iroh-named-');
    addTearDown(() => root.delete(recursive: true));
    final world = World();
    final owner = world.account('owner'), member = world.account('member');
    final signer = KeysSigner(owner.keys);
    final channel = VoiceChannel.make('Members', owner: NetCrypto.hex(signer.publicKey), kind: SpaceKind.files);
    final roster = await Roster.first(channel.owner, kind: SpaceKind.files)
        .next(assigned: {member.id: Role.member}).signedBy(owner.id, signer.publicKey, signer.sign);
    final bytes = NetCrypto.randomBytes(224 * 1024 + 11);
    final file = SpaceFile(
      id: NetCrypto.hex(NetCrypto.randomBytes(16)), name: 'members.bin', mime: 'application/octet-stream',
      size: bytes.length, sha: NetCrypto.hex(NetCrypto.sha256(bytes)), chunk: 128 << 10,
      key: NetCrypto.randomBytes(32), prefix: NetCrypto.randomBytes(8), by: owner.id, byName: 'Owner', at: world.clock.ms,
    );

    Future<(CoreInstall, FilesStore)> start(Account who) async {
      final node = IrohNode.make()!;
      addTearDown(node.dispose);
      final device = CoreInstall(world, who, node: node);
      await device.start();
      addTearDown(device.stop);
      await device.direct.up();
      expect(device.direct.helpers, isEmpty);
      final ipv4 = RegExp(r'^\d+\.\d+\.\d+\.\d+:\d+$');
      await _until(() => node.whereabouts.value?.addresses.any(ipv4.hasMatch) ?? false, 'native node address');
      await world.settle();
      expect(device.direct.links, isEmpty);
      expect(device.hub.takesRoomOne, isTrue);
      final store = FilesStore.forTest(
        base: null, signer: KeysSigner(who.keys), direct: device.direct, data: Directory('${root.path}/${who.name}'),
        route: HubVoiceRoute(device.hub), roster: (_) => roster,
      );
      addTearDown(store.clear);
      store.put(channel, [file]);
      return (device, store);
    }

    final (source, from) = await start(owner);
    final (reader, to) = await start(member);
    final original = File(from.cachedPath(file));
    await original.create(recursive: true);
    await original.writeAsBytes(bytes);
    expect(from.canKeepForMembers(channel, file), isTrue);
    expect(to.canFetchFromMembers(channel, file), isTrue);
    await from.keepDirect(channel, file, includeMembers: true);
    expect(from.sharingWithMembers(channel, file), isTrue);
    await expectLater(to.fetch(channel, file), throwsA(isA<FilesError>()));
    final complete = await to.fetchFromMembers(channel, file);
    expect(await File(complete).readAsBytes(), bytes);
    expect(to.transfers, isEmpty);
    expect(world.mesh.dials, isEmpty);
    for (final device in [source, reader]) {
      expect(device.direct.friendsDevices, 0);
      expect(device.direct.ownDevices, 0);
      expect(device.direct.links, isEmpty);
    }
    from.stopDirect(channel, file);
    expect(from.sharingWithMembers(channel, file), isFalse);
    expect(await original.readAsBytes(), bytes);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 3)));
}
