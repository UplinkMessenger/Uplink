// Inputs for the ABI adapter, the browser and the local tunnel only.
// No sockets, key stores, signing, real services or native node are involved.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/net/p2p/node.dart';
import 'package:ghost_messaging/net/p2p/node_ffi_io.dart';
import 'package:ghost_messaging/vpn/tunnel.dart';
import 'package:ghost_messaging/standalone/store.dart' show StoreLost;
import 'package:ghost_messaging/web/browser.dart';
import 'package:ghost_messaging/web/store.dart';
import 'package:uplink_core/uplink_core.dart' as core;

void main() {
  group('node bridge', () {
    test('release excludes local library overrides and a start answers in order', () {
      expect(IrohNode.libraryPlaces(release: true, os: 'macos', program: '/bin/MacOS/Uplink', current: '/tmp', named: 'local'), ['/bin/Frameworks/libghost_p2p.dylib']);
      final start = core.nodeStart((
        secret: Uint8List(32),
        helpers: const [],
        only: false,
        problem: null,
        gone: false,
        wanted: false,
        up: false,
        starting: false,
        waiting: false,
        configured: false,
        same: false,
        last: false,
      ));
      expect(start.action, core.NodeStartAction.begin);
      expect(start.command, [1, 0, ...Uint8List(32), 0]);
      final stale = core.nodeAnswer(kind: core.NodeEventKind.up, pending: 2, firstStart: true, wanted: true, same: true);
      expect(stale.pop, isTrue);
      expect(stale.publish, isFalse);
      expect(core.nodeEvent(Uint8List.fromList([1, ...Uint8List(32)]), false)!.node, '0' * 64);
    });

    test('a hint and permissions round-trip through the generated records', () {
      final hint = Whereabouts.fromJson({
        'r': 'https://test.invalid',
        'a': ['127.0.0.1:1', 1, 'x' * 65],
        't': 42.5,
      });
      expect(hint?.toJson(), {
        'r': 'https://test.invalid',
        'a': ['127.0.0.1:1'],
        't': 42,
      });
      expect(Whereabouts.fromJson({'r': 'http://test.invalid'}), isNull);
      final node = '01' * 32;
      final access = core.nodeChange(
        access: (grants: const [], publicChannels: Uint8List(0)),
        change: core.NodeChange.allow,
        node: node,
        channels: [255, 0, 1, -1],
        lines: [(id: 2, node: node, channel: 3, incoming: true)],
      )!;
      expect(access.close, [2]);
      expect(core.nodeRestore(access.access).single, access.command);
      expect(core.nodePermits(access: access.access, node: node, channel: 1, up: true), isTrue);
      expect(core.nodePermits(access: access.access, node: node, channel: 3, up: true), isFalse);
    });

    test('the old browser records retain their keys, plain state is resealed, and a missing identity is reported', () async {
      final memory = MemoryBrowserProfile().store;
      final store = WebStandaloneStore(memory);
      memory.plain[WebStandaloneStore.stateName] = '{}';
      expect(await store.readState(), '{}');
      expect(memory.sealed, contains(WebStandaloneStore.stateName));
      await expectLater(store.readIdentity(), throwsA(isA<StoreLost>()));
      await store.writeIdentity('identity');
      expect(await store.readIdentity(), 'identity');
      await store.writeBlock('heads', Uint8List.fromList([4, 5]));
      expect((await store.readBlocks(old: false))['heads'], [4, 5]);
      expect(memory.sealed, contains('chats:heads'));
      expect(WebStandaloneStore.secretName('a'), 'secret:a');
      store.close();
    });

    test('a block named for an account or a space leaves neither in the names of the browser\'s records', () async {
      final memory = MemoryBrowserProfile().store;
      const space = 'space/5f1c2a/heads', mine = 'assistant/0xabc/claude/rows-0';
      await WebStandaloneStore(memory).writeBlock(space, Uint8List.fromList([1, 2]));
      await WebStandaloneStore(memory).writeBlock(mine, Uint8List.fromList([3]));
      await WebStandaloneStore(memory).writeBlock('heads', Uint8List.fromList([4]));
      expect(memory.sealed.keys.where((k) => k.contains('5f1c2a') || k.contains('0xabc') || k.contains('/')), isEmpty);
      expect(await WebStandaloneStore(memory).readBlocks(old: false), {space: [1, 2], mine: [3], 'heads': [4]});
      await WebStandaloneStore(memory).writeBlock(space, Uint8List.fromList([5]));
      await WebStandaloneStore(memory).writeBlock(mine, null);
      expect(await WebStandaloneStore(memory).readBlocks(old: false), {space: [5], 'heads': [4]});
      expect(memory.sealed.keys.where((k) => k.startsWith('chats:')), hasLength(2));
    });

    test('blocks kept by their own names are moved, and those whose key is gone are found again', () async {
      final memory = MemoryBrowserProfile().store;
      const space = 'space/5f1c2a/heads', other = 'space/77/heads';
      await memory.writeBytes('chats:$space', Uint8List.fromList([1]));
      await memory.writeBytes('chats:$other', Uint8List.fromList([2]));
      await WebStandaloneStore(memory).writeBlock(other, Uint8List.fromList([3]));
      expect(await WebStandaloneStore(memory).readBlocks(old: false), {space: [1], other: [3]});
      expect(memory.sealed.keys.where((k) => k.contains('/')), isEmpty);
      await memory.delete(WebStandaloneStore.namesName);
      expect(await WebStandaloneStore(memory).readBlocks(old: false), {space: [1], other: [3]});
      expect(await WebStandaloneStore(memory).readBlocks(old: false), {space: [1], other: [3]});
      expect(memory.sealed.keys.where((k) => k.startsWith('chats:')), hasLength(2));
    });

    test('browser and tunnel state names stay distinct', () {
      expect(browserNameOf('EdgA/ Android Chrome/ Safari/'), 'Browser · Edge · Android');
      expect(VpnTunnelState.of('connecting'), VpnTunnelState.connecting);
      expect(VpnTunnelState.of('on'), VpnTunnelState.on);
      expect(VpnTunnelState.of('error'), VpnTunnelState.error);
      expect(VpnTunnelState.of(2), VpnTunnelState.off);
      expect(core.vpnPortError(65536), core.VpnPortError.other);
      expect(core.vpnPortError(123), isNull);
    });
  });
}
