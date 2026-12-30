/// The Wallet plugin's own page: connecting a wallet, what is connected, and letting go of it. What a connection is and
/// where it is kept is lib/wallet/wallet.dart; here it is drawn.
///
/// Connecting shows the pairing's address three ways: as a QR code (a wallet on another device scans it: how a
/// computer is connected), as a link to copy (any wallet takes one pasted into its WalletConnect field), and, on a
/// phone, by the name of a wallet that opens such a link itself. The page waits; the wallet's approval turns it into
/// the connected page by itself.
///
/// With an account on this device, the page is first the built-in wallet's (lib/wallet/own_wallet.dart): its
/// address on its chain (OwnChain: Monad's testnet for now), as text and as a QR code, what it holds of MON and Stardust, how to put MON in it, and connecting
/// another wallet instead.
///
/// Stardust is shown with a way to the chain's explorer: the Uplink wallet's Stardust row opens its Stardust there,
/// and with another wallet connected the page still shows the Stardust of the wallet linked to the account, with the
/// explorer's rows
/// (lib/ui/wallet/stardust_links.dart). Off an iPhone, as the explorer's rows always were.
library;

import 'dart:async';
import 'package:uplink_core/uplink_core.dart' as core;

import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../common/boned.dart';
import '../../analytics/analytics.dart';
import '../../art/app_icon.dart';
import '../../desktop/ui/qr.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../me/me.dart' show Me;
import '../../sms.dart' show Sms;
import '../../stardust/stardust_here.dart';
import '../../stardust/stardust_chain.dart';
import '../../wallet/chains.dart';
import '../../wallet/username_chain.dart';
import '../../wallet/wallet.dart';
import '../common/common.dart';
import '../people/username_payment.dart' show MainnetFunds;
import '../../store_build.dart';
import 'coin_icon.dart';
import 'stardust_links.dart';
import 'stardust_move.dart';
import '../circles/circle_paid.dart' show PostBalancesSection;
import '../dialup/bevel.dart' show isBevelChrome;
import '../settings/settings.dart' show settingsWaiting;

/// Copies [text] and says [said].
Future<void> walletCopy(BuildContext context, String text, String said) => copyWithFeedback(context, text, said);

/// What [c] receives and what an exchange calls it: the wallet's page and the wallet page's Deposit say it alike.
String walletReceiveWords(WalletChain c) => 'MON, and USDC on Monad. From an exchange, withdraw to your address on the network called Monad. If it isn\'t offered there, the exchange can\'t send to Monad.'.t;

/// How MON gets into the Uplink wallet: the testnet's faucet where it is on Monad's testnet ([test]), else an exchange.
String ownFundWords({required bool test}) => test
    ? 'Get free test MON at faucet.monad.xyz. Mainnet uses the same address and a separate balance.'.t
    : 'From an exchange or another wallet, on the network called Monad. Coins sent on any other network don\'t arrive here. A little MON is enough for many transfers.'.t;

/// Keeps the wallet's line up while a page that uses it is open, and hears what the wallet said as the app comes back
/// to the front (the person was away in their wallet, approving).
mixin WalletAttending<T extends StatefulWidget> on State<T> implements WidgetsBindingObserver {
  Wallet get wallet;
  late Wallet _attended;

  void walletChanged() {
    if (mounted) setState(() {});
  }

  void attendWallet() {
    _attended = wallet;
    _attended.hold();
    wallet.addListener(walletChanged);
    WidgetsBinding.instance.addObserver(this);
    unawaited(wallet.wake());
  }

  void leaveWallet() {
    WidgetsBinding.instance.removeObserver(this);
    _attended.removeListener(walletChanged);
    _attended.release();
  }

  @override
  void didUpdateWidget(T oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(wallet, _attended)) return;
    leaveWallet();
    attendWallet();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(wallet.wake());
  }
}

/// Keep one read per asset. Refreshing or selecting another address replaces
/// the entry, so a previous request cannot publish into the current view.
mixin WalletBalances<T extends StatefulWidget> on State<T>, WalletAttending<T> {
  final _balances = <String, _BalanceRead>{};
  String? get hardwareAddress => null;

  void clearBalances() => _balances.clear();

  ({bool read, BigInt? held}) balanceFor(WalletAsset asset) {
    if (!wallet.loaded && hardwareAddress==null) return (read: false, held: null);
    final address = hardwareAddress ?? (wallet.usingOwn && asset == WalletAsset.mon ? wallet.own?.address : wallet.addressOn(asset.chain));
    final cached = _balances[asset.id];
    if (cached != null && identical(cached.wallet, wallet) && cached.address == address) return cached.result;
    final entry = _balances[asset.id] = _BalanceRead(wallet, address);
    unawaited(_readBalance(asset, entry));
    return entry.result;
  }

  Future<void> _readBalance(WalletAsset asset, _BalanceRead entry) async {
    BigInt? value;
    try {
      value = (hardwareAddress!=null || wallet.usingOwn) && asset == WalletAsset.mon && entry.address != null
          ? await UsernameChain.mainnetBalance(entry.address!)
          : await wallet.balance(asset.chain, asset: asset.native ? null : asset);
    } catch (_) {
      // Display the same unavailable state as a null result.
    }
    if (mounted && identical(_balances[asset.id], entry)) {
      setState(() => entry.result = (read: true, held: value));
    }
  }
}

/// A page that coins are sent from, one transfer after another.
mixin CoinSending<T extends StatefulWidget> on State<T>, WalletAttending<T> {
  bool sending = false;

  /// Why the last try didn't go, until something is changed. [unsure]: it isn't known whether the coins went.
  String? problem;
  bool unsure = false;

  /// The request this page last opened the wallet for, so it is opened once a request and not at every redraw.
  int? _openedFor;
  bool get openPeerOnRequest => true;

  @override
  void walletChanged() {
    // On a phone a connected wallet is another app: brought to the front once the request has reached the relay.
    final asking = wallet.asking;
    if (mounted && sending && openPeerOnRequest && asking != null && asking != _openedFor) {
      _openedFor = asking;
      unawaited(wallet.openWallet());
    }
    super.walletChanged();
  }

  /// What is to be sent was changed: what was said of the last try is about another transfer.
  void edited() {
    if (!mounted) return;
    setState(() {
      if (sending) return;
      problem = null;
      unsure = false;
    });
  }

  /// Has [send] done, and [sent] once the coins went.
  Future<void> sendCoins(Future<({String hash, bool written})> Function() send, void Function(({String hash, bool written}) it) sent) async {
    if (sending) return;
    void say(bool isSending, String? why, bool isUnsure) {
      if (!mounted) return;
      setState(() {
        sending = isSending;
        problem = why;
        unsure = isUnsure;
      });
    }

    say(true, null, false);

    try {
      final it = await send();
      HapticFeedback.lightImpact();
      if (mounted) sent(it);
    } on WalletError catch (e) {
      say(false, e.message, e.unsure);
    } catch (_) {
      say(false, 'That didn\'t work. Look in your wallet before sending again.'.t, true);
    }
  }
}

class _BalanceRead {
  _BalanceRead(this.wallet, this.address);
  final Wallet wallet;
  final String? address;
  ({bool read, BigInt? held}) result = (read: false, held: null);
}

class WalletScreen extends StatefulWidget implements UsagePage {
  const WalletScreen({super.key, this.wallet, this.pane = false, this.open});

  /// Drawn inside Settings › Wallet's pane:
  /// the same rows, with no page of its own around them.
  final bool pane;

  /// For a test; the app's own otherwise.
  final Wallet? wallet;

  /// Opens a page of the chain's explorer; the browser unless a test says.
  final OpenUrl? open;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'wallet';

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> with WidgetsBindingObserver, WalletAttending<WalletScreen>, WalletBalances<WalletScreen> {
  @override
  Wallet get wallet => widget.wallet ?? Wallet.instance;

  @override
  void initState() {
    super.initState();
    attendWallet();
    // The relay's word on Stardust on chain comes with the souls message: the balance shown follows it.
    Me.instance.addListener(walletChanged);
  }

  @override
  void dispose() {
    Me.instance.removeListener(walletChanged);
    leaveWallet();
    // A pairing nobody is looking at is given up: its address is no longer on any screen. After this page has stopped
    // listening, since giving it up is told to whoever listens.
    wallet.cancelConnecting();
    super.dispose();
  }

  void _readAgain() {
    if (mounted) setState(clearBalances);
  }

  Widget _held(Tokens t, WalletAsset a) {
    final balance = balanceFor(a);
    final h = balance.held;
    final style = pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink-2'));
    if (!balance.read) return BonedText('0.2500 ${a.symbol}', label: null, style: style);
    if (h == null) return Text('Couldn\'t read'.t, style: style);
    return Text('${coinsAbout(h, places: a.places, most: 4)} ${a.symbol}', key: ValueKey('wallet-own-held-${a.id}'), style: style);
  }

  void _go(String url) => unawaited((widget.open ?? Sms.instance.openLink)(url));

  /// [value] with the mark of a page that opens in the browser after it.
  Widget _toExplorer(Tokens t, Widget value) => Row(mainAxisSize: MainAxisSize.min, children: [Flexible(child: value), SizedBox(width: t.space(2)), AppIcon(Lucide.externalLink, size: 16, color: t.color('app-ink-3'))]);

  /// The built-in wallet's page: its address, what it holds, how to fund it, and another wallet instead.
  List<Widget> _own(Tokens t) {
    final own = wallet.own!;
    final address = own.address;
    final mono = pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'), mono: true);
    final other = wallet.session;
    final stardust = WalletAsset.stardust;
    final v2 = Me.instance.chain;
    final chain = OwnChain.chain, mon = WalletAsset.nativeOf(chain);
    final page = core.walletPage((
      chains: [chain.id], theirs: null, coins: [mon.id, stardust.id], chosen: null, requested: null, deposit: null,
      own: true, loaded: wallet.loaded, onChain: v2 != null, spends: StardustHere.spends,
    ));
    final test = page.test;
    final held = balanceFor(mon);
    // This wallet's Stardust on the explorer, where Stardust is on the chain: off an iPhone (StardustHere), as the
    // explorer's rows always were.
    final explorer = StardustHere.spends ? StardustChain.holdingsPage(address) : null;
    // Stardust v2's, as the relay says this wallet holds it; the explorer only where this is the wallet linked.
    final v2Here = v2?.wallet != null && sameAddress(v2!.wallet!, address), v2Page = v2Here ? explorer : null;
    // Another wallet linked to the account (a WalletConnect one): the account's Stardust is that wallet's, shown on its
    // page and the Stardust page, and none of it on this one.
    final linkedElsewhere = v2?.wallet != null && !v2Here;
    final v2Held = Text(v2Here ? '${v2.balance} SDUST' : '—', key: const ValueKey('wallet-own-held-stardust-v2'), style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink-2')));
    return [
      PaneSection(
        title: 'Your Uplink wallet',
        description: Text('Made from your account, so there is nothing to install: the same wallet on every device signed in to it. It is on {network} alone, for MON, which pays each transfer\'s fee, and Stardust.'.tf({'network': chain.name})),
        footer: const Tr('Its key is made from your account\'s recovery words and never leaves this device. Anyone with your recovery words has this wallet too, so keep them safe. Nothing is sent until you approve it here.', key: ValueKey('wallet-own-keys')),
        children: [
          SettingRow(
            key: const ValueKey('wallet-own-address'),
            icon: NetworkIcon(OwnChain.chain, size: 22),
            label: 'Your address on {network}'.tf({'network': OwnChain.chain.name}),
            // An address reads left to right in every language.
            hint: Directionality(textDirection: TextDirection.ltr, child: Text(address, style: mono)),
            value: const Tr('Copy'),
            onPress: () => walletCopy(context, address, 'Address copied'.t),
          ),
          SettingRowBox(
            child: Center(child: Padding(padding: EdgeInsets.symmetric(vertical: t.space(2)), child: QrView(key: const ValueKey('wallet-own-qr'), data: address, size: 184, radius: isBevelChrome(t) ? 0 : 14, label: 'Your wallet address, as a QR code'))),
          ),
          SettingRow(
            key: const ValueKey('wallet-own-mon'),
            icon: CoinIcon(mon, size: 22),
            label: 'MON',
            hint: Text(ownFundWords(test: test)),
            value: _held(t, mon),
            // Pressed to read it again, only where it couldn't be read.
            onPress: held.read && held.held == null ? _readAgain : null,
          ),
          // Stardust v2, where the chain is the only ledger: the token the relay names, as it says this wallet holds it.
          // There is nothing to withdraw or deposit: it is in the wallet already.
          if (linkedElsewhere)
            const SizedBox.shrink()
          else if (v2Here)
            SettingRow(
              key: const ValueKey('wallet-own-stardust'),
              icon: const StardustIcon(),
              label: 'Stardust',
              value: v2Page == null ? v2Held : _toExplorer(t, v2Held),
              onPress: v2Page == null ? null : () => _go(v2Page),
            )
          else if (v2 == null) ...[
            SettingRow(
              key: const ValueKey('wallet-own-stardust'),
              icon: const StardustIcon(),
              label: 'Stardust',
              value: explorer == null ? _held(t, stardust) : _toExplorer(t, _held(t, stardust)),
              onPress: explorer == null ? _readAgain : () => _go(explorer),
            ),
            // Not on an iPhone at first: Stardust moved in and out as a token is kept off it for the App Store's rules on
            // in-app currency (docs/payments/stardust-token.md).
            if (page.moves) ...[
              SettingRow(
                key: const ValueKey('wallet-own-withdraw'),
                icon: AppIcon(Lucide.arrowDownToLine, size: 18),
                label: 'Withdraw Stardust from Uplink',
                hint: const Tr('Your Stardust in the app, as tokens in this wallet.'),
                onPress: () => unawaited(push(context, (_) => const StardustMoveScreen(deposit: false)).then((_) => _readAgain())),
              ),
              SettingRow(
                key: const ValueKey('wallet-own-deposit'),
                icon: AppIcon(Lucide.arrowUpToLine, size: 18),
                label: 'Deposit Stardust into Uplink',
                hint: const Tr('Tokens in this wallet, back as Stardust to spend in the app.'),
                onPress: () => unawaited(push(context, (_) => const StardustMoveScreen(deposit: true)).then((_) => _readAgain())),
              ),
            ],
          ] else
            SettingRow(
              key: const ValueKey('wallet-own-stardust'),
              icon: const StardustIcon(),
              label: 'Stardust',
              hint: const Tr('No wallet is linked to your account yet.'),
              value: v2Held,
            ),
        ],
      ),
      // Stardust put aside for posts in paid circles, and taking it back (lib/ui/circles/circle_paid.dart).
      const PostBalancesSection(),
      // The token, the bridge and this wallet's Stardust on the explorer: off an iPhone, as moving Stardust is.
      if (explorer != null && !linkedElsewhere) ...[SizedBox(height: t.space(5)), StardustChainLinks(address: address, open: widget.open)],
      SizedBox(height: t.space(5)),
      if (test && !StoreBuild.on && !widget.pane) ...[
        MainnetFunds(key: ValueKey(address), address: address, showAddress: false),
        SizedBox(height: t.space(5)),
      ],
      PaneSection(
        title: 'Another wallet',
        footer: wallet.connectProblem == null ? null : Text(wallet.connectProblem!, key: const ValueKey('wallet-problem')),
        children: [
          if (other != null)
            SettingRow(key: const ValueKey('wallet-use-other'), icon: AppIcon(LucideMore.wallet, size: 18), label: 'Use {wallet} instead'.tf({'wallet': other.name}), hint: const Tr('It stays connected. You can come back to your Uplink wallet whenever you like.'), onPress: () => unawaited(wallet.useOwn(false)))
          else if (wallet.setUp)
            SettingRow(key: const ValueKey('wallet-connect'), icon: AppIcon(LucideMore.wallet, size: 18), label: 'Connect another wallet', hint: const Tr('MetaMask, Phantom, Rainbow and others, over WalletConnect. While it is connected, it is used in place of your Uplink wallet.'), onPress: () => unawaited(wallet.startConnecting()))
          else
            SettingRow(key: const ValueKey('wallet-not-set-up'), icon: AppIcon(Lucide.circleAlert, size: 18), label: 'Not available here', hint: const Tr('This build of Uplink can\'t connect another wallet. Your Uplink wallet works without one.')),
        ],
      ),
    ];
  }

  void _disconnect() {
    final name = wallet.session?.name ?? 'the wallet';
    showChoices(context, title: 'Disconnect $name? You can connect it again whenever you like.', choices: [
      Choice('Disconnect', Lucide.unlink, () => unawaited(wallet.disconnect()), danger: true),
    ]);
  }

  Future<void> _openIn(WalletApp app, String uri) async {
    final opened = await wallet.openIn(app, uri);
    if (!opened && mounted) toast(context, 'Couldn\'t open ${app.name}. Copy the link and paste it in your wallet instead.');
  }

  List<Widget> _connected(Tokens t) {
    final s = wallet.session!;
    final host = Uri.tryParse(s.url)?.host ?? '';
    return [
      PaneSection(title: 'Connected wallet', footer: const Tr('Uplink never holds your keys or your coins. Every transfer is shown and approved in your wallet.'), children: [
        SettingRow(key: const ValueKey('wallet-connected'), icon: AppIcon(Lucide.circleCheck, size: 18), label: s.name, hint: host.isEmpty ? null : Text(host)),
        for (final chain in WalletChain.all)
          if (wallet.addressOn(chain) case final address?)
            SettingRow(
              key: ValueKey('wallet-address-${chain.id}'),
              icon: NetworkIcon(chain, size: 22),
              label: chain.name,
              hint: Text(address, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'), mono: true)),
              value: const Tr('Copy'),
              onPress: () => walletCopy(context, address, 'Address copied'),
            )
          else
            SettingRow(key: ValueKey('wallet-address-${chain.id}'), icon: AppIcon(Lucide.circleDashed, size: 18), label: chain.name, hint: Text('${s.name} shared no account on ${chain.name}. Connect it again with ${chain.name} switched on to send there.')),
      ]),
      SizedBox(height: t.space(5)),
      ..._receiving(t),
      ..._stardust(t),
      PaneSection(children: [
        if (wallet.own != null)
          SettingRow(key: const ValueKey('wallet-use-own'), icon: AppIcon(LucideMore.wallet, size: 18), label: 'Use your Uplink wallet instead', hint: Text('The one made from your account, on {network}. This wallet stays connected.'.tf({'network': OwnChain.chain.name})), onPress: () => unawaited(wallet.useOwn(true))),
        SettingRow(key: const ValueKey('wallet-disconnect'), icon: AppIcon(Lucide.unlink, size: 18), label: 'Disconnect', labelColor: t.danger, hint: const Tr('Ends the connection here and in your wallet.'), onPress: _disconnect),
      ]),
    ];
  }

  /// With another wallet connected, the account's Stardust: what the wallet linked to it holds, and the explorer's rows
  /// for it, the token and the bridge. The linked wallet is the one Stardust is in, whichever is connected here; with
  /// none linked yet, the connected wallet's own Stardust on the explorer. Off an iPhone, as on the Uplink wallet's page.
  List<Widget> _stardust(Tokens t) {
    final v2 = Me.instance.chain;
    if (!StardustHere.spends) return const [];
    final linked = v2?.wallet;
    final address = linked == null ? _address : (readAddress(linked) ?? linked);
    return [
      StardustChainLinks(address: address, held: linked == null ? null : '${v2!.balance} SDUST', open: widget.open),
      SizedBox(height: t.space(5)),
    ];
  }

  /// The wallet's address on Monad; null with none.
  String? get _address {
    final c = wallet.chains.firstOrNull;
    return c == null ? null : wallet.addressOn(c);
  }

  /// How to receive: what
  /// the address receives and what an exchange calls the network, and under it that only Monad's coins arrive.
  List<Widget> _receiving(Tokens t) {
    final chains = wallet.chains;
    if (chains.isEmpty) return const [];
    return [
      PaneSection(
        title: 'How to receive',
        footer: const Tr(
          'Only coins sent on the network called Monad arrive here. USDC sent on any other network stays there and never shows up as USDC on Monad. Tell whoever sends to you to choose Monad when they send.',
          key: ValueKey('wallet-receive-note'),
        ),
        children: [
          for (final c in chains)
            SettingRow(
              key: ValueKey('wallet-receive-${c.id}'),
              icon: NetworkIcon(c, size: 22),
              label: 'On ${c.name}: ${[for (final a in WalletAsset.on(c)) a.symbol].join(' and ')}',
              hint: Text(walletReceiveWords(c)),
              value: const Tr('Copy'),
              onPress: () => walletCopy(context, wallet.addressOn(c)!, 'Address copied'),
            ),
        ],
      ),
      SizedBox(height: t.space(5)),
    ];
  }

  List<Widget> _connecting(Tokens t, String uri) => [
        PaneSection(
          title: wallet.onPhone ? 'Open it in your wallet' : 'Scan it with your wallet',
          description: Text(wallet.onPhone ? 'Choose your wallet, or copy the link and paste it into your wallet\'s WalletConnect field. Then approve the connection there.'.t : 'In your wallet\'s app, choose WalletConnect or its scanner and point it at this code. Then approve the connection there.'.t),
          footer: const Tr('Waiting for your wallet. This code is good for five minutes.'),
          children: [
            SettingRowBox(
              child: Center(child: Padding(padding: EdgeInsets.symmetric(vertical: t.space(2)), child: QrView(key: const ValueKey('wallet-qr'), data: uri, size: 232, radius: isBevelChrome(t) ? 0 : 14, label: 'The wallet connection, as a QR code'))),
            ),
            if (wallet.onPhone)
              for (final app in WalletApp.known)
                SettingRow(key: ValueKey('wallet-open-${app.name}'), icon: AppIcon(Lucide.externalLink, size: 18), label: 'Open ${app.name}', onPress: () => unawaited(_openIn(app, uri))),
            SettingRow(key: const ValueKey('wallet-copy-link'), icon: AppIcon(Lucide.copy, size: 18), label: 'Copy the link', hint: const Tr('For a wallet\'s WalletConnect field. Anyone with it could answer in your place, so paste it only into your wallet.'), onPress: () => walletCopy(context, uri, 'Link copied')),
          ],
        ),
        SizedBox(height: t.space(5)),
        PaneSection(children: [
          SettingRow(key: const ValueKey('wallet-cancel'), icon: AppIcon(Lucide.x, size: 18), label: 'Cancel', onPress: wallet.cancelConnecting),
        ]),
      ];

  List<Widget> _idle(Tokens t) => [
        PaneSection(
          title: 'Your wallet',
          description: const Tr('Connect a wallet you already have, like MetaMask, Phantom or Rainbow, to send MON and USDC on Monad to friends from a chat.'),
          footer: Text(wallet.connectProblem ?? 'Uplink never holds your keys or your coins. Every transfer is shown and approved in your wallet.'.t, key: const ValueKey('wallet-problem')),
          children: [
            if (wallet.setUp) ...[
              SettingRow(key: const ValueKey('wallet-connect'), icon: AppIcon(LucideMore.wallet, size: 18), label: 'Connect a wallet', hint: const Tr('Over WalletConnect. Your wallet asks you before it shares anything.'), onPress: () => unawaited(wallet.startConnecting())),
              _worksWith(t),
            ] else
              SettingRow(key: const ValueKey('wallet-not-set-up'), icon: AppIcon(Lucide.circleAlert, size: 18), label: 'Not available here', hint: const Tr('This build of Uplink wasn\'t given what it needs to connect a wallet. On a phone or a computer, update Uplink; a page in a browser can\'t connect one yet.')),
          ],
        ),
      ];

  /// The wallets known to connect, by name (GMFB-129; WalletApp.worksWith), and that an exchange account doesn't.
  Widget _worksWith(Tokens t) => SettingRowBox(
        key: const ValueKey('wallet-works-with'),
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: t.space(2)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: t.space(1) + 2, runSpacing: t.space(1) + 2, children: [
              for (final name in WalletApp.worksWith)
                Container(
                  padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: 3),
                  decoration: BoxDecoration(color: t.color('app-paper-3'), borderRadius: BorderRadius.circular(t.lenOf('1rem'))),
                  child: Text(name, style: pageText(t, t.fontSize('xs'), weight: 'medium', color: t.color('app-ink-2'))),
                ),
            ]),
            SizedBox(height: t.space(2)),
            Text('Works with these and any other wallet that has WalletConnect. An exchange account, like Binance or Kraken, can\'t connect: send from it to your wallet instead.'.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final uri = wallet.connectUri;
    List<Widget> rows() => [
      if (!wallet.loaded) ...[
        PaneSection(title: 'Your Uplink wallet', children: BonedRow.many(2, icon: const AppIcon(LucideMore.wallet, size: 18), label: 16, hint: 38, said: 'Loading…'.t)),
        SizedBox(height: t.space(5)),
        PaneSection(title: 'What it holds', children: BonedRow.many(2, icon: const AppIcon(LucideMore.wallet, size: 18), label: 8, hint: 18, value: 10)),
      ]
      else if (wallet.session != null && !wallet.usingOwn)
        ..._connected(t)
      else if (uri != null)
        ..._connecting(t, uri)
      else if (wallet.usingOwn)
        ..._own(t)
      else
        ..._idle(t),
    ];
    if (widget.pane) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows());
    return GhostPage(
      title: 'Wallet',
      body: SettingsPaneScope(
        finder: SettingsFinder(),
        child: LayoutBuilder(builder: (context, box) {
          final side = box.maxWidth > 640 + 2 * t.space(4) ? (box.maxWidth - 640) / 2 : t.space(4);
          return ListView(padding: EdgeInsetsDirectional.fromSTEB(side, t.space(3), side, t.space(8) + MediaQuery.paddingOf(context).bottom), children: rows());
        }),
      ),
    );
  }
}

/// The Wallet plugin's row on its own settings card: what is connected, and the way to its page.
class WalletSettingsRow extends StatefulWidget implements PaneRow {
  const WalletSettingsRow({super.key, this.wallet});
  final Wallet? wallet;

  @override
  State<WalletSettingsRow> createState() => _WalletSettingsRowState();
}

class _WalletSettingsRowState extends State<WalletSettingsRow> {
  late Wallet _wallet;

  @override
  void initState() {
    super.initState();
    _listen(widget.wallet ?? Wallet.instance);
  }

  void _listen(Wallet wallet) {
    _wallet = wallet;
    _wallet.addListener(_changed);
    unawaited(_wallet.load());
  }

  @override
  void didUpdateWidget(WalletSettingsRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.wallet ?? Wallet.instance;
    if (identical(_wallet, next)) return;
    _wallet.removeListener(_changed);
    _listen(next);
  }

  @override
  void dispose() {
    _wallet.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final waiting = !_wallet.loaded;
    final s = _wallet.session;
    final own = _wallet.usingOwn || waiting;
    final first = _wallet.chains.isEmpty ? null : _wallet.addressOn(_wallet.chains.first);
    return bonedWhile(waiting, SettingRow(
      key: const ValueKey('wallet-row'),
      icon: AppIcon(LucideMore.wallet, size: 18),
      label: 'Your wallet',
      hint: Text(own
          ? '${'Your Uplink wallet'.t}${first == null ? '' : ' · ${shortAddress(first)}'}'
          : s == null
              ? (_wallet.setUp ? 'None connected yet.'.t : 'Not available in this build of Uplink.'.t)
              : '${s.name}${first == null ? '' : ' · ${shortAddress(first)}'}'),
      value: Text(own ? 'Built in'.t : (s == null ? 'Connect'.t : 'Connected'.t)),
      onPress: () => push<void>(context, (_) => WalletScreen(wallet: widget.wallet)),
    ));
  }
}

/// Settings › Wallet's line under its name: the wallet in use.
String walletSummary({Wallet? wallet}) {
  final w = wallet ?? Wallet.instance;
  if (!w.loaded) unawaited(w.load());
  if (!w.loaded) return settingsWaiting;
  if (w.usingOwn) return 'Your Uplink wallet'.t;
  final s = w.session;
  return s == null ? 'None connected yet.'.t : s.name;
}
