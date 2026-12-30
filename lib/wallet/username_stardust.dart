part of 'username_purchase.dart';

/// This is an alternative to the native payment for one held username.
/// After an exact allowance the wallet signs one purchase. Uplink broadcasts
/// the mint and pays its fee. Linking stays a separate wallet transaction.
class SponsoredUsername {
  SponsoredUsername._(this._purchase, this.pin, this.name, this.expires);
  final UsernamePurchase _purchase;
  final SponsoredPin pin;
  final String name;
  final int expires;

  String get buyer => _purchase.buyer;
  String get account => _purchase.identity.id;
  static const _dir = 'premiumStardust';
  static final _askPattern = RegExp(r'^[0-9a-f]{32}$');
  static final _hashPattern = RegExp(r'^0x[0-9a-f]{64}$');
  static int get _now => DateTime.now().millisecondsSinceEpoch;

  /// Never authorize from the display cache, locked rewards or another wallet.
  bool get eligible =>
      _purchase.allowed() &&
      !_purchase.external &&
      !StoreBuild.on &&
      StardustHere.spends &&
      StardustChain.current(Me.instance.chain)?.wallet?.toLowerCase() == buyer &&
      Me.instance.souls >= UsernameChain.stardustCost &&
      expires > _now;

  Map<String, Object> get _hold => {'name': name, 'buyer': buyer, 'expires': expires, 'expectedHelper': pin.helper};
  Future<Map> _request(String action, Map<String, Object> fields) async {
    final frame = jsonEncode({'dir': _dir, 'action': action, ...fields});
    final answer = jsonDecode(await _purchase.request(frame, _dir));
    if (!_purchase.allowed() || answer is! Map || answer['dir'] != _dir || answer['action'] != action) {
      throw const FormatException('Different registration');
    }
    if (answer['ok'] != true) {
      final code = answer['err'];
      throw StardustSpendError.of(const {'off', 'stale', 'no_wallet', 'not_enough', 'expired', 'paused'}.contains(code) ? code as String : 'unreachable');
    }
    return answer;
  }

  Future<Map> _terms(String action) async {
    UsernamePurchase._check(eligible);
    final v = await _request(action, _hold);
    UsernamePurchase._check(
      eligible &&
          v['buyer'] == buyer &&
          v['name'] == name &&
          v['helper'] == pin.helper &&
          v['linkGasCredit'] == pin.linkGasCredit &&
          v['amount'] == UsernameChain.stardustUnits.toString(),
    );
    return v;
  }

  /// Availability is read-only. An unsigned status flag from a relay alone
  /// cannot enable the option or change the price or destination.
  static Future<SponsoredUsername?> available(UsernamePurchase purchase, String name, int expires, {SponsoredPin pin = UsernameChain.sponsoredPin, void Function()? onDifferentAllowance}) async {
    if (!UsernameChain.validSponsor(pin) || core.collectibleName(name)?.name != name) return null;
    final order = SponsoredUsername._(purchase, pin, name, expires);
    if (!order.eligible) return null;
    try {
      await order._terms('available');
      await purchase.chain.sponsoredState(pin, name, order.buyer);
      return order.eligible ? order : null;
    } on DifferentStardustAllowance {
      if (order.eligible) onDifferentAllowance?.call();
      return null;
    } catch (_) {
      // A disabled sponsor must never block ordinary MON registration.
      return null;
    }
  }

  String? _allowance;
  String? _approvalTx;

  Future<core.SponsoredRegistration> _registration(Map voucher, Uint8List proof) async {
    final key = _purchase.identity.publicKey;
    final mode = voucher['mode'];
    final deadline = voucher['deadline'];
    UsernamePurchase._check(
      eligible && deadline is int && deadline <= expires ~/ 1000 && deadline * 1000 > _now + 4000 && const {'mint', 'holderMint', 'upgrade'}.contains(mode),
    );
    final state = await _purchase.chain.sponsoredState(pin, name, buyer, nonceCall: mode == 'upgrade' ? core.collectibleNonceRead(key) : null);
    final s = state.state;
    _allowance = state.allowance;
    UsernamePurchase._check(
      eligible && voucher['nonce'] == s.nonce && voucher['spendNonce'] == state.spendNonce && s.context.wallet == pin.helper && s.context.alias.name == name,
    );
    return (
      helper: pin.helper,
      buyer: buyer,
      nonce: state.spendNonce,
      delivery: voucher['delivery'] as String,
      key: key,
      proof: proof,
      checkout: (
        context: s.context,
        directory: UsernameChain.directory,
        priorityEndsAt: s.priorityEnd,
        nonce: s.nonce,
        deadline: deadline as int,
        signature: voucher['signature'] as String,
        mode: mode as String,
        legacy: (holder: s.holder, nonce: s.accountNonce),
      ),
    );
  }

  String? _ask, _mintNonce;
  core.SponsoredReview? _review;
  String? _hash;
  String? get hash => _hash;
  bool get submitted => _ask != null;

  /// Re-read the same finalized terms after explicit review. Only a
  /// core-reconstructed, purpose-bound digest ever reaches the wallet.
  Future<bool> pay({
    required Future<bool> Function(core.SponsoredReview review) approve,
    required Future<bool> Function(core.StardustApproval approval, BigInt fees) allow,
    required void Function(String hash) allowanceSent,
    required void Function() submitted,
  }) async {
    UsernamePurchase._check(eligible && !this.submitted && UsernamePurchase._paying.add(buyer));
    try {
      final voucher = await _terms('quote');
      final ask = voucher['ask'];
      UsernamePurchase._check(ask is String && _askPattern.hasMatch(ask));
      final initial = await _registration(voucher, Uint8List(0));
      final review = core.collectibleSponsoredReview(initial);
      if (review == null ||
          review.helper.toLowerCase() != pin.helper ||
          review.buyer.toLowerCase() != buyer ||
          review.name != name ||
          review.count != UsernameChain.stardustCost ||
          review.purchase != voucher['purchase'] ||
          review.deadline != initial.checkout.deadline ||
          review.nonce != initial.nonce ||
          review.mode != initial.checkout.mode) {
        throw const FormatException('Invalid sponsored order');
      }
      final amount = UsernameChain.stardustUnits.toString();
      if (_allowance != amount) {
        // A prior approval may still be pending after a network timeout.
        // Never send another approval until its exact outcome is known.
        if (_approvalTx case final hash?) {
          await _purchase._waitFor(hash, buyer, StardustChain.token.toLowerCase(), () => eligible);
        } else {
          UsernamePurchase._check(_allowance == '0');
          final approval = await _purchase.approveStardust(
            pin: pin,
            name: name,
            purpose: 'mint',
            amount: amount,
            current: () => eligible && _now + 5000 < review.deadline * 1000,
            approve: allow,
            fund: (terms) async {
              final answer = await _request('fundApproval', {..._hold, 'ask': ask, ...terms});
              UsernamePurchase._check(answer['ask'] == ask);
              return answer['tx'] as String?;
            },
            submitted: (hash) {
              _approvalTx = hash;
              allowanceSent(hash);
            },
          );
          if (approval == null) return false;
        }
        final approved = await _registration(voucher, Uint8List(0));
        UsernamePurchase._check(eligible && _allowance == amount && core.collectibleSponsoredReview(approved) == review);
      }
      if (!await approve(review)) return false;
      UsernamePurchase._check(eligible);
      final next = await _registration(voucher, Uint8List(0));
      UsernamePurchase._check(core.collectibleSponsoredReview(next) == review && eligible && _allowance == amount);
      var registration = next;
      if (review.mode == 'upgrade') {
        final upgrade = core.collectibleUpgradeWords(next.checkout, next.key);
        final delivery = core.collectibleSponsoredWords(next);
        if (upgrade == null || delivery == null) throw const FormatException('Invalid upgrade');
        final release = await _purchase.identity.sign(upgrade);
        UsernamePurchase._check(eligible);
        final recipient = await _purchase.identity.sign(delivery);
        UsernamePurchase._check(eligible && release.length == 64 && recipient.length == 64);
        registration = (
          checkout: next.checkout,
          helper: next.helper,
          buyer: next.buyer,
          delivery: next.delivery,
          nonce: next.nonce,
          key: next.key,
          proof: Uint8List.fromList([...release, ...recipient]),
        );
      }
      final digest = core.collectibleSponsoredHash(request: registration, review: review, approved: eligible, now: _now);
      if (digest == null || !eligible) throw const FormatException('Invalid payment');
      final signature = _purchase.wallet!.sign(digest);
      final data = core.collectibleSponsoredData(request: registration, review: review, approved: eligible, now: _now, signature: signature);
      if (data == null || !eligible) throw const FormatException('Invalid signature');
      // From this point through transport timeouts, only poll this ask.
      // Do not sign again, or fall back to a second payment in MON.
      _review = review;
      _ask = ask as String;
      _mintNonce = initial.checkout.nonce;
      submitted();
      UsernamePurchase._check(eligible);
      final reply = await _request('submit', {..._hold, 'ask': ask, 'signature': data.signature, 'proof': data.proof});
      _acceptStatus(reply);
      return true;
    } finally {
      UsernamePurchase._paying.remove(buyer);
    }
  }

  void _acceptStatus(Map reply) {
    final tx = reply['tx'];
    UsernamePurchase._check(
      reply['ask'] == _ask &&
          const {'asked', 'sent', 'done', 'failed'}.contains(reply['state']) &&
          (tx == null || tx is String && _hashPattern.hasMatch(tx) && (_hash == null || _hash == tx)),
    );
    if (tx is String) _hash = tx;
  }

  /// Only matching finalized events and current ownership count as
  /// delivery. A relay saying "done" is insufficient. No new signature.
  Future<bool?> confirmation() async {
    final ask = _ask;
    final review = _review;
    if (ask == null || review == null || !_purchase.allowed()) throw const FormatException('Missing registration');
    if (_hash == null) {
      final reply = await _request('status', {'ask': ask});
      _acceptStatus(reply);
      if (_hash == null && reply['state'] == 'failed' && await _purchase.chain.sponsoredExpired(name, buyer, review.deadline, _mintNonce!)) {
        UsernamePurchase._check(_purchase.allowed() && _hash == null);
        return false;
      }
    }
    final tx = _hash;
    if (tx == null) return null;
    final receipt = await _purchase.chain.sponsoredReceipt(pin, review, tx);
    if (receipt != true) return receipt;
    final view = await _purchase.ownership(name);
    UsernamePurchase._check(_purchase.allowed() && view.owner?.toLowerCase() == buyer);
    return true;
  }
}

/// The approved transaction is fully reconstructed by the Rust core. Only
/// signatures for a specific amount or NFT can be used for a gas credit.
extension UsernameStardustApproval on UsernamePurchase {
  Future<String?> approveStardust({
    required SponsoredPin pin,
    required String name,
    required String purpose,
    required String amount,
    required bool Function() current,
    required Future<bool> Function(core.StardustApproval, BigInt) approve,
    required Future<String?> Function(Map<String, Object>) fund,
    required void Function(String hash) submitted,
  }) async {
    bool active() => current() && allowed() && !external && !StoreBuild.on && StardustHere.spends;
    UsernamePurchase._check(active() && UsernameChain.validSponsor(pin) && const {'mint', 'buy', 'sell'}.contains(purpose));
    final fees = await chain.stardustApprovalFees(buyer);
    final cost = BigInt.parse(fees.most) * BigInt.parse(fees.gas);
    final core.StardustApproval approval = (helper: pin.helper, owner: buyer, name: name, purpose: purpose, amount: amount, fees: fees);
    if (!active()) throw const FormatException('Approval changed');
    if (!await approve(approval, cost)) return null;
    UsernamePurchase._check(active());
    final digest = core.stardustApprovalHash(approval, active());
    if (digest == null || !active()) throw const FormatException('Invalid allowance');
    final signature = wallet!.sign(digest);
    final signed = core.stardustApprovalSigned(approval: approval, approved: active(), signature: signature);
    if (signed == null || !active()) throw const FormatException('Invalid approval signature');
    if (await chain.approvalBalance(buyer) < cost) {
      UsernamePurchase._check(active());
      final grant = await fund({
        'nonce': int.parse(fees.nonce),
        'gas': int.parse(fees.gas),
        'tip': fees.tip,
        'maxFee': fees.most,
        'signature': '0x${signature.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}',
      });
      if (grant != null) await _waitFor(grant, UsernameChain.sponsor, buyer, active);
      UsernamePurchase._check(active() && await chain.approvalBalance(buyer) >= cost);
    }
    final latest = await chain.stardustApprovalFees(buyer);
    UsernamePurchase._check(active() && latest.nonce == fees.nonce && BigInt.parse(latest.most) <= BigInt.parse(fees.most));
    submitted(signed.hash);
    UsernamePurchase._check(active());
    await chain.submit(signed);
    final token = purpose == 'sell' ? UsernameChain.collection : StardustChain.token.toLowerCase();
    await _waitFor(signed.hash, buyer, token, active);
    return signed.hash;
  }

  Future<void> _waitFor(String hash, String owner, String recipient, bool Function() current) async {
    for (var i = 0; i < 12 && current(); i++) {
      if (i > 0) await Future<void>.delayed(const Duration(seconds: 2));
      if (!current()) break;
      final receipts = await chain.confirmedTransaction(hash, owner, recipient);
      if (receipts == null) continue;
      UsernamePurchase._check(current() && receipts.length == 2 && receipts.every((r) => r['status'] == '0x1'));
      return;
    }
    throw const FormatException('Waiting for finality');
  }
}
