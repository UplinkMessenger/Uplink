/// The built-in wallet: one made from the account's recovery words, so that nobody needs a wallet app of their own.
///
/// Its key is the account's own key's sibling, so a signature by either never stands for the other's, and the same words
/// make the same wallet on every device of the account. It is written nowhere: it is made from the words that the device
/// keeps (lib/account/account.dart), held while the app runs, and zeroed when the account goes. A browser keeps no words,
/// and has none.
library;

import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/account_crypto.dart';

import 'chains.dart';

class OwnWallet {
  OwnWallet._(this._key) : address = AccountCrypto.addressOf(AccountCrypto.publicOf(_key));

  /// m/44'/60'/0'/0/1.
  static final path = List<int>.unmodifiable(core.walletKeyPath());

  final Uint8List _key;
  final String address;
  bool _gone = false;

  /// The wallet that [words] make; null where they are no recovery words.
  static OwnWallet? fromWords(List<String> words) => AccountCrypto.validWords(words) ? OwnWallet._(AccountCrypto.derive(AccountCrypto.seedOf(words), path)) : null;

  /// Zeroes the key: nothing more can be signed with it.
  void forget() {
    _key.fillRange(0, _key.length, 0);
    _gone = true;
  }

  /// Signs what the core made and hashed, and never a hash from elsewhere.
  Uint8List sign(Uint8List hash) => _gone ? throw StateError('The account was left.') : AccountCrypto.signHash(_key, hash);
}

/// What the built-in wallet is about to sign, as the core read it out of the very bytes: what the person is asked.
class OwnSendQuote {
  OwnSendQuote(this._it) : asset = WalletAsset.ofId(_it.coin)!;
  final core.PaymentAsked _it;
  final WalletAsset asset;

  /// Whom it goes to: for a token the person, and not its contract.
  String get to => _it.to;
  BigInt get value => BigInt.parse(_it.amount);

  /// The fee as things are now, and the most that it can be.
  BigInt get fee => BigInt.parse(_it.fee);
  BigInt get mostFee => BigInt.parse(_it.mostFee);

  /// What a call to a contract does; empty for a plain transfer.
  String get action => _it.what;
}
