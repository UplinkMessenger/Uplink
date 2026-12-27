/// Sending coins to a friend from a chat with them (on Monad alone since 2026-12-10): the page it is done from. The
/// transfer itself is asked of the person's own wallet (lib/wallet/wallet.dart); the card that says so is
/// lib/ui/wallet/wallet_cards.dart.
///
/// The page goes one way. It needs a wallet connected here, and the friend's address, which only the friend gives
/// (an address card in this chat: lib/wallet/pay_card.dart): with neither it offers the way to each. Then a chain the
/// friend's address is good on and this wallet has an account on, an amount, and a note. Send asks once more with the
/// amount, the name and the whole address, since coins sent can't be taken back; then the wallet is asked, and the
/// page waits while the person approves it there. Approved, the card is written into the chat and the page closes.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show FilteringTextInputFormatter, TextCapitalization, TextInputType;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../common/boned.dart';
import '../../analytics/analytics.dart';
import '../../art/app_icon.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../wallet/chains.dart';
import '../../wallet/pay_card.dart';
import '../../wallet/payments.dart' show WalletBook;
import '../../wallet/wallet.dart';
import '../common/common.dart';
import '../motion/motion.dart';
import 'coin_icon.dart';
import 'own_approve.dart';
import 'wallet_screen.dart';

class SendCoinsScreen extends StatefulWidget implements UsagePage {
  const SendCoinsScreen({super.key, required this.friend, required this.name, required this.address, required this.write, this.wallet, this.book, this.paying});

  /// The friend's Uplink id, which their address is kept under, what they are called here, and the conversation with
  /// them ("@maya").
  final String friend;
  final String name;
  final String address;

  /// Sends words into the conversation; true where they went.
  final Future<bool> Function(String words) write;

  /// For a test; the app's own otherwise.
  final Wallet? wallet;
  final WalletBook? book;

  /// The friend's request this pays, where it pays one: what, how much and where are its own, and only the note is
  /// left to choose. Its address is the friend's word in the chat, as an address card's is.
  final WalletRequest? paying;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'wallet/send';

  @override
  State<SendCoinsScreen> createState() => _SendCoinsScreenState();
}

class _SendCoinsScreenState extends State<SendCoinsScreen> with WidgetsBindingObserver, WalletAttending<SendCoinsScreen>, WalletBalances<SendCoinsScreen>, CoinSending<SendCoinsScreen> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  WalletAsset? _chosen;
  bool _asking = false;

  late WalletBook _observedBook;

  @override
  Wallet get wallet => widget.wallet ?? Wallet.instance;
  WalletBook get _book => widget.book ?? wallet.book;

  @override
  void initState() {
    super.initState();
    final paying = widget.paying;
    if (paying != null) {
      _chosen = paying.asset;
      _amount.text = coinsWords(paying.value, places: paying.asset.places);
    }
    _amount.addListener(edited);
    _note.addListener(edited);
    _observedBook = _book..addListener(walletChanged);
    attendWallet();
  }

  @override
  void didUpdateWidget(SendCoinsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(_book, _observedBook)) {
      _observedBook.removeListener(walletChanged);
      _observedBook = _book..addListener(walletChanged);
    }
  }

  @override
  void dispose() {
    _observedBook.removeListener(walletChanged);
    leaveWallet();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  WalletAddress? get _theirs {
    final paying = widget.paying;
    return paying != null ? WalletAddress(address: paying.to, chains: [paying.asset.chain.id]) : _book.of(widget.friend)?.card;
  }

  core.WalletPage get _page => core.walletPage((
    chains: [for (final chain in wallet.chains) chain.id],
    theirs: _theirs?.chains ?? const [],
    coins: [for (final coin in _available) coin.id],
    chosen: _chosen?.id,
    requested: widget.paying?.asset.id,
    deposit: null,
    own: wallet.usingOwn,
    loaded: true,
    onChain: false,
    spends: false,
  ));
  Iterable<WalletAsset> get _available => wallet.chains.expand(wallet.assetsOn);
  List<WalletChain> get _chains {
    final page = _page;
    return wallet.chains.where((it) => page.chains.contains(it.id)).toList();
  }

  List<WalletAsset> get _assets {
    final page = _page;
    return _available.where((it) => page.coins.contains(it.id)).toList();
  }

  WalletAsset? get _asset {
    final chosen = _page.chosen;
    return _available.where((it) => it.id == chosen).firstOrNull;
  }

  core.PayReview _review(WalletAsset asset, String to, BigInt value) => (
    coin: asset.id,
    amount: '$value',
    from: wallet.addressOn(asset.chain) ?? '',
    to: to,
    friend: widget.friend,
    chat: widget.address,
    request: widget.paying?.id,
    note: _note.text,
  );

  /// What is typed, as the amount that goes, or why it can't.
  core.Typed? get _typed => switch (_asset) {
    final asset? => core.paymentAmount(coin: asset.id, typed: _amount.text, held: balanceFor(asset).held?.toString()),
    _ => null,
  };
  BigInt? get _value => switch (_typed?.it) { final it? => BigInt.parse(it), _ => null };

  /// Why Send can't be pressed yet, in words under it; null where it can.
  String? get _why {
    final asset = _asset;
    if (asset == null) return 'Choose what to send.';
    return switch (_typed!.no) {
      null => null,
      core.MoneyNo.noAmount => 'Say how much to send.',
      core.MoneyNo.tooMuch => 'Your wallet holds about ${coinsAbout(balanceFor(asset).held!, places: asset.places, most: asset.places < 4 ? asset.places : 4)} ${asset.label}.',
      _ when asset.places < 18 => 'That isn\'t an amount. Write it like 25 or 2.50, with at most ${asset.places} decimals.',
      _ => 'That isn\'t an amount. Write it like 0.05.',
    };
  }

  void _ask() {
    final asset = _asset, v = _value, theirs = _theirs;
    if (_why != null || asset == null || v == null || theirs == null || sending) return;
    // The built-in wallet asks on its own sheet, with the fee, once the transfer is worked out (own_approve.dart).
    if (wallet.usingOwn) {
      unawaited(_send(asset, v, theirs.addressOn(asset.chain)!));
      return;
    }
    final other = asset.native ? null : _alike(asset).firstOrNull;
    final source = wallet, session = wallet.session;
    final to = theirs.addressOn(asset.chain)!;
    final payment = _review(asset, to, v);
    // Asked once more, with the amount and its network, the name and the whole address: coins sent are the friend's
    // from then on, and USDC sent on one network does not arrive on the other.
    showChoices(
      context,
      title:
          'Send ${asset.amount(v)} to ${widget.name}? It goes to ${theirs.addressOn(asset.chain)} on ${asset.chain.name}${other == null ? '' : ', as ${asset.label}, not ${other.label}'}, and can\'t be taken back.',
      choices: [
        Choice('Send ${asset.amount(v)}', Lucide.send, () {
          if (!mounted || sending) return;
          final current = _asset;
          if (current == null ||
              !core.payCheck(
                shown: payment,
                current: _review(current, _theirs?.addressOn(current.chain) ?? '', _value ?? BigInt.zero),
                sameSession: identical(wallet, source) && session == wallet.session,
                ready: wallet.ready,
                own: wallet.usingOwn,
                valid: _why == null,
              )) {
            toast(context, 'The wallet or transfer changed. Review it again.'.t);
            return;
          }
          unawaited(_send(asset, v, to));
        }),
      ],
    );
  }

  Future<void> _send(WalletAsset asset, BigInt value, String to) {
    final asked = widget;
    return sendCoins(
      () => wallet.send(asset: asset, to: to, value: value, address: asked.address, note: _note.text, request: asked.paying?.id, approve: (q) => approveOwnSend(context, q, name: asked.name)),
      (sent) {
        if (widget.friend != asked.friend || widget.address != asked.address || widget.paying?.id != asked.paying?.id) {
          return setState(() => sending = false);
        }
        // The coins went and the message that says so didn't: said as it is, so nobody sends them a second time.
        if (sent.written) sendOver(context, from: Places.sending, to: Places.money(sent.hash), color: context.tokens.online, child: CoinIcon(asset, size: 28));
        final what = asset.amount(value);
        toast(context, sent.written ? 'Sent $what to ${widget.name}' : '$what went to ${widget.name}, but the card couldn\'t be put in the chat. Tell them yourself.');
        Navigator.of(context).pop();
      },
    );
  }

  Future<void> _askForAddress() async {
    if (_asking) return;
    setState(() => _asking = true);
    var sent = false;
    try {
      sent = await widget.write(const WalletAsk().words);
    } catch (_) {}
    if (!mounted) return;
    setState(() => _asking = false);
    toast(context, sent ? 'Asked ${widget.name} for a wallet address' : 'Couldn\'t ask ${widget.name}. Check your connection and try again.');
    if (sent) Navigator.of(context).pop();
  }

  List<Widget> _noWallet(Tokens t) => [
        PaneSection(title: 'First, a wallet', description: Text('Coins are sent from a wallet of your own. Uplink holds none.'.t), children: [
          SettingRow(
            key: const ValueKey('send-coins-connect'),
            icon: AppIcon(LucideMore.circleDollarSign, size: 18),
            label: 'Connect a wallet',
            hint: Text(wallet.setUp ? 'MetaMask, Phantom, Rainbow, Trust Wallet and others, over WalletConnect.'.t : 'Not available in this build of Uplink.'.t),
            onPress: () => push<void>(context, (_) => WalletScreen(wallet: widget.wallet)),
          ),
        ]),
      ];

  List<Widget> _noAddress(Tokens t) => [
        PaneSection(
          title: 'Where to send',
          description: Text('${widget.name} hasn\'t shared a wallet address with you here. An address is only ever taken from ${widget.name}, in this chat, never typed or looked up.'),
          children: [
            SettingRow(
              key: const ValueKey('send-coins-ask'),
              icon: AppIcon(LucideMore.messageCircle, size: 18),
              label: _asking ? 'Asking…' : 'Ask ${widget.name} for it',
              hint: Text('A message in the chat. ${widget.name} answers it with a press, and then you can send.'),
              disabled: _asking,
              onPress: _asking ? null : () => unawaited(_askForAddress()),
            ),
          ],
        ),
      ];

  List<Widget> _form(Tokens t, WalletAddress theirs) {
    final gap = SizedBox(height: t.space(5));
    final chains = _chains;
    final asset = _asset;
    final v = _value;
    final why = _why;
    final holds = asset == null ? null : balanceFor(asset).held;
    final own = wallet.usingOwn;
    final walletName = own ? 'your Uplink wallet' : wallet.walletName;
    return [
      PaneSection(title: 'To', children: [
        SettingRow(
          key: const ValueKey('send-coins-to'),
          icon: AppIcon(Lucide.circleUser, size: 18),
          label: widget.name,
          hint: Text(theirs.address, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'), mono: true)),
        ),
      ]),
      gap,
      if (chains.isEmpty)
        PaneSection(title: 'On', children: [
          SettingRow(
            key: const ValueKey('send-coins-no-chain'),
            icon: AppIcon(Lucide.circleAlert, size: 18),
            label: 'No chain in common',
            hint: Text(own ? '${widget.name}\'s address is for ${theirs.chainWords}. Your Uplink wallet is on ${OwnChain.chain.name} alone, with MON and Stardust: connect another wallet to send there.' : '${widget.name}\'s address is for ${theirs.chainWords}, and $walletName shared no account there. Connect your wallet again with that network switched on.'),
          ),
        ])
      else ...[
        // What to send, network by network: each asset named with its network and drawn under it, so the one meant is
        // the one chosen.
        for (final c in chains) ...[
          PaneSection(
            title: 'On ${c.name}',
            children: [
              for (final a in _assets.where((asset) => asset.chain == c))
                SettingRow(
                  key: ValueKey('send-coins-asset-${a.id}'),
                  icon: CoinIcon(a, size: 22),
                  label: a.native ? a.symbol : a.label,
                  hint: Text(a.native ? '${c.name}\'s own coin' : _tokenHint(a)),
                  control: Pick(checked: a == asset, label: 'Send ${a.label}', disabled: sending, onPress: () => setState(() => _chosen = a)),
                ),
            ],
          ),
          SizedBox(height: t.space(3)),
        ],
        SizedBox(height: t.space(2)),
        PaneSection(
          title: 'How much ${asset!.label}',
          footer: Text(
            '${holds == null ? '' : 'Your wallet holds about ${coinsAbout(holds, places: asset.places, most: asset.places < 4 ? asset.places : 4)} ${asset.label}. '}${own ? 'The network\'s fee is paid in MON, and shown before anything is sent.' : asset.native ? 'Your wallet adds the network\'s fee.' : 'Your wallet pays the network\'s fee in ${WalletAsset.nativeOf(asset.chain).symbol}, so it needs a little ${WalletAsset.nativeOf(asset.chain).symbol} too.'}',
            key: const ValueKey('send-coins-holds'),
          ),
          children: [
            SettingRowBox(
              child: GlacierInput(
                key: const ValueKey('send-coins-amount'),
                controller: _amount,
                placeholder: asset.native ? '0.05' : '25',
                ariaLabel: 'How much ${asset.label}',
                autoFocus: true,
                inputMode: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9.,]'))],
                maxLength: 40,
                disabled: sending || widget.paying != null,
              ),
            ),
          ],
        ),
        gap,
        PaneSection(title: 'A note, if you like', children: [
          SettingRowBox(
            child: GlacierInput(
              key: const ValueKey('send-coins-note'),
              controller: _note,
              placeholder: 'For the pizza'.t,
              ariaLabel: 'A note',
              autoCapitalize: TextCapitalization.sentences,
              maxLength: walletNoteMost,
              disabled: sending,
            ),
          ),
        ]),
        gap,
        PaneSection(children: [
          SettingRow(
            key: const ValueKey('send-coins-send'),
            icon: Leaving(id: Places.sending, child: AppIcon(Lucide.send, size: 18)),
            label: sending ? (own ? 'Sending…' : 'Waiting for $walletName…') : (why == null && v != null ? 'Send ${asset.amount(v)} to ${widget.name}' : 'Send'),
            hint: Text(
              sending
                  ? (own ? 'Working out the fee, then asking you to approve it.' : (wallet.onPhone ? 'Approve it in $walletName, then come back here.' : 'Approve it in $walletName on your phone.'))
                  : (problem ?? why ?? (own ? 'You see whom it goes to, how much and the fee, and approve it here. A card in the chat tells ${widget.name}.' : 'Your wallet shows the transfer and asks you to approve it. A card in the chat tells ${widget.name}.')),
              key: const ValueKey('send-coins-hint'),
              style: unsure && !sending ? pageText(t, t.fontSize('sm'), color: t.color('app-ink'), weight: 'semibold', height: 1.4) : null,
            ),
            disabled: why != null || sending,
            onPress: why == null && !sending ? _ask : null,
          ),
          if (sending && wallet.walletLink != null)
            SettingRow(key: const ValueKey('send-coins-open'), icon: AppIcon(Lucide.externalLink, size: 18), label: 'Open $walletName', onPress: () => unawaited(wallet.openWallet())),
          if (sending && !own)
            SettingRow(
              key: const ValueKey('send-coins-stop'),
              icon: AppIcon(Lucide.x, size: 18),
              label: 'Stop waiting',
              hint: Text('The request stays in your wallet for five minutes. Approved there, it still sends, and its card is still put in the chat.'.t),
              onPress: wallet.stopWaiting,
            ),
        ]),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final theirs = _theirs;
    return GhostPage(
      title: widget.paying == null ? 'Send coins' : 'Pay ${widget.name}',
      body: SettingsPaneScope(
        finder: SettingsFinder(),
        child: LayoutBuilder(builder: (context, box) {
          final side = math.max(t.space(4), (box.maxWidth - 640) / 2);
          return ListView(padding: EdgeInsetsDirectional.fromSTEB(side, t.space(3), side, t.space(8) + MediaQuery.paddingOf(context).bottom), children: [
            if (!wallet.loaded) PaneSection(title: 'On ${OwnChain.chain.name}', children: BonedRow.many(2, icon: CoinIcon(WalletAsset.nativeOf(OwnChain.chain), size: 22), label: 8, hint: 24, control: Pick(checked: false, label: '', onPress: () {}), said: 'Loading…'.t)) else if (!wallet.ready) ..._noWallet(t) else if (theirs == null) ..._noAddress(t) else ..._form(t, theirs),
          ]);
        }),
      ),
    );
  }
}

/// The same token on other networks.
Iterable<WalletAsset> _alike(WalletAsset a) => WalletAsset.known.where((it) => it.symbol == a.symbol && it.chain != a.chain);

/// The hint under a token to send: what it is and on which network, and, where the same token is offered on another
/// network too, that it is not that one.
String _tokenHint(WalletAsset a) {
  final others = [for (final it in _alike(a)) it.label];
  return '${a.name} on ${a.chain.name}.${others.isEmpty ? '' : ' Not the same as ${others.join(', ')}.'}';
}
