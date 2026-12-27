/// Device operations requested by the network. Decisions and their timers belong to the running core.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as rust;
import 'package:uplink_crypto/stores.dart' show FsStore;

import 'net.dart';
import 'routes_kept.dart';
import 'p2p/node.dart';
import 'p2p/p2p.dart';
import 'pair_room.dart';

mixin DirectHost implements rust.Host {
  rust.Core get running;
  Net get network;
  DirectNode? localNode;
  @override
  void directSent(int number, bool passed) => localNode?.carrier.sent(number, passed);
  FsStore? ledgerFiles, routeFiles;
  final pairRooms = <int, PairRoom>{};
  Future<void> networkWrites = Future.value();

  @override
  void netWrite(List<rust.Kept> files) {
    final ledger = ledgerFiles, routes = routeFiles;
    networkWrites = networkWrites.then((_) async {
      for (final it in files) {
        final store = it.name == RoutesKept.name ? routes : ledger;
        try {
          await store?.write(it.name, it.value);
        } catch (_) {}
      }
    });
  }

  @override
  void networkApply() => network.applyRoutes().ignore();
  @override
  void pairResult(int number, String? link) => pairRooms[number]?.joined(link);
  @override
  void pairCame(int number) => pairRooms[number]?.came();

  @override
  Future<bool> directStart({required int generation, required Uint8List secret, required List<String> helpers, required bool helpersOnly}) async {
    final owner = localNode;
    if (owner == null) return false;
    final node = owner.node;
    owner.generation = generation;
    try {
      await node.start(P2pConfig(secret: secret, helpers: helpers, helpersOnly: helpersOnly));
      if (owner != localNode || generation != owner.generation) return false;
      owner.whereChanged();
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  void directStop() => localNode?.stopNode();
  @override
  void directNetwork() => localNode?.node.networkChanged();
  @override
  void directAllow(String node, bool allow) {
    if (allow) {
      localNode?.node.allow(node, const {P2pChannel.packets});
    } else {
      localNode?.node.disallow(node);
    }
  }

  @override
  Future<int> directDial({required int generation, required String node, String? hint, required int within}) async {
    final owner = localNode;
    if (owner == null || owner.generation != generation) return 0;
    try {
      final stream = await owner.node.open(
        node,
        P2pChannel.packets,
        hint: hint == null ? null : Whereabouts.fromJson(jsonDecode(hint)),
        timeout: Duration(milliseconds: within),
      );
      if (localNode != owner || owner.generation != generation) {
        await stream.close();
        return 0;
      }
      return owner.register(stream);
    } catch (_) {
      return 0;
    }
  }

  @override
  void directListen(int line) => localNode?.listenTo(line);
  @override
  Future<bool> directPut(int line, Uint8List frame) async {
    final stream = localNode?.streams[line];
    if (stream == null) return false;
    try {
      await stream.add(frame);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  void directClose(int line) => localNode?.closeLine(line);
}
