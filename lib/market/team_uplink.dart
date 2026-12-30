import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:ghost_relay/market_team_protocol.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_core/uplink_core.dart' show Turns;

import '../app_core.dart';
import '../net/hub_carrier.dart' show NetSigner;
import '../plugins/pack/review.dart';
import '../wallet/wallet.dart';

/// The Team Uplink registry on Monad mainnet. Only the contract address
/// leaves the device. No wallet address or membership result is persisted.
class TeamRoster extends ChangeNotifier {
  TeamRoster({Future<String> Function()? read, Stopwatch? age}) : _read = read ?? _direct, _age = age ?? Stopwatch();
  final Future<String> Function() _read;
  static Future<String> _direct() =>
      AppCore.use((seat) => seat.money((it, number) => it.chainRead(number: number, contract: TeamProtocol.contract, data: TeamProtocol.call)));

  List<String> _admins = const [];
  final Stopwatch _age;
  Future<void>? _reading;

  core.MarketAdmin _plan(bool force) => core.marketTeamPlan(_age.isRunning ? _age.elapsedMilliseconds : null, force);
  /// Null until a current answer is available. A team may also be empty.
  List<String>? get current => _plan(false).visible ? _admins : null;
  List<String> get admins => current ?? const [];

  /// What [ask] asked, until it ends.
  Future<void>? _early;

  /// Asks before anything needs the answer, when the network may not be up yet. Who needs it before it has come waits
  /// for this and, where it comes to nothing, asks anew ([refresh]): joined as any other is, its end was their answer
  /// too, and a plugin withdrawn by a wallet ran, or one approved by a wallet didn't (test/voice/perf_audit6_start2_test.dart).
  void ask() => _early ??= refresh().whenComplete(() => _early = null);

  Future<void> refresh({bool force = false}) {
    if (_early case final early?) return early.then((_) => refresh());
    if (!_plan(force).refresh) return Future.value();
    return _reading ??= _refresh().whenComplete(() => _reading = null);
  }

  Future<void> _refresh() async {
    try {
      final answer = core.packTeam(await _read().timeout(Duration(seconds: _plan(false).wait))) ?? (throw const FormatException());
      _admins = List.unmodifiable(answer);
      _age
        ..reset()
        ..start();
    } catch (_) {
      _admins = const [];
      _age.stop();
    }
    notifyListeners();
  }
}

/// The active account used by Wallet.signMessage, including a connected wallet.
String? reviewWallet() {
  final wallet = Wallet.instance;
  final chain = wallet.chains.firstOrNull;
  if (chain == null || chain.id != TeamProtocol.chain) return null;
  return wallet.addressOn(chain)?.toLowerCase();
}

/// One visit to Admin. The wallet grants this particular hub key queue access,
/// then signs each publication or withdrawal separately, including its hash.
class TeamReviewer {
  TeamReviewer(this.address, this.roster, {String? Function()? current, Future<String> Function(String)? sign})
    : _current = current ?? reviewWallet,
      _sign = sign ?? _walletSign;

  final String address;
  final TeamRoster roster;
  final String? Function() _current;
  final Future<String> Function(String) _sign;
  static Future<String> _walletSign(String words) async {
    final signed = await Wallet.instance.signMessage(words);
    if (signed.chain.id != TeamProtocol.chain) throw const WalletError('Check your Team Uplink wallet and reopen Admin.');
    return signed.signature;
  }

  core.MarketAccess _access(String key, DateTime now) => core.marketAccess((
    address: address, wallet: _current(), admins: roster.admins, device: _device, key: key,
    issued: _issued?.millisecondsSinceEpoch, now: now.millisecondsSinceEpoch, lifetime: TeamProtocol.lifetime.inMilliseconds,
  ));
  bool get active => _access(_device ?? '', DateTime.now()).active;

  Future<String> _signed(String words) async {
    if (!active) throw const WalletError('Check your Team Uplink wallet and reopen Admin.');
    final signature = (await _sign(words)).toLowerCase();
    if (!active || !walletSigned(address, words, signature)) throw const WalletError('The signature did not match this wallet.');
    return signature;
  }

  String? _proof, _device;
  DateTime? _issued;
  Future<String>? _pending;
  Future<String> proof(NetSigner signer, DateTime now) async {
    final key = base64Encode(signer.publicKey);
    if (_access(key, now).changed) throw const WalletError('Your identity changed. Reopen Admin.');
    _device = key;
    await roster.refresh();
    if (!active) throw const WalletError('Could not confirm Team Uplink membership.');
    if (_proof != null && !_access(key, now).renew) return _proof!;
    return _pending ??= _delegate(key, now).whenComplete(() => _pending = null);
  }

  Future<String> _delegate(String key, DateTime now) async {
    final at = now.millisecondsSinceEpoch;
    final sig = await _signed(core.packVisit(key, at));
    _issued = now;
    return _proof = '$at.$sig';
  }

  Future<PackApproval> approve(String id, String version, String sha) async {
    await roster.refresh(force: true);
    final sig = await _signed(core.packApprove(id: id, version: version, sha256: sha));
    return PackApproval(v: 2, plugin: id, version: version, sha256: sha, key: address, sig: sig, at: DateTime.now().millisecondsSinceEpoch);
  }

  Future<PackRevocation> revoke(String id, String sha, String why) async {
    await roster.refresh(force: true);
    final at = DateTime.now().millisecondsSinceEpoch;
    final sig = await _signed(core.packRevoke(id: id, sha256: sha, at: at, why: why));
    return PackRevocation(v: 2, plugin: id, sha256: sha, key: address, sig: sig, at: at, why: why);
  }
}
