import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/vpn/vpn.dart' show vpnWalletWords;
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/money_host.dart' show Approve;
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:ghost_relay/eip712.dart' show Eip712;
import 'package:ghost_relay/eth_tx.dart' show Eip1559Tx;
import 'package:ghost_relay/keccak.dart';
import 'package:ghost_relay/secp256k1.dart';
import 'package:ghost_relay/vpn_lease.dart' as relay_lease;
import 'package:uplink_core/uplink_core.dart' show WebSaid;
import 'package:uplink_crypto/account_crypto.dart';
import 'package:uplink_crypto/crypto.dart';

import '../support/wallet_harness.dart';

/// The built-in wallet (lib/wallet/own_wallet.dart): its key from the account's words, its signatures as the VPN's
/// authority checks them, a transfer against a stand-in Monad with its bytes held to a relay's own code, and the
/// [Wallet] choosing it or a connected wallet.
///
/// The words are Hardhat's and Anvil's well-known test mnemonic, whose accounts every Ethereum developer has seen:
/// index 0 is 0xf39F…2266 and index 1 0x7099…79C8 (`cast wallet address --mnemonic "test … junk" --mnemonic-index 1`,
/// Foundry 1.10.1).
const _words = 'test test test test test test test test test test test junk';
const _index0 = '0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266';
const _index1 = '0x70997970C51812dc3A010C7d01b50e0d17dc79C8';
const _key1 = '59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d';
const _payee = '0x3535353535353535353535353535353535353535';

/// The call that moves [amount] of a token to [_payee], as ERC-20 has it.
String _transfer(int amount) => '0xa9059cbb${_payee.substring(2).padLeft(64, '0')}${amount.toRadixString(16).padLeft(64, '0')}';

/// A stand-in Monad: answers what the built-in wallet asks, and keeps what was sent.
class _Monad {
  static const nonce = 7, base = 50000000000, tip = 2000000000;
  BigInt held = BigInt.parse('5000000000000000000');
  BigInt tokens = BigInt.zero;
  final Set<String> code = {};
  final List<String> asked = [];
  final List<String> sent = [];
  String? refusal;

  /// What the built-in wallet sends for this, signed with a relay's code.
  String signed({required int gas, required String to, BigInt? value, String data = '0x'}) => Eip712.hex0x(
    Eip1559Tx(chainId: 10143, nonce: nonce, maxPriorityFee: BigInt.from(tip), maxFee: BigInt.from(base * 2 + tip), gas: gas, to: to, value: value, data: Eip712.unhex(data)).signed(NetCrypto.unhex(_key1)),
  );

  Future<WebSaid> post(Uri url, String body) async {
    final j = jsonDecode(body) as Map;
    final method = j['method'] as String, params = j['params'] as List;
    asked.add(method);
    Object? result;
    switch (method) {
      case 'eth_getTransactionCount':
        result = hexQuantity(BigInt.from(nonce));
      case 'eth_getBlockByNumber':
        result = {'baseFeePerGas': hexQuantity(BigInt.from(base))};
      case 'eth_maxPriorityFeePerGas':
        result = hexQuantity(BigInt.from(tip));
      case 'eth_getBalance':
        result = hexQuantity(held);
      case 'eth_call':
        result = hexQuantity(tokens);
      case 'eth_getCode':
        result = code.contains((params[0] as String).toLowerCase()) ? '0x6000' : '0x';
      case 'eth_estimateGas':
        result = hexQuantity(BigInt.from(50000));
      case 'eth_getTransactionByHash':
        result = null;
      case 'eth_sendRawTransaction':
        if (refusal case final reason?) return chainSaid({'jsonrpc': '2.0', 'id': 1, 'error': {'code': -32000, 'message': reason}});
        sent.add(params[0] as String);
        result = _hashOf(params[0] as String);
    }
    return chainSaid({'jsonrpc': '2.0', 'id': 1, 'result': result});
  }
}

String _hashOf(String sent) => Eip712.hex0x(keccak256(Eip712.unhex(sent)));
Uint8List _bytes(String hex) => NetCrypto.unhex(hex.substring(2));

void main() {
  final words = _words.split(' ');

  group('the key', () {
    test('m/44\'/60\'/0\'/0/1 of the account\'s words: the account\'s own key\'s sibling, as any wallet makes it', () {
      final seed = AccountCrypto.seedOf(words);
      expect(AccountCrypto.addressOf(AccountCrypto.publicOf(AccountCrypto.derive(seed, AccountCrypto.ethPath))), _index0);
      expect(NetCrypto.hex(AccountCrypto.derive(seed, OwnWallet.path)), _key1);
      expect(OwnWallet.fromWords(words)!.address, _index1);
      expect(OwnWallet.fromWords(['not', 'words']), isNull);
    });

    test('forgotten, it signs nothing', () {
      final own = OwnWallet.fromWords(words)!..forget();
      expect(() => own.sign(Uint8List(32)), throwsStateError);
    });
  });

  test('the VPN\'s words are signed as a relay checks them (services/relay/lib/vpn_authority.dart)', () {
    final own = OwnWallet.fromWords(words)!;
    final wallet = own.address.toLowerCase();
    final app = vpnWalletWords(wallet: wallet, node: 'nj', device: 'k' * 43 + '=', hubId: 'hub1', nonce: 'n1');
    expect(app, relay_lease.vpnWalletWords(wallet: wallet, node: 'nj', device: 'k' * 43 + '=', hubId: 'hub1', nonce: 'n1'));
    final sig = signedText(own, app);
    expect(sig, matches(RegExp(r'^0x[0-9a-f]{130}$')));
    expect(_bytes(sig)[64], anyOf(27, 28));
    expect(Secp256k1.signer(utf8.encode(app), _bytes(sig)), wallet);
    // Never the account's own signature: the account's key is another.
    expect(AccountCrypto.signer(utf8.encode(app), AccountCrypto.sign(AccountCrypto.derive(AccountCrypto.seedOf(words), AccountCrypto.ethPath), utf8.encode(app))), isNot(own.address));
  });

  group('the Wallet', () {
    late FakeWcRelay relay;
    late _Monad monad;
    final made = <Wallet>[];
    setUp(() {
      relay = FakeWcRelay();
      monad = _Monad();
    });
    tearDown(() async {
      for (final w in made) {
        await w.shut();
      }
      made.clear();
    });

    Wallet make({List<String>? kept}) {
      final w = Wallet(config: testConfig, vault: MemoryVault(), dial: relay.dial, open: (_) async => true, post: monad.post, write: (_, _) async => true, words: () async => kept);
      made.add(w);
      return w;
    }

    Matcher saying(String words, {bool unsure = false}) => throwsA(isA<WalletError>().having((e) => e.message, 'message', contains(words)).having((e) => e.unsure, 'unsure', unsure));

    test('Stardust\'s chain, set in one place: Monad\'s testnet for now, with the token deployed there', () {
      expect(OwnChain.chain, WalletChain.monadTestnet);
      expect(OwnChain.chain.id, 10143);
      expect(WalletAsset.stardust.contract, '0xaeeA20c8B730bE209a62D8D82375662ac8A1D7ab');
      expect(WalletAsset.stardust.chain, OwnChain.chain);
      expect(WalletAsset.builtIn, [WalletAsset.monTestnet, WalletAsset.stardust]);
      // Not asked of a connected wallet, but a card naming it is read.
      expect(WalletChain.all, isNot(contains(WalletChain.monadTestnet)));
      expect(WalletChain.of(10143), WalletChain.monadTestnet);
      expect(WalletAsset.ofId(WalletAsset.stardust.id), WalletAsset.stardust);
    });

    test('with the account\'s words and no wallet connected: the built-in wallet, on its chain alone, MON and Stardust', () async {
      final w = make(kept: words);
      await w.load();
      expect(w.usingOwn, isTrue);
      expect(w.ready, isTrue);
      expect(w.chains, [OwnChain.chain]);
      expect(w.addressOn(OwnChain.chain), _index1);
      for (final c in WalletChain.all) {
        if (c != OwnChain.chain) expect(w.addressOn(c), isNull, reason: c.name);
      }
      expect(w.assetsOn(OwnChain.chain), WalletAsset.builtIn);
      expect(w.assetsOn(OwnChain.chain), isNot(contains(WalletAsset.usdcMonad)));
      expect(w.shareable!.chains, [OwnChain.chain.id]);
      expect(await w.balance(OwnChain.chain), monad.held);
      final sig = await w.signMessage('hello uplink');
      expect((sig.chain, sig.address), (OwnChain.chain, _index1));
      // `cast wallet sign --private-key KEY1 "hello uplink"` (Foundry 1.10.1).
      expect(sig.signature, '0x2f096d93197ad01f4da6d132537b954ae950436be25aecf2be1b17fbd2aa828e5c6c4a180f19e306d458e7b68257a9393c7284357fcc7ba2aadc8bcf038cffbd1b');
    });

    test('no words (a browser, or no account): none, as before', () async {
      final w = make();
      await w.load();
      expect((w.own, w.usingOwn, w.ready, w.chains.length), (null, false, false, 0));
      await expectLater(w.signMessage('x'), throwsA(isA<WalletError>()));
    });

    test('a send goes only once approved, and the approval is shown to whom, how much and the fee', () async {
      final w = make(kept: words);
      final mon = WalletAsset.builtIn.first, value = BigInt.parse('1234567890000000000');
      Future<({String hash, bool written})> send(WalletAsset asset, BigInt value, {Approve? approve}) => w.send(asset: asset, to: _payee, value: value, address: '@maya', approve: approve);
      Future<bool> yes(OwnSendQuote _) async => true;
      await expectLater(send(mon, value), saying('Nothing was sent'));
      late OwnSendQuote shown;
      await expectLater(send(mon, value, approve: (q) async {
        shown = q;
        return false;
      }), saying('Nothing was sent'));
      expect((shown.to, shown.asset, shown.value), (_payee, mon, value));
      expect((shown.fee, shown.mostFee), (BigInt.from(21000) * BigInt.from(52000000000), BigInt.from(21000) * BigInt.from(102000000000)));
      expect(monad.sent, isEmpty);
      final hash = (await send(mon, value, approve: yes)).hash;
      expect(monad.sent, [monad.signed(gas: 21000, to: _payee, value: value)]);
      expect(hash, _hashOf(monad.sent.single));
      // Stardust: a call to its token, transfer(to, amount), carrying no MON.
      monad.tokens = BigInt.from(10);
      await send(WalletAsset.stardust, BigInt.from(3), approve: yes);
      expect(monad.sent.last, monad.signed(gas: 55000, to: WalletAsset.stardust.contract!, data: _transfer(3)));
      await expectLater(send(WalletAsset.stardust, BigInt.from(30), approve: yes), saying('doesn\'t hold'));
      // USDC is not the built-in wallet's.
      await expectLater(send(WalletAsset.usdcMonad, BigInt.one, approve: yes), saying('sends only MON and Stardust'));
      expect(monad.sent, hasLength(2));
    });

    test('too little MON for the amount and the fee: nothing is shown or signed', () async {
      monad.held = BigInt.from(1000);
      final w = make(kept: words);
      await expectLater(w.send(asset: WalletAsset.monTestnet, to: _payee, value: BigInt.one, address: '@maya', approve: (_) => throw StateError('shown')), saying('not enough'));
      expect(monad.sent, isEmpty);
    });

    test('to a contract: the gas is asked, with a tenth more', () async {
      monad.code.add(_payee);
      final w = make(kept: words);
      await w.send(asset: WalletAsset.monTestnet, to: _payee, value: BigInt.one, address: '@maya', approve: (_) async => true);
      expect(monad.sent, [monad.signed(gas: 55000, to: _payee, value: BigInt.one)]);
      expect(monad.asked, contains('eth_estimateGas'));
    });

    test('a definite refusal shows the reason from Monad', () async {
      monad.refusal = 'insufficient balance';
      final w = make(kept: words);
      await expectLater(w.send(asset: WalletAsset.monTestnet, to: _payee, value: BigInt.one, address: '@maya', approve: (_) async => true), saying('insufficient balance'));
      expect(monad.asked, contains('eth_getTransactionByHash'));
    });

    test('a transfer waiting for confirmation shows its hash', () async {
      monad.refusal = 'nonce too low';
      final w = make(kept: words);
      final hash = _hashOf(monad.signed(gas: 21000, to: _payee, value: BigInt.one));
      await expectLater(
        w.send(asset: WalletAsset.monTestnet, to: _payee, value: BigInt.one, address: '@maya', approve: (_) async => true),
        saying('Look up $hash on Monadscan before sending again.', unsure: true),
      );
      expect(monad.asked, contains('eth_getTransactionByHash'));
      expect(monad.asked.where((it) => it == 'eth_sendRawTransaction'), hasLength(1));
    });

    test('a connected wallet takes over, and the person can switch back to the built-in one', () async {
      final w = make(kept: words);
      final theirs = FakeWallet(relay);
      await w.startConnecting();
      theirs.pair(w.connectUri!);
      await settleWallet();
      expect(w.session, isNotNull);
      expect(w.usingOwn, isFalse);
      expect(w.addressOn(OwnChain.chain), isNot(_index1));
      await w.useOwn(true);
      expect(w.usingOwn, isTrue);
      expect(w.addressOn(OwnChain.chain), _index1);
      await w.useOwn(false);
      expect(w.usingOwn, isFalse);
    });

    test('let go of as the account is left: the key is zeroed and the wallet gone', () async {
      final w = make(kept: words);
      await w.load();
      final own = w.own!;
      await w.shut();
      expect(w.own, isNull);
      expect(() => own.sign(Uint8List(32)), throwsStateError);
    });
  });
}
