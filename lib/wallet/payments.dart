/// How payment cards stand, and whose address is whose, as the core has both (native/core/src/money/{payments,book}.rs).
///
/// Anyone can write "I sent you 0.05 MON", so a card says that coins were sent only once the chain shows it.
library;

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import 'pay_card.dart';
import 'wallet.dart';

typedef PaymentState = core.WalletCardState;

class Payments extends ChangeNotifier {
  Payments(this._wallet);
  final Wallet _wallet;

  static Payments get instance => Wallet.instance.payments;

  final _stands = <String, PaymentState>{};
  final _onScreen = <String>[];

  /// How [card] stands, as is known now.
  PaymentState stateOf(WalletPayment card) => _stands[card.claim] ?? PaymentState.unknown;

  /// [card] came on a screen, or left it. While it is there the chain is asked about it until all is known.
  void show(WalletPayment card, bool on) {
    on ? _onScreen.add(card.words) : _onScreen.remove(card.words);
    _wallet.isBegun ? _wallet.tell((it) => it.cardShown(card.words, on)) : _wallet.begin();
  }

  void begin() {
    for (final words in _onScreen) {
      _wallet.tell((it) => it.cardShown(words, true));
    }
  }

  void take(List<core.CardStands> cards) {
    if (cards.isEmpty) return;
    for (final (:claim, :stands) in cards) {
      _stands[claim] = stands;
    }
    notifyListeners();
  }
}

/// The address a friend shared last, and when they wrote it (ms since 1970).
typedef BookEntry = ({WalletAddress card, int at});

class WalletBook extends ChangeNotifier {
  WalletBook(this._wallet);
  final Wallet _wallet;

  final _friends = <String, BookEntry>{};

  /// The address that the friend [id] (their Uplink id) shared last; null where they shared none here.
  BookEntry? of(String id) => _friends[id];

  /// The friend [id] shared [card] in a message written at [at].
  Future<void> learn(String id, WalletAddress card, int at) => _wallet.tell((it) => it.friendAddress(id: id, words: card.words, at: at));

  /// This account shared [address] as its own.
  Future<void> shared(String address) => _wallet.tell((it) => it.ownAddressShared(address));

  void take(List<core.FriendAddress> friends) {
    if (friends.isEmpty) return;
    for (final (:id, :address, :chains, :at) in friends) {
      _friends[id] = (card: WalletAddress(address: address, chains: chains), at: at);
    }
    notifyListeners();
  }
}
