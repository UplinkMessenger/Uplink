/// Pay to DM me: what this account asks of someone new for a request to reach its Messages. The relay holds a stranger's
/// Stardust, gives it back once they are answered or after some days, and passes it on, less Uplink's share, where they are
/// blocked (native/core/src/money/spending.rs).
///
/// A request whose payment the relay holds for this account is shown at the top of Messages, any other among the requests.
/// It carries no words of its own, for a request goes in the clear.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';

import '../friends/buddies.dart';
import '../store_build.dart';
import 'stardust_v2.dart';

class PayToDm implements Listenable {
  PayToDm({StardustV2? stardust}) : _given = stardust;

  static PayToDm instance = PayToDm();

  final StardustV2? _given;
  StardustV2 get _stardust => _given ?? StardustV2.instance;

  @override
  void addListener(VoidCallback listener) => _stardust.addListener(listener);
  @override
  void removeListener(VoidCallback listener) => _stardust.removeListener(listener);

  /// What is asked of someone new: 0 where nothing, and until it was read.
  int get price => _stardust.now?.price ?? 0;
  bool get priceRead => _stardust.now?.price != null;

  Future<void> readPrice() async {
    try {
      if (_stardust.api.me.isNotEmpty) await _stardust.ask<String>((it, number) => it.firstMessageOwnPrice(number));
    } on StardustSpendError {
      // It is asked for again as the page opens again.
    }
  }

  /// Throws a [StardustSpendError] where the relay refused, or couldn't be asked.
  Future<void> setPrice(int n) => _stardust.ask<String>((it, number) => it.firstMessageSetPrice(number, n));

  /// What [id] asks of someone new: 0 where nothing, or where the relay couldn't be asked.
  Future<int> priceOf(String id) async {
    try {
      return int.parse(await _stardust.ask((it, number) => it.firstMessagePrice(number, id)));
    } on StardustSpendError {
      return 0;
    }
  }

  final _asking = <String>{};

  /// What the relay holds of [b]'s for this account, where [b] is a request; it is asked now, where it wasn't yet.
  FirstMessage? paidFor(Buddy b) {
    if (StoreBuild.on || b.state != 'invited' || b.pay.isEmpty) return null;
    for (final it in _stardust.now?.paid ?? const []) {
      if (it.asker == b.id && it.id == b.pay) return it.paid;
    }
    if (_asking.add(b.pay)) unawaited(_look(b).whenComplete(() => _asking.remove(b.pay)));
    return null;
  }

  Future<void> _look(Buddy b) async {
    try {
      await _stardust.ask<String>((it, number) => it.firstMessageLook(number: number, asker: b.id, payment: b.pay));
    } on StardustSpendError {
      // It shows as a request until the relay is reached.
    }
  }

  /// Those of [requests] that were paid for.
  List<Buddy> paid(Iterable<Buddy> requests) => [for (final b in requests) if (paidFor(b) != null) b];
}
