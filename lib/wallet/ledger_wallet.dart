/// One local wallet page, one verified public address. No device ID, key,
/// signature or permission to approve a later payment is stored.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import '../l10n/words.dart';
import '../platform_info.dart';
import '../store_build.dart';
import 'own_wallet.dart';
import 'username_chain.dart';
import 'wallet.dart';

class LedgerDevice {
  const LedgerDevice();
  bool get available => !StoreBuild.on && !PlatformInfo.isWeb && (PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isLinux);

  Future<core.LedgerAccount> preview(int number) => core.ledgerPreview(number);
  Future<core.LedgerAccount> login(int number, String address) => core.ledgerLogin(number, address);
  Future<core.LedgerSigned> send(int account, core.LedgerTransfer order, core.PaymentAsked review) =>
      core.ledgerMon(account: account, order: order, review: review, approved: true);
  Future<core.LedgerSigned> username(int account, String expected, core.CollectiblePayment payment) =>
      core.ledgerUsername(account: account, expected: expected, payment: payment);

  static String problem(core.LedgerIssue? issue) => switch (issue) {
    core.LedgerIssue.missing || core.LedgerIssue.openEthereum => 'Connect and unlock your Ledger, then open the Ethereum app.'.t,
    core.LedgerIssue.multiple => 'Connect only one Ledger.'.t,
    core.LedgerIssue.busy || core.LedgerIssue.access => 'Close other wallet apps and check USB access.'.t,
    core.LedgerIssue.rejected => 'The wallet said no. Nothing was connected.'.t,
    core.LedgerIssue.mismatch => 'Check the wallet address.'.t,
    core.LedgerIssue.timeout || core.LedgerIssue.disconnected => 'Disconnected'.t,
    _ => 'Couldn’t connect to Ledger.'.t,
  };
}

class LedgerSession {
  LedgerSession({required this.device, required this.account, required this.address, required this.active, UsernameChain? network})
    : network = network ?? UsernameChain();
  final LedgerDevice device;
  final int account;
  final String address;
  final UsernameChain network;
  final bool Function() active;
  bool _busy = false, _reviewing = false;

  Future<core.CollectibleSent> _sign(Future<core.LedgerSigned> Function() operation) async {
    if (!active() || _busy) throw WalletError('Check the wallet address.'.t);
    _busy = true;
    try {
      final result = await operation();
      if (!active() || result.issue != null || result.sent == null) {
        throw WalletError(result.issue == core.LedgerIssue.rejected ? 'Nothing was sent.'.t : LedgerDevice.problem(result.issue));
      }
      return result.sent!;
    } finally {
      _busy = false;
    }
  }

  Future<core.CollectibleSent> signName(core.CollectiblePayment payment) async {
    if (_reviewing) throw WalletError('Nothing was sent.'.t);
    return _sign(() => device.username(account, address, payment));
  }

  Future<({String hash, bool written})> sendMon({
    required String to,
    required BigInt amount,
    required bool Function() current,
    required Future<bool> Function(OwnSendQuote) approve,
  }) async {
    void check(bool ok) {
      if (!ok || !active() || !current()) throw WalletError('Nothing was sent.'.t);
    }

    check(!_busy && !_reviewing);
    _reviewing = true;
    try {
      Future<core.LedgerTransfer> quote() async {
        try {
          return await network.ledgerOrder(address, to, amount);
        } catch (_) {
          // A failed read cannot have broadcast a transfer.
          throw WalletError('Nothing was sent.'.t);
        }
      }

      final order = await quote();
      final review = core.ledgerReview(order);
      check(review != null);
      check(await approve(OwnSendQuote(review!)));
      final fresh = await quote();
      check(fresh.nonce == order.nonce && fresh.price <= order.price && BigInt.parse(fresh.held) >= amount + BigInt.parse(review.mostFee));
      final signed = await _sign(() => device.send(account, order, review));
      check(true);
      try {
        await network.submit(signed);
      } catch (_) {
        throw WalletError('Check your wallet before trying again. The payment may have been sent.'.t, unsure: true);
      }
      return (hash: signed.hash, written: false);
    } finally {
      _reviewing = false;
    }
  }
}
