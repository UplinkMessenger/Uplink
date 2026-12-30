/// A chain with the contract of paid circles on it (UplinkMessenger/contracts src/CirclePass.sol), as far as the app asks
/// it: who paid until when, what lies there for posts, and what each circle asks. A transaction that is sent to it is read
/// out of its bytes, and does what the contract would.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/circles/paid_circle.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:ghost_relay/eip712.dart' show Eip712;
import 'package:ghost_relay/keccak.dart';
import 'package:uplink_core/uplink_core.dart' show WebSaid, moneyContracts;
import 'package:uplink_crypto/account_crypto.dart';

import 'wallet_harness.dart';

/// One call of a contract: its name, to whom, and its words, each as a number.
typedef PassCall = ({String name, String to, List<BigInt> words});

class PassChain extends FakeChain {
  PassChain({required this.now});

  /// The time, in seconds.
  final int Function() now;

  static const _calls = [
    'approve(address,uint256)', 'setTerms(bytes32,address,uint256,uint32,uint256)', 'buy(address,bytes32,bytes32,uint256,uint32,uint256)', //
    'deposit(address,bytes32,bytes32,uint256)', 'leave(address,bytes32,bytes32)', 'withdraw(address,bytes32,bytes32)', //
    'collect(address,bytes32,bytes32,address,uint256,bytes32,bytes)', 'termsOf(address,bytes32)', 'accessUntil(address,bytes32,bytes32)', //
    'accountOf(address,bytes32,bytes32,address)',
  ];
  static final _named = {for (final it in _calls) Eip712.hex0x(keccak256(utf8.encode(it)).sublist(0, 4)): it.split('(').first};

  /// Until when they paid whom nothing else is said of, in seconds.
  int otherwise = 0;
  final _until = <BigInt, BigInt>{};
  final _accounts = <(BigInt, BigInt), List<BigInt>>{};
  final _terms = <BigInt, List<BigInt>>{};

  /// How often it was asked anything, answered or not.
  int tried = 0;

  /// What was read, and what was sent.
  final read = <PassCall>[], sent = <PassCall>[];
  List<String> get sentNames => [for (final it in sent) it.name];

  /// What is sent stays with it, and isn't done yet.
  bool slow = false;

  /// It doesn't say what anyone holds.
  bool quiet = false;

  /// Every answer waits for this.
  Completer<void>? holds;

  static BigInt address(String it) => BigInt.parse(it.substring(2), radix: 16);

  /// [id], as the contract knows them in the circle that asks [pay].
  static BigInt member(CirclePay pay, String id) => _number(keccak256([...Eip712.unhex(pay.tag), ...utf8.encode(id)]));
  static BigInt _number(Iterable<int> bytes) => bytes.fold(BigInt.zero, (all, it) => (all << 8) | BigInt.from(it));

  /// The circle asks this there, and in the circle's record where nothing else is given.
  void asks(CirclePay pay, {BigInt? postPrice}) => _terms[address(pay.tag)] = [address(pay.owner), pay.price, BigInt.from(pay.periodDays), postPrice ?? pay.postPrice];

  /// Until when [id] paid, in seconds: 0 where they never did, and -1 where it is for good.
  void paid(CirclePay pay, String id, int until) => _until[member(pay, id)] = _seconds(until);
  static BigInt _seconds(int until) => until < 0 ? (BigInt.one << 64) - BigInt.one : BigInt.from(until);

  /// What [id] put in for posts from [wallet].
  void putIn(CirclePay pay, String id, String wallet, BigInt deposited, {BigInt? collected, int leavingAt = 0, int epoch = 1}) =>
      _accounts[(member(pay, id), address(wallet))] = [deposited, collected ?? BigInt.zero, BigInt.from(leavingAt), BigInt.from(epoch)];

  @override
  Future<WebSaid> post(Uri url, String body) async {
    final j = jsonDecode(body) as Map, params = j['params'] as List;
    tried++;
    await holds?.future;
    if (down) return super.post(url, body);
    WebSaid say(Object? result) => chainSaid({'jsonrpc': '2.0', 'id': j['id'], 'result': result});
    switch (j['method']) {
      case 'eth_call':
        final asked = _callOf((params[0] as Map)['to'] as String, Eip712.unhex((params[0] as Map)['data'] as String));
        if (asked == null && quiet) return say(null);
        if (asked == null) break;
        read.add(asked);
        final words = asked.words, none = List.filled(4, BigInt.zero);
        return say(_words(switch (asked.name) {
          'termsOf' => _terms[words[1]] ?? none,
          'accessUntil' => [_until[words[2]] ?? _seconds(otherwise)],
          _ => _accounts[(words[2], words[3])] ?? none,
        }));
      case 'eth_sendRawTransaction':
        final answer = await super.post(url, body);
        final [_, _, _, _, _, to as List<int>, _, data as List<int>, ...] = _item(Eip712.unhex(raw.values.last), 1).$1 as List;
        final call = _callOf(Eip712.hex0x(to), data)!;
        sent.add(call);
        put(raw.keys.last, to: call.to, value: BigInt.zero, block: slow ? null : head - 10);
        if (!slow) _do(call);
        return answer;
    }
    return super.post(url, body);
  }

  String _words(List<BigInt> all) => Eip712.hex0x([for (final it in all) ...Eip712.uintWord(it)]);

  PassCall? _callOf(String to, List<int> data) {
    final name = data.length < 4 ? null : _named[Eip712.hex0x(data.sublist(0, 4))];
    if (name == null) return null;
    return (name: name, to: to.toLowerCase(), words: [for (var at = 4; at < data.length; at += 32) _number(data.sublist(at, at + 32))]);
  }

  /// The one wallet that pays here.
  late BigInt payer;

  void _do(PassCall call) {
    final it = call.words;
    switch (call.name) {
      case 'setTerms':
        _terms[it[0]] = it.sublist(1);
      case 'buy':
        final had = _until[it[2]] ?? BigInt.zero, from = BigInt.from(now());
        _until[it[2]] = (had > from ? had : from) + it[3] * it[4] * BigInt.from(86400);
      case 'deposit':
        final had = _accounts[(it[2], payer)] ?? [BigInt.zero, BigInt.zero, BigInt.zero, BigInt.one];
        _accounts[(it[2], payer)] = [had[0] + it[3], had[1], BigInt.zero, had[3]];
      case 'leave':
        _accounts[(it[2], payer)]![2] = BigInt.from(now() + 7 * 86400);
      case 'withdraw':
        _accounts[(it[2], payer)] = [BigInt.zero, BigInt.zero, BigInt.zero, _accounts[(it[2], payer)]![3] + BigInt.one];
    }
  }
}

/// The built-in wallet that [number] makes, on [chain] and in [seat]. It may be missing for a while.
class PassWallet extends Wallet {
  PassWallet(AppCore seat, PassChain chain, int number)
    : super(seat: seat, config: testConfig, vault: MemoryVault(), post: chain.post, words: () async => AccountCrypto.wordsOf(List.filled(16, number)));
  bool connected = true;

  @override
  OwnWallet? get own => connected ? super.own : null;
  @override
  bool get usingOwn => connected && super.usingOwn;
}

/// A receipt by which [wallet] says that the posts of [id] in the circle that asks [pay] cost [total] so far.
Map<String, Object> receiptOf(CirclePay pay, String id, OwnWallet wallet, BigInt total, {String? post, int epoch = 1}) {
  // Only the historical contract readback omits a post. New receipts commit to the exact post on chain 143.
  final binding = post == null ? null : keccak256(utf8.encode('uplink-post v1\n$post'));
  final domain = Eip712.domainSeparator(
    name: 'Uplink Circle Pass',
    version: binding == null ? '1' : '2',
    chainId: binding == null ? 10143 : OwnChain.chain.id,
    verifyingContract: binding == null ? '0x0756914Af1A02F5bfaC391eAEDeCE4d1C57EFF05' : passContract,
  );
  final said = keccak256([
    ...Eip712.typeHash('Spend(address circleOwner,bytes32 tag,bytes32 member,uint32 epoch,uint256 total${binding == null ? '' : ',bytes32 post'})'),
    for (final it in [PassChain.address(pay.owner), PassChain.address(pay.tag), PassChain.member(pay, id), BigInt.from(epoch), total]) ...Eip712.uintWord(it),
    if (binding != null) ...binding,
  ]);
  final signature = wallet.sign(Uint8List.fromList(Eip712.digest(domain, said)));
  return {'n': '$total', 'e': epoch, 'w': wallet.address, 's': Eip712.hex0x(signature), if (binding != null) 'p': Eip712.hex0x(binding)};
}

/// What begins at [at] in RLP, which transactions are written in: bytes or a list of such, and where it ends.
(Object, int) _item(List<int> all, int at) {
  final first = all[at];
  if (first < 0x80) return ([first], at + 1);
  final isList = first >= 0xc0;
  var size = first - (isList ? 0xc0 : 0x80), from = at + 1;
  if (size > 55) {
    final digits = size - 55;
    size = all.sublist(from, from += digits).fold(0, (n, it) => n << 8 | it);
  }
  if (!isList) return (all.sublist(from, from + size), from + size);
  final items = <Object>[], end = from + size;
  while (from < end) {
    final (one, next) = _item(all, from);
    items.add(one);
    from = next;
  }
  return (items, end);
}

/// The contract of paid circles, and Stardust's.
final passContract = moneyContracts().passes.toLowerCase(), stardustContract = WalletAsset.stardust.contract!.toLowerCase();
