/// Circles that cost something, as the core has them (native/core/src/money/passes.rs): what a circle asks, who paid until
/// when, what is put aside there for posts, and the receipts that its owner may collect. What was paid is the chain's word.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

import '../app_core.dart';
import '../app_state.dart';
import '../wallet/chains.dart';
import '../wallet/money_host.dart';
import '../wallet/wallet.dart';

/// What a circle asks for being in it and for each post, as its owner signed it in the circle's record.
@immutable
class CirclePay {
  CirclePay._(this.text, this._it) : price = BigInt.parse(_it.price), postPrice = BigInt.parse(_it.postPrice);

  /// From the record's `pay`; null where that is no terms.
  static CirclePay? read(String text) => switch (core.passTerms(text)) { final it? => CirclePay._(text, it), _ => null };

  /// New terms, paid to [owner]'s wallet. Under the same [tag] as before, time that was bought stays bought.
  static CirclePay make({required String owner, String? tag, required BigInt price, required int days, required BigInt postPrice}) => read(
    jsonEncode({
      'o': owner, 't': tag ?? '0x${NetCrypto.hex(NetCrypto.randomBytes(32))}', 'c': OwnChain.chain.id, 'a': core.moneyContracts().passes, //
      'p': '$price', 'd': days, 'pp': '$postPrice',
    }),
  )!;

  final String text;
  final core.PassTerms _it;

  /// The owner's wallet, and the circle's name on the chain.
  String get owner => _it.owner;
  String get tag => _it.tag;
  String get _pass => _it.pass;

  /// In Stardust's smallest unit: for [periodDays] days, or for good with none; 0 where being in it is free.
  final BigInt price;
  int get periodDays => _it.days;
  final BigInt postPrice;

  bool get sellsAccess => price > BigInt.zero;
  bool get forever => periodDays == 0;
  bool get billsPosts => postPrice > BigInt.zero;

  @override
  bool operator ==(Object other) => other is CirclePay && other.text == text;
  @override
  int get hashCode => text.hashCode;
}

/// Tells as someone's paid time or a circle's terms on the chain are others. [balances] tells as what is put aside for posts
/// is, and [receipts] as there is something else to collect.
class PaidAccess extends ChangeNotifier {
  /// Of the circles that run in [_core].
  PaidAccess(this._core);
  final AppCore Function() _core;

  final balances = ValueNotifier<int>(0), receipts = ValueNotifier<int>(0);

  AppCore? _seat;
  core.CorePart? _part;
  StreamSubscription<Object?>? _hears;

  final _until = <(String, String), int>{};
  final _accounts = <(String, String, String), core.PassAccount>{};
  final _terms = <String, core.PassOnChain>{};
  final _receipts = <String, List<core.PassReceipt>>{};

  /// Runs in [seat], and keeps what was signed for and seen with [app]'s choices.
  void begin(AppCore seat, AppState? app) {
    _seat = seat;
    seat.running.add(
      _part = core.CorePart(
        kept: {for (final name in const ['circles_paid_spent', 'circles_paid_seen', 'circles_paid_receipts']) name: app?.choice(name, '') ?? ''},
        keep: (name, value) => app?.keep(name, value),
        begin: (_) => _asked.clear(),
      ),
    );
    _hears = seat.running.passes().listen(_take);
  }

  void leave() {
    unawaited(_hears?.cancel());
    if (_part case final part?) _seat?.running.remove(part);
    _part = null;
    _seat = null;
  }

  void _take(core.PassNews news) {
    for (final it in news.until) {
      _until[(it.pass, it.id)] = it.until;
    }
    for (final it in news.accounts) {
      _accounts[(it.pass, it.id, it.wallet)] = it;
    }
    for (final it in news.terms) {
      _terms[it.pass] = it;
    }
    for (final it in news.receipts) {
      _receipts[it.tag] = it.receipts;
    }
    if (news.accounts.isNotEmpty) balances.value++;
    if (news.receipts.isNotEmpty) receipts.value++;
    if (news.until.isNotEmpty || news.terms.isNotEmpty) notifyListeners();
  }

  /// The time, in seconds.
  int get now => (_seat?.now() ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;

  /// What was asked lately, and when: a screen asks each time it is drawn, and the core whether its answer is still good.
  final _asked = <(String, String, String?), int>{};

  void _ask(CirclePay pay, String id, [String? wallet]) {
    final what = (pay._pass, id, wallet), at = now;
    if (at - (_asked[what] ?? -60) < 60) return;
    _asked[what] = at;
    unawaited(_core().running.passLook(number: 0, pay: pay.text, id: id, wallet: wallet, fresh: false));
  }

  /// Asks the chain again, whatever is known. Throws where it can't be asked and nothing is known.
  Future<void> refresh(CirclePay pay, String id, String? wallet) =>
      _core().money<String>((it, number) => it.passLook(number: number, pay: pay.text, id: id, wallet: wallet, fresh: true));

  /// Until when [id] paid, in seconds: 0 where they never did, -1 where it is for good, and null where that isn't known
  /// yet, when it is asked.
  int? until(CirclePay pay, String id) {
    _ask(pay, id);
    return _until[(pay._pass, id)];
  }

  /// Whether what [id] paid for covers now, as far as is known.
  bool reads(CirclePay pay, String id) {
    final until = pay.sellsAccess ? this.until(pay, id) : -1;
    return until != null && (until == -1 || until > now);
  }

  /// What [id] put in for posts from [wallet], and what the circle asks by the chain's word; null where it isn't known
  /// yet, when it is asked.
  core.PassAccount? account(CirclePay pay, String id, String wallet) {
    _ask(pay, id, wallet.toLowerCase());
    return _accounts[(pay._pass, id, wallet.toLowerCase())];
  }

  core.PassOnChain? termsOf(CirclePay pay, String id, String wallet) {
    _ask(pay, id, wallet.toLowerCase());
    return _terms[pay._pass];
  }

  /// Whether one more post is paid for, at a price that is the chain's too.
  bool mayPost(CirclePay pay, String id, String wallet) {
    final has = account(pay, id, wallet);
    return has != null && _terms[pay._pass]?.postPrice == '${pay.postPrice}' && BigInt.parse(has.left) >= pay.postPrice;
  }

  /// What of it can be had back, and when.
  core.PassBack? takeBack(core.PassAccount account) => core.passBack(account, now * 1000);

  /// The newest receipt of each who posts, which the circle's owner may collect.
  List<core.PassReceipt> toCollect(CirclePay pay) => _receipts[pay.tag] ?? const [];

  // What the person does, each once [approve] says yes to what the wallet signs for it. Throws a [WalletError].

  /// Puts what the circle [name] is to ask on the chain; or [free], takes it away there.
  Future<void> setTerms(CirclePay pay, Approve approve, {required bool free}) =>
      _pay((it, number) => it.passSetTerms(number: number, terms: pay.text, free: free), approve);

  /// Has the newest receipt of someone's posts paid out to this wallet.
  Future<void> collect(String seed, core.PassReceipt receipt, Approve approve) =>
      _pay((it, number) => it.passCollect(number: number, seed: seed, id: receipt.id, wallet: receipt.wallet), approve);

  /// Buys so many times the time that the circle [seed] sells, or puts in for so many posts there. Told by [sent] once the
  /// payment went; whether the chain has it comes a while later.
  Future<bool> buy(String seed, int times, Approve approve, void Function() sent) =>
      _payAndLook((it, number) => it.passBuy(number: number, seed: seed, times: times), approve, sent);
  Future<bool> deposit(String seed, int posts, Approve approve, void Function() sent) =>
      _payAndLook((it, number) => it.passDeposit(number: number, seed: seed, posts: posts), approve, sent);

  /// Asks for what is left there; or [take], once it may be had, takes it.
  Future<bool> takeOut(String seed, Approve approve, void Function() sent, {required bool take}) =>
      _payAndLook((it, number) => it.passLeave(number: number, seed: seed, take: take), approve, sent);

  Future<String> _pay(Future<void> Function(core.Core it, int number) what, Approve approve) =>
      Wallet.paying(() => _core().money(what, approve: approve));

  Future<bool> _payAndLook(Future<void> Function(core.Core it, int number) what, Approve approve, void Function() sent) async {
    late final int asked;
    await _pay((it, number) => what(it, asked = number), approve);
    sent();
    return _core().confirmed(asked);
  }

  /// Pays for this account's next post in the circle [seed]: what goes with it, or null where it may not be posted.
  Future<Map<String, dynamic>?> stamp(String seed, String post) async {
    final receipt = await _core().money<String?>((it, number) => it.passStamp(number: number, seed: seed, post: post));
    return receipt == null ? null : jsonDecode(receipt) as Map<String, dynamic>;
  }

  /// Whether [receipt] pays for the post of [from].
  Future<bool> pays(String seed, String from, String post, Object? receipt) => _core().money(
    (it, number) => it.passCheck(number: number, seed: seed, from: from, post: post, receipt: receipt == null ? null : jsonEncode(receipt)),
  );
}
