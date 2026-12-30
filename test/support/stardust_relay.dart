import 'dart:convert';
import 'dart:typed_data';

import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/stardust/stardust_bridge_api.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:ghost_relay/eip712.dart';
import 'package:ghost_relay/keccak.dart';
import 'package:ghost_relay/secp256k1.dart';
import 'package:ghost_relay/stardust_v2.dart' show StardustV2Typed;
import 'package:uplink_crypto/signer.dart';

import 'wallet_harness.dart';

/// A relay that keeps Stardust and is asked for nothing.
final noStardustRelay = StardustBridgeApi(hubUrl: 'wss://relay.test/hub', signer: null, transport: (_, _, _, _, {most = 0}) => throw StateError('offline'));

/// Who asks a relay, where only the name matters.
class NamedSigner implements NetSigner {
  const NamedSigner(this.id);
  @override
  final String id;
  @override
  Uint8List get publicKey => Uint8List(33)..[0] = 2;
  @override
  Future<Uint8List> sign(List<int> message) async => Uint8List(64);
}

/// What a relay asks an account's wallet to sign: so much, to someone, or for something.
typedef StardustAsked = ({String? to, String? what, BigInt amount, int nonce});

/// A relay's `/stardust`: it asks for signatures and checks them with a relay's own code (services/relay/lib), and pays
/// nothing out.
class StardustRelay {
  // The token this build knows: no other is signed for.
  static const token = '0x6Dea2DbD05C2d5d535C861dEcc7d3C13263f93FD';
  static const bridge = '0x211f5e951216646Ff25Ab48e36A873085b2863EE', treasury = '0x2B5AD5c4795c026514f8317c7a215E218DcCD6cF';

  /// The wallet that is linked to the account: what "test test … junk" makes.
  static const holder = '0x70997970C51812dc3A010C7d01b50e0d17dc79C8';

  final asked = <({String path, Map<String, dynamic> body})>[];
  bool hasV2 = true;
  String? wallet = holder.toLowerCase();
  bool refusesLink = false;

  /// What a spend is refused with, once each, and what its signature is.
  final refuse = <String>[], refuseSign = <String>[];

  /// What it gets wrong in what it asks a signature for: another price, another wallet, another chain, another thing.
  int? price;
  String? from;
  int chain = 143;
  String? thing;

  /// The wallet of the friend, where they have one.
  String? friendWallet;

  /// The wallet that holds tips and paid first messages, where there is one, and where one is really sent, if elsewhere.
  String? hold = '0x6813Eb9362372EEF6200f3b1dbC3f819671cBA69', holdTo;

  /// What is said of a spend that was signed, each time it is asked about; the last again from then on.
  List<String> states = ['done'];
  void Function(String ask)? onSigned;
  final signed = <StardustAsked>[];
  final _asks = <String, ({StardustAsked asked, List<int> hash})>{};
  int _count = 0;

  /// The tips that were paid.
  final _tips = <String, Map<String, Object>>{};
  int tipsAsked = 0;
  void paid(String id, {required String from, required String to, required int n, required String of}) => _tips[id] = {'from': from, 'to': to, 'n': n, 'm': of};

  /// What it holds of someone's for their first message, and what this account asks for one.
  ({String id, String from, String to, int n, String state})? firstMessage;
  int firstMessagePrice = 0;

  /// Holds its answers back until this is done.
  Future<void>? after;

  /// As [me] asks it.
  StardustBridgeApi api([NetSigner? me = const NamedSigner('u1234')]) => StardustBridgeApi(hubUrl: 'wss://satellite.im/hub', signer: me, transport: _answer);

  Future<({int status, Map<String, String> headers, Uint8List body})> _answer(String method, Uri url, Map<String, String> headers, List<int> body, {required int most}) async {
    await after;
    final said = method == 'GET' ? _read(url) : _do(url, jsonDecode(utf8.decode(body)) as Map<String, dynamic>);
    return (status: said['ok'] == false ? 409 : 200, headers: const <String, String>{}, body: utf8.encode(jsonEncode(said)));
  }

  static Map<String, Object?> _no(String why) => {'ok': false, 'error': why};

  Map<String, Object?> _read(Uri url) {
    if (url.path.contains('dm-price')) return {'ok': true, 'n': firstMessagePrice};
    if (!url.path.endsWith('/tips')) return {'on': true, 'chain': 143, 'signer': treasury, 'v2': ?_terms};
    tipsAsked++;
    return {'ok': true, 'byId': {for (final id in (url.queryParameters['id'] ?? '').split(',')) id: ?_tips[id]}};
  }

  Map<String, Object?>? get _terms => !hasV2 ? null : {
    'chain': 143, 'token': token, 'bridge': bridge, 'spender': treasury, 'deep': 1,
    if (hold case final hold?) 'hold': {'wallet': hold, 'treasury': treasury, 'feeBps': 500, 'refundDays': 7, 'tip': [1, 1000], 'dm': [5, 1000]},
  };

  Map<String, Object?> _do(Uri url, Map<String, dynamic> body) {
    asked.add((path: url.path, body: body));
    switch (url.pathSegments.last) {
      case 'launch':
        if (body['claim'] != false) return _no('bad_request');
        return {'ok': true, 'amount': 5000, 'days': 90, 'state': wallet == null ? 'wallet' : 'eligible'};
      case 'wallet':
        if (refusesLink) return _no('bad_wallet');
        wallet = (body['address'] as String).toLowerCase();
        return {'ok': true, 'wallet': wallet, 'ready': 0, 'moved': 300};
      case 'spend':
        return refuse.isEmpty ? _ask(body) : _no(refuse.removeAt(0));
      case 'sign':
        if (refuseSign.isNotEmpty) return _no(refuseSign.removeAt(0));
        final name = body['ask'] as String, ask = _asks[name]!;
        if (Secp256k1.signerOfDigest(ask.hash, Eip712.unhex(body['sig'] as String)) != wallet) return _no('bad_wallet');
        signed.add(ask.asked);
        onSigned?.call(name);
        return {'ok': true, 'state': 'sent', 'tx': '0x${'ab' * 32}'};
      case 'spent':
        return {'ok': true, 'state': states.length > 1 ? states.removeAt(0) : states.single, 'tx': '0x${'ab' * 32}', 'kind': 'shop'};
      case 'dm-price':
        return {'ok': true, 'n': firstMessagePrice = body['n'] as int};
      case 'dm' when firstMessage != null:
        final it = firstMessage!;
        return {'ok': true, 'id': it.id, 'from': it.from, 'to': it.to, 'n': it.n, 'state': it.state, 'until': 0};
    }
    return _no('not_found');
  }

  Map<String, Object?> _ask(Map<String, dynamic> body) {
    final kind = body['kind'] as String, isHeld = kind == 'tip' || kind == 'dm';
    final n = price ?? switch (kind) { 'shop' => 5000, 'vpn' => (body['gb'] as int) * 10, _ => body['n'] as int };
    final to = isHeld ? holdTo ?? hold : (kind == 'send' ? friendWallet : null);
    final what = to != null ? null : thing ?? '$kind:${body[kind == 'shop' ? 'item' : 'id']}';
    final payer = from ?? readAddress(wallet!)!, amount = BigInt.from(n) * BigInt.from(10).pow(18), nonce = _count++, name = '$_count'.padLeft(32, '0');
    const deadline = 4102444800;
    _asks[name] = (
      asked: (to: to, what: what, amount: amount, nonce: nonce),
      hash: to != null
          ? StardustV2Typed.transferDigest(chain, token, from: payer, to: to, amount: amount, nonce: nonce, deadline: deadline)
          : StardustV2Typed.spendDigest(chain, token, from: payer, amount: amount, what: keccak256(utf8.encode(what!)), nonce: nonce, deadline: deadline),
    );
    final typed = {
      'domain': {'name': 'Stardust', 'version': '2', 'chainId': chain, 'verifyingContract': token},
      'primaryType': to != null ? 'Transfer' : 'Spend',
      'message': {'from': payer, 'to': ?to, 'amount': '$amount', if (what != null) 'what': Eip712.hex0x(keccak256(utf8.encode(what))), 'nonce': '$nonce', 'deadline': deadline},
    };
    return {'ok': true, 'ask': name, 'n': n, 'says': 'Shop', 'typed': typed};
  }
}

/// The Stardust of a device with no wallet, whose tips are paid at once.
class TipsPaid extends StardustV2 {
  TipsPaid(this._relay, {String me = _someone, AppCore? seat})
    : _me = me,
      super(
        api: _relay.api(NamedSigner(me)),
        wallet: Wallet(seat: seat ?? AppCore(), config: testConfig, vault: MemoryVault(), words: () async => null, write: (_, _) async => false),
      );
  final StardustRelay _relay;
  final String _me;
  static const _someone = 'd4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4';

  @override
  Future<StardustSpent> tip(String to, int n, String id, String m) async {
    _relay.paid(id, from: _me, to: to, n: n, of: m);
    return const StardustSpent(done: true);
  }
}
