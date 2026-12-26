/// Pay to DM me (GMFB-161; docs/payments/tips-and-pay-to-dm.md). Matt's choices, 2026-12-12: the relay holds a stranger's
/// Stardust ("Relay now"), back to them after 7 days unanswered ("Refund after 7 days"), the setting in Settings ›
/// Privacy, and 5% kept by Uplink of what is kept ("5% fee like CirclePass").
///
/// - **The price.** Someone who wants it sets a price (Settings › Privacy › Pay to DM me); the relay keeps it and
///   says it to anyone who asks (services/relay/lib/stardust_hold.dart).
/// - **Paying.** Someone new asking them to be friends sees the price and may pay it: a Transfer to the relay's hold
///   wallet (StardustV2.payToReach), whose id goes with the request (Buddy.pay).
/// - **Landing.** A request whose payment the relay holds, from its sender to this account, is shown at the top of
///   Messages, out of Contacts › Requests ([paidFor]); any other stays a request as before.
/// - **Answered.** Accepting it, or declining it, gives the Stardust back to the one who paid ([answered]); blocking
///   it keeps it for this account, less 5% ([kept]). Neither in 7 days, and the relay gives it back by itself.
///
/// A paid request carries no words of its own: a request goes in the clear, and words for someone new are for the
/// sealed first message strangers' DMs will carry.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../friends/buddies.dart';
import '../store_build.dart';
import 'stardust_bridge_api.dart';

class PayToDm extends ChangeNotifier {
  PayToDm({StardustBridgeApi Function()? api}) : _api = api ?? StardustBridgeApi.live;

  static PayToDm instance = PayToDm();

  final StardustBridgeApi Function() _api;

  int _price = 0;
  bool _priceRead = false;

  /// What this account asks of someone new for a request to reach Messages: 0 where nothing (off).
  int get price => _price;
  bool get priceRead => _priceRead;

  /// Reads this account's price from the relay.
  Future<int> readPrice() async {
    final api = _api();
    if (api.me.isEmpty) return _price;
    try {
      _price = await api.dmPriceOf(api.me);
      _priceRead = true;
      notifyListeners();
    } catch (_) {}
    return _price;
  }

  /// Sets this account's price (0: off). Throws a StardustMoveError where the relay refused or couldn't be asked.
  Future<int> setPrice(int n) async {
    _price = await _api().setDmPrice(n);
    _priceRead = true;
    notifyListeners();
    return _price;
  }

  /// What [id] (someone to ask) asks of someone new: 0 where nothing, or where the relay couldn't be asked.
  Future<int> priceOf(String id) async {
    try {
      return await _api().dmPriceOf(id);
    } catch (_) {
      return 0;
    }
  }

  /// The payments the relay holds for requests to this account, by the asker's id, as last asked.
  final Map<String, StardustDm> _held = {};
  final Set<String> _asking = {};

  /// [b]'s payment, where it is a request whose payment the relay holds for this account, from them; null otherwise
  /// (asked of the relay now, where it hasn't been).
  StardustDm? paidFor(Buddy b) {
    if (StoreBuild.on || b.state != 'invited' || b.pay.isEmpty) return null;
    final d = _held[b.id];
    if (d != null && d.id == b.pay) return d.held ? d : null;
    unawaited(check(b));
    return null;
  }

  /// The requests among [requests] that were paid for: those Messages shows.
  List<Buddy> paid(Iterable<Buddy> requests) => [for (final b in requests) if (paidFor(b) != null) b];

  /// Asks the relay of [b]'s payment.
  Future<void> check(Buddy b) async {
    if (b.pay.isEmpty || _asking.contains(b.pay)) return;
    _asking.add(b.pay);
    try {
      final api = _api();
      final d = await api.dm('look', b.pay);
      // Only a payment from them, to this account: a request can't name another's.
      if (d.from != b.id || d.to != api.me) return;
      _held[b.id] = d;
      notifyListeners();
    } catch (_) {
      // Not known, or the relay not reached: shown as a request until it is.
    } finally {
      _asking.remove(b.pay);
    }
  }

  /// The request [id] paid [pay] for was answered (accepted or declined): the Stardust goes back to them.
  Future<void> answered(String id, String pay) => _settle(id, pay, 'answer');

  /// They were blocked: the Stardust is this account's, less Uplink's share.
  Future<void> kept(String id, String pay) => _settle(id, pay, 'keep');

  Future<void> _settle(String id, String pay, String op) async {
    try {
      final d = await _api().dm(op, pay);
      _held[id] = d;
      notifyListeners();
    } catch (_) {
      // Unanswered at the relay: it goes back by itself after its days.
    }
  }

  /// For a test: what the relay is taken to have said of [b]'s payment.
  @visibleForTesting
  void seed(String id, StardustDm d) {
    _held[id] = d;
    notifyListeners();
  }
}
