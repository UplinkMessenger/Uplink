/// Usernames as records on Monad (native/core/src/money/names.rs): the contract keeps a name's hash and the identity key
/// that holds it, and only that key can change it. The relay sends what the key signed, and pays.
///
/// A name goes there once it was held for a week, signed in the background (me.dart). Where the relay and the chain
/// disagree, the chain is right: its key is the one that is written to. So it is read straight from the chain's own server
/// and never through the relay, which could make the two agree. A name is said by its hash, in hex.
library;

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_core.dart';
import '../wallet/chains.dart';

abstract final class NameChain {
  /// No test asks a chain, but those that say so.
  @visibleForTesting
  static bool isOn = false;

  static String? get contract => isOn ? core.moneyContracts().names : null;
  static WalletChain get chain => OwnChain.chain;

  /// The contract's page on the chain's explorer, where the events of every name are.
  static String? explorerPage() => switch (contract) { final it? => chain.addressPage(it), _ => null };

  static final _proofs = <String, NameProof?>{};

  /// What was found of [name] before, without asking.
  static NameProof? provenNow(String name) => _proofs[name];
  @visibleForTesting
  static void forgetProofs() => _proofs.clear();

  /// Who holds [name], with the transaction by which they claimed it where that can be found; null where nobody does.
  /// Throws where the chain couldn't be read.
  static Future<NameProof?> proof(String name) async {
    final (:holder, :claim) = await AppCore.use((it) => it.money<({core.NameHolder? holder, String? claim})>((it, number) => it.nameProve(number, name)));
    return _proofs[name] = holder == null ? null : NameProof(holder, claim);
  }

  /// What the chain says of the identity [id]: the name it holds there, and the nonce its next claim signs, for which the
  /// relay's word is never taken. Throws where the chain couldn't be read.
  static Future<({String? name, int nonce})> holding(String id) => AppCore.use((it) => it.money((it, number) => it.nameAskHolding(number, id)));

  /// How the relay's answer for [name] stands beside the chain's. [moved]: the statement by which whoever it names went
  /// on under this key, where there is one.
  static Future<NameOnChain> compare(String name, {required String id, required Uint8List key, String? moved}) =>
      AppCore.use((it) => it.money((it, number) => it.nameCompare(number: number, name: name, id: id, key: key, moved: moved)));
}

typedef NameOnChain = ({core.NameStands stands, core.NameHolder? holder});

/// A name's holder on the chain, and the transaction that claimed it.
class NameProof {
  const NameProof(this.holder, this.tx);
  final core.NameHolder holder;
  final String? tx;

  /// Where a press goes: the claim's own page on the explorer, else the contract's.
  String? get page => switch (tx) { final it? => NameChain.chain.txPage(it), _ => NameChain.explorerPage() };
}
