/// What the money in the core asks of the app (native/core/src/money): the chain and the relay over https, the person's yes,
/// a signature, and the line to WalletConnect.
library;

import 'dart:async';
import 'dart:typed_data';
import '../me/me.dart';

import 'package:uplink_core/uplink_core.dart';

import '../circles/circles.dart' show CirclesHost;
import '../net/switchboard.dart' show BoardHost;
import '../stardust/stardust_bridge_api.dart';
import '../stardust/stardust_v2.dart';
import 'chains.dart';
import 'own_wallet.dart';
import 'rpc.dart';
import 'wallet.dart';

/// Why nothing came of something about money, or not what was to, and what there is to say beside that.
class MoneyFault implements Exception {
  const MoneyFault(this.no, [this.said = '']);
  final MoneyNo no;
  final String said;

  @override
  String toString() => 'MoneyFault: ${no.name} $said';
}

/// Shows the person what will be signed, and gives what they say to it.
typedef Approve = Future<bool> Function(OwnSendQuote quote);

mixin MoneyHost on BoardHost, CirclesHost {
  /// Those that run in this core.
  Wallet? wallet;
  StardustV2? stardust;

  /// How a chain is asked through the relay, and how straight from here, where that isn't as the app does it.
  RpcPost? chainPost, chainStraight;

  final _asked = <int, ({Completer<Object?> done, Approve? approve})>{};
  int _numbers = 0;

  /// Where the core begins again, nobody will say any more what came of what was asked of it so far.
  late final _lost = CorePart(
    begin: (_) {
      _asked.keys.toList().forEach(_isUnsure);
      for (final number in _confirms.keys.toList()) {
        passConfirmed(number, false);
      }
    },
  );
  bool _follows = false;

  /// Has the core do [ask], and gives what there is to say once that is done. Throws a [MoneyFault] where it isn't.
  Future<T> money<T>(Future<void> Function(Core core, int number) ask, {Approve? approve}) {
    if (!_follows) {
      _follows = true;
      running.add(_lost);
    }
    final number = ++_numbers, done = Completer<Object?>();
    _asked[number] = (done: done, approve: approve);
    unawaited(ask(running, number).catchError((_) => _isUnsure(number)));
    return done.future.then((it) => it as T);
  }

  void _isUnsure(int number) => moneyDid(number: number, no: MoneyNo.unsure, said: '');

  void _said(int number, Object? said) => _asked.remove(number)?.done.complete(said);

  @override
  void moneyDid({required int number, MoneyNo? no, required String said}) =>
      no == null ? _said(number, said) : _asked.remove(number)?.done.completeError(MoneyFault(no, said));

  @override
  void walletMessageResult({required int number, required int chain, required String address, required String signature}) =>
      _said(number, WalletSignature(chain: WalletChain.of(chain)!, address: address, signature: signature));

  @override
  Future<void> walletAgree(int number, PaymentAsked asked) async {
    var yes = false;
    try {
      yes = await _asked[number]?.approve?.call(OwnSendQuote(asked)) ?? false;
    } catch (e, at) {
      // Whoever has it done is told why that can't be agreed to.
      _asked.remove(number)?.done.completeError(e, at);
    }
    await running.walletAgreed(number, yes);
  }

  @override
  Future<WebSaid> chainAsk({required String server, required bool straight, required String body}) => (straight ? chainStraight ?? ChainRpc.straight : chainPost ?? ChainRpc.post)(Uri.parse(server), body);

  // The own wallet and what is kept of it.

  @override
  Future<bool> keepSecret(String name, String value) async => name == Wallet.keptAs ? await wallet?.keep(value) ?? false : await super.keepSecret(name, value);

  @override
  Future<Uint8List> walletSign(String address, Uint8List hash) async => switch (wallet?.own) {
    final own? when own.address == address => own.sign(hash),
    _ => throw const CoreRefusal('That wallet is not here'),
  };

  @override
  Future<bool> walletWrite(String chat, String card) async => await wallet?.write(chat, card) ?? false;

  @override
  void walletDial(int line, String url) => wallet?.line.dial(line, url);
  @override
  void walletSay(int line, String words) => wallet?.line.say(line, words);
  @override
  void walletHangUp(int line) => wallet?.line.hangUp(line);

  // The account's directory connection, including replies to the shop.
  Me? directory;
  @override
  Future<String> moneyDirectory(String frame, String reply) => (directory ?? Me.instance).moneyDirectory(frame, reply);

  @override
  void moneySay(String frame) => (directory ?? Me.instance).moneySay(frame);

  // The relay that keeps Stardust.

  StardustBridgeApi get _relay => stardust?.api ?? StardustBridgeApi.live();

  @override
  Future<MoneyRelay> moneyRelay() async {
    final it = _relay;
    return (hub: it.hubUrl, id: it.me, key: it.signer?.publicKey ?? Uint8List(0));
  }

  /// Where no friends are kept, the account that speaks to the relay signs for itself.
  @override
  Future<Uint8List> sign(String by, Uint8List words) async => switch (stardust?.api.signer) {
    final signer? when people == null && signer.id == by => Uint8List.fromList(await signer.sign(words)),
    _ => await super.sign(by, words),
  };

  @override
  Future<WebSaid> webAsk({required String url, required List<WebHeader> headers, String? body}) => _relay.ask(url, headers, body);

  @override
  void stardustDue() => stardust?.me.askSouls();

  @override
  void stardustLinked({required int number, required int ready, required int moved}) => _said(number, (ready: ready, moved: moved));

  // Circles that cost something.

  final _confirms = <int, Completer<bool>>{};

  /// Whether the chain has the payment that [ask] made, which is looked at for a while after it went.
  Future<bool> confirmed(int number) => (_confirms[number] = Completer()).future;

  @override
  void passConfirmed(int number, bool there) => _confirms.remove(number)?.complete(there);
  @override
  void passReceipt(int number, String? receipt) => _said(number, receipt);
  @override
  void postPaid(int number, bool paid) => _said(number, paid);

  // Names on the chain.

  @override
  void nameCompared({required int number, required NameStands stands, NameHolder? holder}) => _said(number, (stands: stands, holder: holder));
  @override
  void nameHoldingSaid({required int number, String? name, required int nonce}) => _said(number, (name: name, nonce: nonce));
  @override
  void nameProved({required int number, NameHolder? holder, String? claim}) => _said(number, (holder: holder, claim: claim));
}
