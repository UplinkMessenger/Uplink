/// What the wallet says in a chat with a friend, as words: they can be read by anyone, and their last line is for the app
/// (native/core/src/money/cards.rs reads and writes them). A card is the whole of a message or it is none.
library;

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import 'chains.dart';

/// The longest note that goes with a payment.
final walletNoteMost = core.walletNoteLimit();

/// [text] as a list's preview shows it: a card without the line that is for the app. Any other words come back as they are.
String walletPreview(String text) => core.cardLine(text);

/// Whether [body] may be one of these cards, by how it starts: asked before any of them is read.
bool walletCardLike(String body) => core.likeCard(body);

sealed class WalletCard {
  const WalletCard();
  String get words;

  /// [body] as one of these cards; null for every other message.
  static WalletCard? of(String body) {
    final it = core.readCard(body);
    if (it == null) return null;
    switch (it.kind) {
      case core.CardKind.ask:
        return const WalletAsk();
      case core.CardKind.address:
        return WalletAddress(address: it.address, chains: it.chains);
      case core.CardKind.payment || core.CardKind.request:
        final asset = WalletAsset.ofId(it.coin)!, value = BigInt.parse(it.amount);
        if (it.kind == core.CardKind.request) return WalletRequest(asset: asset, value: value, to: it.address, id: it.request, note: it.note);
        return WalletPayment(asset: asset, value: value, to: it.address, tx: it.hash, note: it.note, request: it.request.isEmpty ? null : it.request, words: body, claim: it.claim);
    }
  }

  static String _write(core.CardKind kind, {String address = '', List<int> chains = const [], WalletAsset? asset, BigInt? value, String note = '', String request = ''}) =>
      core.writeCard((kind: kind, address: address, chains: chains, coin: asset?.id ?? '', amount: '${value ?? ''}', note: note, hash: '', request: request, claim: ''))!;
}

/// Asking a friend for their wallet address.
class WalletAsk extends WalletCard {
  const WalletAsk();
  @override
  String get words => WalletCard._write(core.CardKind.ask);
}

/// A wallet address someone shared, and the numbers of the chains that it is theirs on.
@immutable
class WalletAddress extends WalletCard {
  const WalletAddress({required this.address, required this.chains});
  final String address;
  final List<int> chains;

  bool goodOn(WalletChain chain) => addressOn(chain) != null;

  /// The address to send to on [chain]; null where it isn't theirs there.
  String? addressOn(WalletChain chain) => core.walletCardAddress(address: address, chains: chains, chain: chain.id);

  @override
  String get words => WalletCard._write(core.CardKind.address, address: address, chains: chains);

  List<core.WalletReceiving> get _on => core.walletReceiving(chains);

  /// The network named by the address card.
  String get chainWords => _on.map((it) => it.name).join(' and ');

  /// What each network accepts at this address.
  String get receiveWords {
    String coins(List<String> symbols) => symbols.length < 3
        ? symbols.join(' and ')
        : '${symbols.take(symbols.length - 1).join(', ')} and ${symbols.last}';
    return [for (final chain in _on) '${coins(chain.symbols)} on ${chain.name}'].join(' · ');
  }

  @override
  bool operator ==(Object other) => other is WalletAddress && other.address == address && listEquals(other.chains, chains);
  @override
  int get hashCode => Object.hash(address, Object.hashAll(chains));
}

/// Coins that someone says they sent.
class WalletPayment extends WalletCard {
  const WalletPayment({required this.asset, required this.value, required this.to, required this.tx, this.note = '', this.request, required this.words, required this.claim});
  final WalletAsset asset;
  final BigInt value;
  final String to;

  /// The transfer's hash.
  final String tx;
  final String note;

  /// The request it pays ([WalletRequest.id]), where it pays one.
  final String? request;
  @override
  final String words;

  /// What it claims: two cards that say the same of the same transfer are one claim.
  final String claim;

  WalletChain get chain => asset.chain;

  /// "0.05 MON on Monad".
  String get label => asset.amount(value);

  /// A note as it is sent: in one line, and no longer than [walletNoteMost].
  static String tidyNote(String note) => core.cardNote(note);
}

/// Asking a friend to send an amount to one's own address. The payment that answers it names it.
class WalletRequest extends WalletCard {
  const WalletRequest({required this.asset, required this.value, required this.to, required this.id, this.note = ''});
  final WalletAsset asset;
  final BigInt value;
  final String to;

  /// 16 hex digits, made up afresh.
  final String id;
  final String note;

  static String newId() => core.walletRequestId();

  /// "25 USDC on Monad".
  String get label => asset.amount(value);
  @override
  String get words => WalletCard._write(core.CardKind.request, address: to, asset: asset, value: value, note: note, request: id);

  /// Whether [body] is a payment for just this.
  bool isPaidBy(String body) => core.paysRequest(words, body);
}
