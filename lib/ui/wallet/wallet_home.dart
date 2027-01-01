/// Wallet pages share a sidebar. Narrow windows keep its icons beside the
/// active page, including the portfolio and username list.
///
/// Drawn as the chat's wallet drawer is (lib/ui/wallet/wallet_panel.dart): cards on the page's ground, a coloured disc
/// for each thing (lib/ui/wallet/wallet_icons.dart has the pictures the app's set had none of), coins by their own
/// marks, and every number large, its decimals quieter, grouped by thousands.
///
/// The places ([WalletPlace]):
/// - **Portfolio** shows the balance, its history on Mainnet, actions and assets.
/// - **Balances**: each network's coins.
/// - **Deposit**: the address as a QR code and in full, the network to send on, and the steps.
/// - **Withdraw**: coins to any address pasted in (an exchange's, another wallet's), to a friend, Stardust out of the
///   app (where it moves: off an iPhone, before Stardust v2), and Stardust put aside for posts in paid circles.
/// - **Send and request**: each friend, with Send coins, Request coins and Share my wallet address.
/// - **Stardust**: the count, what is on chain, locked and on its way, and the ways to earn it.
/// - **Activity**: every transfer, on each network's explorer.
/// - **Settings**: the wallet's own page (WalletScreen): which wallet, connecting another, letting go.
///
/// Not in the App Store build (lib/store_build.dart), which leaves out the wallet: the profile has no shortcut there.
library;

import 'dart:async';

import 'package:flutter/services.dart' show FilteringTextInputFormatter, TextInputType;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../look/interaction_motion.dart';
import '../common/boned.dart';
import '../../analytics/analytics.dart';
import '../../art/app_icon.dart';
import '../../desktop/ui/qr.dart';
import '../../kit/wallet_hues.dart';
import '../../friends/buddies.dart';
import '../../friends/friends.dart';
import '../../kit/graphite.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../me/me.dart' show Me;
import '../../sms.dart' show Person, Sms;
import '../../stardust/stardust_here.dart';
import '../../store_build.dart';
import '../../wallet/chains.dart';
import '../../wallet/stardust_purchase.dart';
import '../../wallet/wallet.dart';
import '../circles/circle_paid.dart' show PostBalancesSection, MyAccessLink, hasCirclePasses;
import '../common/common.dart';
import '../common/username_spotlight.dart';
import '../dialup/bevel.dart' show isBevelChrome;
import '../settings/feedback_screen.dart' show FeedbackButton;
import '../market/market_forms.dart' show openSettingsMe;
import '../shell/nav_bar.dart' show HoverTip;
import '../people/referral_page.dart';
import '../shell/shell.dart' show AppShell;
import '../shop/shop_page.dart';
import '../people/souls.dart' show LockedSoulsCard, SoulFlame, SoulsWay, soulsCount, stardustGold;
import '../people/username_payment.dart' show MainnetFunds;
import 'stardust_buy.dart';
import 'stardust_guide.dart' show showStardustGuide;
import 'stardust_onchain.dart' show ChainStardustCard;
import 'stardust_launch.dart' show StardustBanner, launchOffer;
import 'coin_icon.dart';
import 'own_approve.dart' show approveOwnSend;
import 'stardust_links.dart';
import '../../stardust/stardust_chain.dart';
import 'wallet_cards.dart' show WalletFriend, openSendCoins, shareWalletAddress;
import 'wallet_icons.dart';
import 'wallet_request.dart';
import 'wallet_screen.dart';
import 'wallet_portfolio.dart';
import 'wallet_history_chart.dart';
import 'wallet_timeline.dart';
import 'wallet_recents.dart';
import '../../wallet/ledger_wallet.dart';
import '../../wallet/own_wallet.dart' show OwnSendQuote;
import '../people/collectible_names.dart' show collectibleNamesRow;
import 'wallet_usernames.dart';
import '../motion/motion.dart';

export '../../kit/wallet_hues.dart';

/// The wallet page's places, in its sidebar's order.
enum WalletPlace {
  overview(label: 'Overview', icon: WalletIcons.overview),
  balances(label: 'Balances', icon: WalletIcons.chartPie),
  deposit(label: 'Receive', icon: WalletIcons.trayDown),
  send(label: 'Send', icon: WalletIcons.arrowsLeftRight),
  withdraw(label: 'Withdraw', icon: WalletIcons.trayUp),
  stardust(label: 'Stardust', icon: Lucide.sparkles),
  usernames(label: 'Usernames', icon: Lucide.atSign),
  activity(label: 'Activity', icon: WalletIcons.history),
  settings(label: 'Settings', icon: LucideMore.settings);

  const WalletPlace({required this.label, required this.icon});

  /// Its name, in English: `.t` says it.
  final String label;
  final LucideIcon icon;

  Widget mark(double size, {Color? color}) => this == stardust ? StardustIcon(size: size) : AppIcon(icon, size: size, color: color);

  /// Its colour: the drawer's for the things it has, Stardust's gold, Settings in the ink.
  Color hue(Tokens t) => switch (this) {
        overview => WalletHues.wallet,
        balances => WalletHues.balances,
        deposit => WalletHues.deposit,
        withdraw => WalletHues.withdraw,
        send => WalletHues.send,
        stardust => stardustGold(t),
        usernames => t.usernameAccent,
        activity => WalletHues.activity,
        settings => t.color('app-ink-2'),
      };
}

/// [units] for the wallet page's big numbers: cut to [most] decimals, as the drawer's are (coinsAbout), with the whole
/// part grouped by thousands ("12,345.67"), as Stardust's count is (soulsCount).
String groupedCoins(BigInt units, {required int places, int most = 4}) =>
    core.moneyGrouped(value: '$units', places: places, most: most);

class WalletHome extends StatefulWidget implements UsagePage {
  const WalletHome({super.key, this.place = WalletPlace.overview, this.wallet, this.open, this.ledger, this.onSwitch});
  final LedgerSession? ledger;
  final VoidCallback? onSwitch;

  /// The place shown first.
  final WalletPlace place;

  /// For a test; the app's own otherwise.
  final Wallet? wallet;

  /// Opens an explorer's page; the browser unless a test says.
  final OpenUrl? open;

  /// Below this width the sidebar collapses to icons.
  static const sidebarAt = 720.0;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'wallet/home';

  @override
  State<WalletHome> createState() => WalletHomeState();
}

class WalletHomeState extends State<WalletHome> with WidgetsBindingObserver, WalletAttending<WalletHome>, WalletBalances<WalletHome>, CoinSending<WalletHome> {
  @override
  Wallet get wallet => widget.wallet ?? Wallet.instance;

  late WalletPlace _place = widget.place;
  bool _startBulk = false;

  /// The place shown.
  WalletPlace get place => _place;

  /// The network Deposit shows the address of, where the wallet has more than one.
  WalletChain? _depositOn;
  @override
  String? get hardwareAddress => widget.ledger?.address;
  @override
  bool get openPeerOnRequest => widget.ledger == null;
  String? get _liveAddress => hardwareAddress ?? wallet.own?.address;
  bool _private = false;
  bool get _mainnet => widget.ledger != null || !StoreBuild.on && wallet.loaded && wallet.usingOwn && wallet.own != null;
  static const _livePlaces = [
    WalletPlace.overview,
    WalletPlace.balances,
    WalletPlace.deposit,
    WalletPlace.send,
    WalletPlace.withdraw,
    WalletPlace.usernames,
    WalletPlace.activity,
  ];

  String _placeName(WalletPlace p) => p == WalletPlace.overview
      ? 'Portfolio'.t
      : _mainnet && p == WalletPlace.send
      ? 'Send'.t
      : p.label.t;

  Iterable<WalletPlace> get _visiblePlaces => widget.ledger != null ? _livePlaces : WalletPlace.values.where((p)=>p!=WalletPlace.usernames || !StoreBuild.on && _firstAddress!=null);

  final _scroll = ScrollController();
  final _timeline = WalletTimeline();
  WalletRecents? _recent;
  Timer? _stardustRefresh;

  /// Withdraw's form, coins to an address pasted in: what is sent, where to and how much; and the last transfer that went,
  /// for its explorer link.
  WalletAsset? _outChosen;
  final _outTo = TextEditingController();
  final _outAmount = TextEditingController();
  int _pasteRevision = 0;
  ({WalletAsset asset, BigInt value, String to, String tx})? _outSent;

  @override
  void initState() {
    super.initState();
    attendWallet();
    unawaited(wallet.load());
    // Stardust's count and what is on chain come with the souls message; friends as they are heard.
    Me.instance.addListener(walletChanged);
    Buddies.instance.addListener(walletChanged);
    wallet.book.addListener(walletChanged);
    // Also cover direct transfers to unlinked wallets and missed relay
    // events. Only the foreground wallet reads, never a hidden account.
    _stardustRefresh = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted || sending || _private || !_mainnet || widget.ledger != null ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          !TickerMode.valuesOf(context).enabled || ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      setState(refreshStardustBalance);
    });
  }

  @override
  void dispose() {
    _stardustRefresh?.cancel();
    wallet.book.removeListener(walletChanged);
    Buddies.instance.removeListener(walletChanged);
    Me.instance.removeListener(walletChanged);
    leaveWallet();
    _scroll.dispose();
    _outTo.dispose();
    _outAmount.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed &&
        mounted &&
        !sending &&
        _mainnet) {
      // Re-entering the page asks the timeline for the current range. It
      // coalesces reads, including short trips to another app.
      setState(clearBalances);
    }
  }

  /// Shows [p] in the main area, from its head.
  void choose(WalletPlace p,{bool bulk=false}) {
    if (p == _place || !_visiblePlaces.contains(p)) return;
    _pasteRevision++;
    setState(() {
      if (!sending && (p == WalletPlace.send || p == WalletPlace.withdraw || p == WalletPlace.stardust)) {
        refreshStardustBalance();
      }
      _place = p;
      _startBulk = p == WalletPlace.usernames && bulk;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _readAgain() {
    if (widget.ledger == null) Me.instance.askSouls();
    _timeline.clear();
    setState(clearBalances);
  }

  void _go(String url) => unawaited((widget.open ?? Sms.instance.openLink)(url));

  /// The address shown first: the wallet's on its first network.
  String? get _firstAddress => _mainnet ? _liveAddress : wallet.chains.isEmpty ? null : wallet.addressOn(wallet.chains.first);

  core.WalletDisplay get _display => core.walletDisplay((
    chains: [for (final chain in wallet.chains) chain.id], deposit: _depositOn?.id,
    own: wallet.usingOwn, loaded: wallet.loaded, onChain: Me.instance.chain != null, spends: StardustHere.spends,
    locked: Me.instance.locked?.n ?? 0, waiting: Me.instance.chain?.locked ?? 0,
  ));

  // ---- The page's pieces ----

  double _r(Tokens t, [String size = 'lg']) => isBevelChrome(t) ? 0 : t.radius(size);

  /// [icon] in a round of [hue], a little of it under the picture.
  Widget _disc(LucideIcon icon, Color hue, {double size = 40, Widget? mark}) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: hue.withValues(alpha: 0.15)),
        child: mark ?? AppIcon(icon, size: size * 0.5, color: hue),
      );

  /// A card on the page's ground; washed with [hue] at its head where given.
  Widget _card(Tokens t, {required Widget child, Key? key, Color? hue, EdgeInsetsGeometry? padding}) => Container(
        key: key,
        padding: padding ?? EdgeInsets.all(t.space(4)),
        decoration: BoxDecoration(
          color: t.color('app-paper'),
          gradient: hue == null ? null : LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color.alphaBlend(hue.withValues(alpha: settingsDesktop(t) ? .06 : .12), t.color('app-paper')), t.color('app-paper')], stops: const [0, 0.7]),
          borderRadius: BorderRadius.circular(_r(t)),
          border: Border.all(color: t.color('app-rule')),
        ),
        child: child,
      );

  /// A card's own heading: its disc, its name, and anything at its end.
  Widget _cardHead(Tokens t, LucideIcon icon, Color hue, String title, {Widget? end, Widget? lead}) => Padding(
        padding: EdgeInsets.only(bottom: t.space(3)),
        child: Row(children: [
          lead ?? (settingsDesktop(t) ? AppIcon(icon, size: 18, color: settingsIconInk(t, hue), wash: false) : _disc(icon, hue, size: 32)),
          SizedBox(width: t.space(2) + 2),
          Expanded(child: Text(title, style: pageText(t, t.fontSize('md'), weight: 'semibold'))),
          ?end,
        ]),
      );

  /// [amount] large, its decimals quieter, and [symbol] after it, always left to right: the page's numbers.
  Widget _figure(Tokens t, String amount, String symbol, {required double size, Key? key, Color? ink}) {
    final dot = amount.indexOf('.');
    final whole = dot < 0 ? amount : amount.substring(0, dot);
    final part = dot < 0 ? '' : amount.substring(dot);
    final strong = pageText(t, size, weight: 'bold', color: ink ?? t.color('app-ink'), height: 1.15).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    // One line of words, whose digits turn to the next amount: only those that change.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: RollFigure(
        key: key,
        value: num.tryParse(amount.replaceAll(RegExp('[^0-9.]'), '')) ?? 0,
        parts: [
          (whole, strong),
          if (part.isNotEmpty) (part, strong.copyWith(color: t.color('app-ink-3'))),
          if (symbol.isNotEmpty) (' $symbol', pageText(t, size * 0.55, weight: 'semibold', color: t.color('app-ink-2'))),
        ],
      ),
    );
  }

  /// What [a] holds, as [_figure] draws it: "…" while it is read, "Couldn't read" where it can't be.
  Widget _holding(Tokens t, WalletAsset a, {required double size, bool symbol = true}) {
    final h = balanceFor(a);
    final key = ValueKey(symbol ? 'wallet-home-held-${a.id}' : 'wallet-home-row-held-${a.id}');
    // Read again (something was sent, or came in), the last figure stands until the next, and its digits turn to it.
    final seen = '${_mainnet ? _liveAddress : wallet.addressOn(a.chain)}:${a.id}';
    final held = h.held ?? (h.read ? null : _lastHeld[seen]);
    if (!h.read && held == null) return Boned(key: key, child: _figure(t, '0.2500', symbol ? a.symbol : '', size: size));
    if (h.held case final now?) _lastHeld[seen] = now;
    if (held == null) return Text('Couldn\'t read'.t, key: key, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink-3')));
    return _figure(t, groupedCoins(held, places: a.places), symbol ? a.symbol : '', size: size, key: key);
  }

  /// What each coin of each address was last seen to hold.
  final _lastHeld = <String, BigInt>{};

  /// A pill to press, with its icon: filled with [hue] where it is the place's main thing ([filled]).
  Widget _pill(Tokens t, {required Key key, required LucideIcon icon, required String label, required VoidCallback onPressed, Color? hue, bool filled = false}) {
    final ink = filled ? const Color(0xFFFFFFFF) : (hue ?? t.color('app-ink'));
    return GlacierPressable(
      key: key,
      onPressed: onPressed,
      semanticLabel: label,
      builder: (context, state) => GlacierFocusRing(
        visible: state.focused,
        radius: 999,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: t.space(3) + 2, vertical: t.space(2)),
          decoration: BoxDecoration(
            color: filled ? (hue ?? WalletHues.wallet).withValues(alpha: state.buttonOpacity()) : t.color(state.pressed ? 'app-paper-3' : 'app-paper'),
            borderRadius: BorderRadius.circular(isBevelChrome(t) ? 0 : 999),
            border: filled ? null : Border.all(color: t.color('app-rule')),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            AppIcon(icon, size: 16, color: ink),
            SizedBox(width: t.space(2)),
            Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink))),
          ]),
        ),
      ),
    );
  }

  /// A round button of [hue] with only its icon, its name a tip over it and what a screen reader says.
  Widget _round(Tokens t, {required Key key, required LucideIcon icon, required Color hue, required String label, required VoidCallback onPressed}) => HoverTip(
        message: label,
        child: GlacierPressable(
          key: key,
          onPressed: onPressed,
          semanticLabel: label,
          builder: (context, state) => GlacierFocusRing(
            visible: state.focused,
            radius: 999,
            child: Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(shape: BoxShape.circle, color: hue.withValues(alpha: state.pressed ? 0.3 : 0.14)),
              child: AppIcon(icon, size: 17, color: hue),
            ),
          ),
        ),
      );

  /// A line with its small icon: a card's note.
  Widget _note(Tokens t, LucideIcon icon, String words, {Color? hue, Key? key, Widget? mark}) => Row(key: key, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 1), child: mark ?? AppIcon(icon, size: 15, color: hue ?? t.color('app-ink-3'))),
        SizedBox(width: t.space(2)),
        Expanded(child: Text(words, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2'), height: 1.4))),
      ]);

  /// [address] short, in the code's letters, left to right in every language.
  Widget _short(Tokens t, String address, {double? size}) => Directionality(
        textDirection: TextDirection.ltr,
        child: Text(shortAddress(address), maxLines: 1, style: pageText(t, size ?? t.fontSize('xs'), color: t.color('app-ink-3'), mono: true)),
      );

  // ---- The sidebar and compact rail ----

  /// The friends coins can be sent to: friends by username, on Uplink's own network, as a chat's wallet is offered with.
  List<Buddy> get _friends => Sms.ownNetwork ? [for (final b in Buddies.instance.shownFriends) if (b.state == 'yes') b] : const [];

  /// What stands at a place's end in the sidebar: Stardust's count.
  String? _count(WalletPlace p) {
    if (_private || p != WalletPlace.stardust) return null;
    final count = _stardustAmount;
    return count == null ? '—' : soulsCount(count);
  }

  /// The wallet in use at the sidebar's head: its disc, its name, how it is had, and its address to copy.
  Widget _walletCard(Tokens t) {
    // Which wallet there is isn't known until the kept one is read: its card in bones, as the built-in one's is laid out.
    final waiting = !wallet.loaded && widget.ledger == null;
    final ready = wallet.ready || waiting || widget.ledger != null;
    final name = widget.ledger != null
        ? 'Ledger · ${widget.ledger!.account}'
        : waiting
        ? 'Uplink wallet'.t
        : !ready
        ? 'Not connected'.t
        : (wallet.usingOwn ? 'Uplink wallet'.t : wallet.walletName);
    final how = widget.ledger != null
        ? 'USB · Monad'
        : !ready
        ? null
        : (wallet.usingOwn ? 'Built in'.t : 'Connected'.t);
    final first = waiting ? '0x0000000000000000000000000000000000000000' : _firstAddress;
    return bonedWhile(
      waiting,
      _card(
        t,
        key: const ValueKey('wallet-home-card'),
        hue: settingsDesktop(t) ? null : WalletHues.wallet,
        padding: EdgeInsets.all(t.space(3)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _disc(LucideMore.wallet, WalletHues.wallet, size: settingsDesktop(t) ? 34 : 40),
                SizedBox(width: t.space(2) + 2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: pageText(t, t.fontSize('md'), weight: 'semibold'),
                      ),
                      if (how != null)
                        Row(
                          children: [
                            AppIcon(
                              widget.ledger != null
                                  ? Lucide.usb
                                  : wallet.usingOwn
                                  ? WalletIcons.sealCheck
                                  : Lucide.link,
                              size: 13,
                              color: WalletHues.deposit,
                            ),
                            SizedBox(width: t.space(1)),
                            Flexible(
                              child: Text(
                                how,
                                style: pageText(t, t.fontSize('xs'), weight: 'medium', color: t.color('app-ink-2')),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (first != null) ...[
              SizedBox(height: t.space(3)),
              GlacierPressable(
                key: const ValueKey('wallet-home-card-copy'),
                onPressed: () => walletCopy(context, first, 'Address copied'.t),
                semanticLabel: 'Copy address'.t,
                builder: (context, state) => Container(
                  padding: EdgeInsets.symmetric(horizontal: t.space(2) + 2, vertical: t.space(2)),
                  decoration: BoxDecoration(
                    color: t.color(state.pressed ? 'app-paper-3' : 'app-paper-2'),
                    borderRadius: BorderRadius.circular(_r(t, 'md')),
                  ),
                  child: Row(
                    children: [
                      NetworkIcon(_mainnet ? WalletChain.monad : _chains.first, size: 16),
                      SizedBox(width: t.space(2)),
                      Expanded(child: _short(t, first)),
                      AppIcon(Lucide.copy, size: 14, color: t.color('app-ink-3')),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _sideRow(Tokens t, WalletPlace p) {
    final shown = p == _place;
    final hue = p.hue(t);
    final count = _count(p);
    return Padding(
      padding: EdgeInsets.only(top: t.space(1)),
      child: GlacierPressable(
        key: ValueKey('wallet-home-place-${p.name}'),
        onPressed: () => choose(p),
        semanticLabel: _placeName(p),
        builder: (context, state) => GlacierFocusRing(
          visible: state.focused,
          radius: _r(t, 'md'),
          child: TravelMark(on: shown, color: hue.withValues(alpha: 0.14), radius: _r(t, 'md'), child: Container(
            padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(2) - 1),
            decoration: BoxDecoration(
              color: shown ? null : state.pressed ? t.color('app-paper-3') : null,
              borderRadius: BorderRadius.circular(_r(t, 'md')),
            ),
            child: Row(children: [
              _disc(p.icon, hue, size: 30, mark: p.mark(16, color: hue)),
              SizedBox(width: t.space(2) + 2),
              Expanded(child: Text(_placeName(p), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: shown ? 'semibold' : 'medium', color: t.color(shown ? 'app-ink' : 'app-ink-2')))),
              if (count != null)
                Container(
                  padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: 1),
                  decoration: BoxDecoration(color: t.color('app-paper-3'), borderRadius: BorderRadius.circular(999)),
                  child: Directionality(textDirection: TextDirection.ltr, child: Text(count, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink-2')))),
                ),
            ]),
          )),
        ),
      ),
    );
  }

  Widget _sidebar(Tokens t, double bottom) => GlacierScope(
        classes: t.graphite ? const {'app-side', 'settingsGraphiteList'} : const {'app-side'},
        child: Builder(builder: (context) {
          final t = context.tokens;
          return ColoredBox(
            key: const ValueKey('wallet-home-side'),
            color: t.color('glacier-bg'),
            child: SidebarList(
              padding: EdgeInsetsDirectional.fromSTEB(settingsDesktop(t) ? 9 : t.space(3), t.space(4), settingsDesktop(t) ? 9 : t.space(3), t.space(4) + bottom),
              children: [
                _walletCard(t),
                SizedBox(height: t.space(4)),
                for (final p in _visiblePlaces) ...[
                  if (p == WalletPlace.stardust || p == WalletPlace.settings) SizedBox(height: t.space(3)),
                  _sideRow(t, p),
                ],
                SizedBox(height: t.space(5)),
                _note(t, Lucide.shieldCheck, (widget.ledger==null && _display.own ? 'Nothing leaves your wallet until you approve it here.' : 'Uplink never holds your keys or your coins. Every transfer is shown and approved in your wallet.').t, hue: WalletHues.deposit),
              ],
            ),
          );
        }),
      );

  /// Keep destinations visible in an icon rail on smaller screens.
  Widget _compactSidebar(Tokens t, double bottom) => ColoredBox(
    key:const ValueKey('wallet-home-compact-side'),
    color:t.color('app-paper-2'),
    child:SidebarList(
      padding:EdgeInsets.fromLTRB(3,8,3,bottom+12),
      children:[
       for(final p in _visiblePlaces)
         Padding(padding:const EdgeInsets.symmetric(vertical:2),child:HoverTip(
           message:_placeName(p),child:Semantics(selected:p==_place,child:GlacierPressable(
            key:ValueKey('wallet-home-place-${p.name}'),
            semanticLabel:_placeName(p),
            onPressed:()=>choose(p),
            builder:(context,state)=>GlacierFocusRing(
             visible:state.focused,radius:13,
             child:TravelMark(on:p==_place,radius:13,color:p.hue(t).withValues(alpha:.17),
              child:SizedBox(height:44,child:Center(child:p.mark(20,color:p.hue(t))))),
            )
           )),
         )),
      ],
    ),
  );

  Widget _placeHead(Tokens t, WalletPlace p, {required bool wide}) => Padding(
    padding: EdgeInsets.only(bottom: t.space(5)),
    child: Row(
      key: const ValueKey('wallet-home-head'),
      children: [
        if (p != WalletPlace.overview) ...[
          if (!settingsDesktop(t))
            _disc(p.icon, p.hue(t), size: 52, mark: p.mark(26, color: p.hue(t)))
          else
            _disc(p.icon, p.hue(t), size: 38, mark: p.mark(19, color: p.hue(t))),
          SizedBox(width: t.space(3)),
        ],
        Expanded(
          child: settingsDesktop(t)
              ? SettingsTitle(_placeName(p), sidebar: true)
              : Text(_placeName(p), style: pageText(t, t.fontSize('2xl'), weight: 'bold', height: 1.2)),
        ),

        if (widget.onSwitch != null) ...[
          SizedBox(width: t.space(2)),
          _round(
            t,
            key: const ValueKey('wallet-switch'),
            icon: Lucide.chevronsUpDown,
            hue: t.color('app-ink-2'),
            label: 'Switch wallet'.t,
            onPressed: () {
              if (!sending) widget.onSwitch!();
            },
          ),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (!context.tokens.graphite) return _page(context);
    return GlacierScope(
      classes: const {'settingsGraphiteDetail'},
      child: Builder(builder: _page),
    );
  }

  Widget _page(BuildContext context) {
    final t = context.tokens;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return GhostPage(
      title: 'Wallet',
      // No top bar, no back arrow and no refresh: the page is left by the rail, as the rail's other places are.
      noBar: true,
      noBarStep: false,
      back: false,
      body: SettingsPaneScope(
        finder: SettingsFinder(),
        rowRadius: isBevelChrome(t) ? 0 : _place == WalletPlace.overview ? WalletPortfolio.rowRadius(t) : t.radius('md'),
        child: LayoutBuilder(
          builder: (context, box) {
            final overview = _place == WalletPlace.overview;
            final wide = box.maxWidth >= WalletHome.sidebarAt;
            final railWidth=wide?_sideWidth(box.maxWidth):box.maxWidth<410?48.0:56.0;
            final room=box.maxWidth-railWidth-1;
            final full=overview?1120.0:880.0;
            final side=((room-full)/2).clamp(wide?24.0:room<340?10.0:16.0,double.infinity);
            final main=ListView(
              key:const ValueKey('wallet-home-main'),
              controller:_scroll,
              padding:EdgeInsetsDirectional.fromSTEB(side,wide?24:14,side,t.space(8)+bottom),
              children:[
                if(overview)_portfolioTitle(t,wide) else _placeHead(t,_place,wide:wide),
                ..._body(t),
              ],
            );
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width:railWidth,child:wide?_sidebar(t,bottom):_compactSidebar(t,bottom)),
                Container(width: t.len('glacier-hairline'), color: t.color('app-rule')),
                Expanded(child: main),
              ],
            );
          },
        ),
      ),
    );
  }

  static double _sideWidth(double width) => (width * 0.26).clamp(232.0, 288.0);

  // The account key is shared. The balance, send and review are network specific.
  List<Widget> _mainnetBody(Tokens t) {
    final address = _liveAddress!;
    final chain = WalletChain.monad;
    if (_place == WalletPlace.deposit) return _deposit(t);
    if (_place == WalletPlace.send || widget.ledger != null && _place == WalletPlace.withdraw) {
      return [_transferPane(t)];
    }
    final history = _rowTile(
      t,
      key: const ValueKey('wallet-mainnet-history'),
      icon: WalletIcons.history,
      hue: WalletHues.activity,
      label: 'View on MonadScan'.t,
      hint: chain.name,
      onPressed: () => _go(chain.addressPage(address)),
    );
    if (_place == WalletPlace.activity) return [_dailyDigest(t), _gap, history];
    if (_place == WalletPlace.balances) return [..._balances(t), history];
    return _overview(t);
  }

  List<Widget> _body(Tokens t) {
    if (_place == WalletPlace.usernames && _visiblePlaces.contains(_place)) {
      return [WalletUsernames(key:ValueKey(_firstAddress),ledger:widget.ledger,pane:true,bulk:_startBulk)];
    }
    if (_mainnet && (widget.ledger != null || _place == WalletPlace.send || _place == WalletPlace.overview)) return _mainnetBody(t);
    if (_place == WalletPlace.settings) return [WalletScreen(pane: true, wallet: widget.wallet, open: widget.open)];
    if (_place == WalletPlace.stardust) return _stardust(t);
    // The wallet kept here is being read: what it holds, in bones, as the built-in one's is laid out.
    if (!wallet.loaded) return [Boned(label: 'Loading…'.t, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _overview(t)))];
    if (!wallet.ready) return _notReady(t);
    return switch (_place) {
      WalletPlace.overview => _overview(t),
      WalletPlace.balances => _balances(t),
      WalletPlace.deposit => _deposit(t),
      WalletPlace.withdraw => _withdraw(t),
      WalletPlace.send => [_transferPane(t)],
      WalletPlace.activity => [_dailyDigest(t),_gap,..._activity(t)],
      _ => const [],
    };
  }

  /// With no wallet here yet: what one is for, and the way to Settings to make or connect one.
  List<Widget> _notReady(Tokens t) => [
        _card(
          t,
          key: const ValueKey('wallet-home-connect'),
          hue: WalletHues.wallet,
          padding: EdgeInsets.all(t.space(6)),
          child: Column(children: [
            Row(mainAxisAlignment: MainAxisAlignment.center, spacing: t.space(2), children: [
              for (final (i, a) in WalletAsset.all.indexed)
                CoinIcon(a, size: 34).controlMotion(context, ControlEffect.wallet, order: i),
            ]),
            SizedBox(height: t.space(4)),
            Text('Connect a wallet you already have, like MetaMask, Phantom or Rainbow, to send MON and USDC on Monad to friends from a chat.'.t, textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.45)),
            SizedBox(height: t.space(4)),
            _pill(t, key: const ValueKey('wallet-home-connect-go'), icon: LucideMore.wallet, label: 'Connect a wallet'.t, hue: WalletHues.wallet, filled: true, onPressed: () => choose(WalletPlace.settings)),
          ]),
        ),
      ];

  // ---- The places ----

  /// The networks the wallet has an address on; the built-in one's until which wallet there is has been read.
  List<WalletChain> get _chains => [for (final id in _display.chains) ?WalletChain.of(id)];

  /// Balance rows include read-only tokens. Send and Withdraw use the transfer catalog.
  List<WalletAsset> _coinsOn(WalletChain c) => [for (final coin in WalletAsset.portfolio) if (coin.chain == c) coin];

  /// Stardust's count, every digit of it: "12,345", where the top bar says "12.3k".
  String get _stardustCount {
    final amount = _stardustAmount;
    return amount == null ? '—' : groupedCoins(BigInt.from(amount), places: 0);
  }

  // Without a link use the same address-scoped token read as Wallet settings.
  bool get _unlinked => widget.ledger == null && _mainnet && Me.instance.chain?.wallet == null;
  int? get _stardustAmount {
    final me = Me.instance;
    final here = _liveAddress;
    final linked = me.chain?.wallet;
    if (widget.ledger != null || !_mainnet || here == null ||
        (linked != null && !sameAddress(linked, here))) {
      return me.walletStardust;
    }
    final result = balanceFor(WalletAsset.stardust);
    if (linked != null) return wallet.displayStardust;
    final units = result.held;
    return units == null ? wallet.ownStardust : wholeStardust(units);
  }

  /// What is locked: shown, not spendable yet (LockedSoulsCard), and what waits on chain for a wallet to be linked.
  int get _locked => _display.locked;

  Widget get _gap => SizedBox(height: context.tokens.space(4));

  Widget _assetRow(Tokens t, WalletAsset a, WalletSeries? history) => SettingRow(
    key: ValueKey('wallet-home-coin-${a.id}'),
    icon: CoinIcon(a, size: 34),
    label: a.symbol,
    hint: _trend(t,a,history, Text(_mainnet ? 'Monad Mainnet'.t : a.chain.name)),
    value: _private ? const Text('••••') : _holding(t, a, size: 18, symbol: false),
    onPress: () => choose(WalletPlace.balances),
  );

  Widget? _trend(Tokens t,WalletAsset asset,WalletSeries? data,Widget? alternative) {
    final linked=Me.instance.chain?.wallet;
    if(asset==WalletAsset.stardust&&linked!=null&&linked.toLowerCase()!=_firstAddress?.toLowerCase())return alternative;
    final values=data?.balances(asset);
    if(values==null || _private)return alternative;
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      if(asset==WalletAsset.stardust && alternative!=null)alternative,
      LayoutBuilder(builder:(_,box)=>Row(children:[
        if(box.maxWidth>67)...[Expanded(child:WalletSpark(values,asset:asset)),const SizedBox(width:5)],
        Flexible(child:Text(walletPercent(values),maxLines:1,overflow:TextOverflow.ellipsis,textDirection:TextDirection.ltr,style:pageText(t,12,color:values.last==values.first?t.color('app-ink-2'):values.last>values.first?WalletHues.deposit:WalletHues.withdraw))),
      ])),
    ]);
  }

  Widget _portfolioTitle(Tokens t, bool wide) {
    final ledger = widget.ledger;
    final who = ledger != null
        ? 'Ledger ${ledger.account}'
        : wallet.usingOwn || !wallet.loaded
        ? 'Uplink wallet'.t
        : wallet.walletName;
    final address = wallet.loaded ? _firstAddress : '0x0000000000000000000000000000000000000000';
    final switcher = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (wide) ...[
          _disc(
            ledger != null
                ? Lucide.usb
                : wallet.usingOwn
                ? LucideMore.wallet
                : Lucide.link,
            t.color('app-ink'),
            size: 38,
          ),
          SizedBox(width: t.space(2)),
        ],
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                who,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: pageText(t, 14, weight: 'semibold'),
              ),
              if (address != null)
                Text(
                  shortAddress(address),
                  textDirection: TextDirection.ltr,
                  style: pageText(t, 12, color: t.color('app-ink-2')),
                ),
            ],
          ),
        ),
        if (widget.onSwitch != null) ...[SizedBox(width: t.space(2)), AppIcon(Lucide.chevronsUpDown, size: 18, color: t.color('app-ink-2'))],
      ],
    );
    return Padding(
      padding: EdgeInsets.only(bottom: t.space(5)),
      child: Row(
        key: const ValueKey('wallet-home-head'),
        children: [
          Expanded(
            child: Text('Portfolio'.t, style: pageText(t, wide ? 29 : 24, weight: 'bold')),
          ),

          Flexible(
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: widget.onSwitch == null
                  ? switcher
                  : HoverTip(
                      message: 'Switch wallet'.t,
                      child: GlacierPressable(
                        key: const ValueKey('wallet-switch'),
                        semanticLabel: 'Switch wallet'.t,
                        onPressed: () {
                          if (!sending) widget.onSwitch!();
                        },
                        builder: (context, state) => GlacierFocusRing(
                          visible: state.focused,
                          radius: 12,
                          child: Padding(padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4), child: switcher),
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _overview(Tokens t) {
    // The loading skeleton mirrors the built-in wallet, including the wrapping
    // Stardust hint. It must not change which network can send or read balances.
    final builtInLayout = _mainnet || (!wallet.loaded && !StoreBuild.on);
    final unlinked = widget.ledger == null && builtInLayout && Me.instance.chain?.wallet == null;
    final native = builtInLayout ? WalletAsset.mon : WalletAsset.nativeOf(_chains.first);
    final assets = builtInLayout ? WalletAsset.portfolio : [for (final c in _chains) ..._coinsOn(c)];
    final sent = _outSent;
    return [
      WalletPortfolio(
        address: _firstAddress,
        timeline:_timeline,
        asset: native,
        hidden: _private,
        hide: () => setState(() => _private = !_private),
        refresh: _readAgain,
        balance: _holding(t, native, size: MediaQuery.sizeOf(context).width < 600 ? 41 : 58),
        send: () => choose(WalletPlace.send),
        receive: () => choose(WalletPlace.deposit),
        withdraw: () => choose(WalletPlace.withdraw),
        activity: () => choose(WalletPlace.activity),
        banner: widget.ledger == null && !_private ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (unlinked && StardustHere.spends && StardustChain.current(Me.instance.chain) != null)
            StardustBanner(
              key: const ValueKey('wallet-link-stardust'),
              title: 'Link your Uplink wallet'.t,
              detail: 'Connect your Stardust balance to your Uplink account.'.t,
              link: true,
              open: () => choose(WalletPlace.stardust),
            ),
          launchOffer(onView: () => choose(WalletPlace.stardust)),
        ]) : null,
        assets: (history)=>PaneSection(
          children: [
            for (final a in assets) _assetRow(t, a,history),
            if (widget.ledger == null)
              SettingRow(
                key: const ValueKey('wallet-home-stardust'),
                icon: SoulFlame(size: 28, twinkleOn: _stardustAmount),
                label: 'Stardust',
                hint: _private ? null : _trend(t,WalletAsset.stardust,history,unlinked ? Text('No wallet is linked to your account yet.'.t)
                    : _locked == 0 ? null : Text('{n} stardust locked'.tf({'n': soulsCount(_locked)}))),
                value: _private
                    ? const Text('••••')
                    : _figure(t, _stardustCount, '', size: 18, key: const ValueKey('wallet-home-stardust-n'), ink: stardustGold(t)),
                onPress: () => choose(WalletPlace.stardust),
              ),
          ],
        ),
        submitted: sent == null
            ? null
            : SettingRow(
                label: 'Sent {amount}'.tf({'amount': sent.asset.amount(sent.value)}),
                hint: Text(shortAddress(sent.to)),
                value: const AppIcon(Lucide.externalLink, size: 16),
                onPress: () => _go(sent.asset.chain.txPage(sent.tx)),
              ),
        below: [
          if (_mainnet || !StoreBuild.on && !wallet.usingOwn && wallet.addressOn(WalletChain.monad) != null)
            PaneSection(title: 'Premium usernames', children: [
              SettingRow(
                key: const ValueKey('wallet-usernames'),
                label: 'My usernames',
                icon: AppIcon(Lucide.atSign, size: 20, color: t.usernameAccent, wash: false),
                onPress: () => choose(WalletPlace.usernames),
              ),
              collectibleNamesRow(context, ledger: widget.ledger),
              SettingRow(
                key: const ValueKey('wallet-bulk-register'),
                label: 'Register multiple usernames',
                icon: AppIcon(Lucide.listChecks, size: 20, color: t.usernameAccent, wash: false),
                onPress: () => choose(WalletPlace.usernames,bulk:true),
              ),
            ]),
          if (widget.ledger == null && hasCirclePasses) const MyAccessLink(),
          if (widget.ledger == null)
            PaneSection(
              children: [
                SettingRow(
                  key: const ValueKey('wallet-home-action-settings'),
                  label: 'Wallet settings',
                  icon: const AppIcon(Lucide.settings, size: 20),
                  onPress: () => choose(WalletPlace.settings),
                ),
              ],
            ),
          if (widget.ledger != null)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppIcon(Lucide.shieldCheck, size: 18, color: t.color('app-ink-2')),
                SizedBox(width: t.space(2)),
                Expanded(
                  child: Text(
                        'Uplink never holds your keys or your coins. Every transfer is shown and approved in your wallet.'.t,
                    style: pageText(t, 13, height: 1.5, color: t.color('app-ink-2')),
                  ),
                ),
              ],
            ),
        ],
      ),
    ];
  }

  List<Widget> _balances(Tokens t) => [
    for(final c in hardwareAddress!=null?[WalletChain.monad]:wallet.chains)
      if((hardwareAddress??wallet.addressOn(c)) case final address?) ...[
        HistoryView(_private?null:_timeline.at(address),builder:(history,loading,stale)=>_card(
          t,key:ValueKey('wallet-home-balances-${c.id}'),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
           _cardHead(t,WalletIcons.chartPie,WalletHues.balances,c.name,lead:NetworkIcon(c,size:30),end:_round(t,
             key:const ValueKey('wallet-balance-refresh'),icon:Lucide.refreshCw,hue:t.color('app-ink-2'),label:'Refresh balance'.t,onPressed:_readAgain)),
           _short(t,address),
           const SizedBox(height:15),
           _balanceLedger(t,c,history),
           if(history!=null)...[const SizedBox(height:12), Text(walletReadingLabel(history,loading,stale),style:pageText(t,12,color:t.color('app-ink-2')))],
          ]))),
       _gap,
      ]
  ];

  Widget _balanceLedger(Tokens t, WalletChain chain,WalletSeries? history) {
    final assets=[..._coinsOn(chain),if(widget.ledger==null&&wallet.usingOwn) WalletAsset.stardust];
    final hint=pageText(t,12,color:t.color('app-ink-2'));
    final range=switch(_timeline.period){3600=>'1H',86400=>'1D',2592000=>'1M',_=>'1W'};
    return LayoutBuilder(builder:(_,box){
      final tight=box.maxWidth<410;
      return Column(children:[
       Row(children:[
         Expanded(flex:4,child:Text('Asset'.t,style:hint)),
         if(!tight)Expanded(flex:4,child:Text("${'Change'.t} · $range",style:hint)),
         Expanded(flex:4,child:Text('Balance'.t,style:hint,textAlign:TextAlign.end)),
       ]),
       const SizedBox(height:12),
       for(final (i,a) in assets.indexed)...[
         if(i!=0)_rule(t),
         Builder(builder:(_){
          final points=history?.balances(a);
          return Padding(padding:const EdgeInsets.symmetric(vertical:10),child:Row(
           key:ValueKey('wallet-home-balance-${a.id}'),children:[
             Expanded(flex:4,child:Row(children:[
              CoinIcon(a,size:tight?25:34),
              SizedBox(width:tight?6:12),
              Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                FittedBox(fit:BoxFit.scaleDown,child:Text(a.symbol,style:pageText(t,15,weight:'semibold'))),
                if(!tight)Text(a.name,style:hint,maxLines:1,overflow:TextOverflow.ellipsis),
                if(tight&&points!=null) Text('${walletPercent(points)} · $range',style:hint,maxLines:1,overflow:TextOverflow.ellipsis),
              ])),
             ])),
             if(!tight)Expanded(flex:4,child:points==null?Text(_private?'••••':'—',style:hint):Row(children:[
              Flexible(child:WalletSpark(points,asset:a)), const SizedBox(width:5),
              Flexible(child:Text(walletPercent(points),textDirection:TextDirection.ltr,style:pageText(t,13,color:points.first==points.last?t.color('app-ink-2'):points.first<points.last?WalletHues.deposit:WalletHues.withdraw),overflow:TextOverflow.ellipsis)),
             ])),
             Expanded(flex:4,child:Align(alignment:AlignmentDirectional.centerEnd,child:_private?const Text('••••'):FittedBox(fit:BoxFit.scaleDown,child:_holding(t,a,size:tight?15:19,symbol:false)))),
           ]));
         }),
       ],
      ]);
    });
  }

  Widget _dailyDigest(Tokens t) {
    final hint=pageText(t,13,color:t.color('app-ink-2'),height:1.4);
    return HistoryView(_private?null:_timeline.at(_firstAddress,range:691200),builder:(series,loading,stale){
      final days=<Widget>[];
      if(series!=null){
        final assets=[...WalletAsset.portfolio,if(widget.ledger==null && wallet.usingOwn)WalletAsset.stardust];
        for(int i=series.rows.length-1;i>=2;i--){
          final end=series.time(i);
          final rows=<Widget>[];
          for(final asset in assets){
            final diff=series.change(asset,i);
            if(diff==null||diff==BigInt.zero)continue;
            final amount=coinsWords(diff.abs(),places:asset.places);
            rows.add(Padding(padding:const EdgeInsets.symmetric(vertical:5),child:Row(children:[
              CoinIcon(asset,size:22),const SizedBox(width:9),
              Expanded(child:Text(asset.symbol,style:pageText(t,14,weight:'medium'))),
              Flexible(flex:2,child:FittedBox(fit:BoxFit.scaleDown,child:Text('${diff.isNegative?"−":"+"}$amount',textDirection:TextDirection.ltr,style:pageText(t,15,weight:'semibold',color:diff.isNegative?WalletHues.withdraw:WalletHues.deposit)))),
            ])));
          }
          days.add(Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            _rule(t),const SizedBox(height:7),
            Text('${end.year}-${end.month.toString().padLeft(2,"0")}-${end.day.toString().padLeft(2,"0")}',style:pageText(t,14,weight:'semibold')),
            const SizedBox(height:6),
            if(rows.isEmpty)Text('No change in sampled balances'.t,style:hint) else ...rows,
            const SizedBox(height:8),
          ]));
        }
      }
      return _card(t,key:const ValueKey('wallet-daily-digest'),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        _cardHead(t,WalletIcons.history,WalletHues.activity,'Daily digest'.t,end:_round(t,key:const ValueKey('wallet-digest-refresh'),icon:Lucide.refreshCw,hue:t.color('app-ink-2'),label:'Refresh balance'.t,onPressed:_readAgain)),
        Text('Net changes between daily samples. Open MonadScan for individual transactions.'.t,style:hint),
        if(series!=null)Text(walletReadingLabel(series,loading,stale),style:hint),
        const SizedBox(height:10),
        if(days.isEmpty)Text(_private?'••••':loading?'Loading…'.t:'Unavailable'.t,style:hint) else ...days,
      ]));
    });
  }

  Widget _rowTile(Tokens t, {required Key key, required LucideIcon icon, required Color hue, required String label, String? hint, required VoidCallback onPressed}) => GlacierPressable(
        key: key,
        onPressed: onPressed,
        semanticLabel: label,
        builder: (context, state) => GlacierFocusRing(
          visible: state.focused,
          radius: _r(t),
          child: Container(
            padding: EdgeInsets.all(t.space(3) + 2),
            decoration: BoxDecoration(
              color: t.color(state.pressed ? 'app-paper-3' : 'app-paper'),
              borderRadius: BorderRadius.circular(_r(t)),
              border: Border.all(color: t.color('app-rule')),
            ),
            child: Row(children: [
              _disc(icon, hue, size: 44),
              SizedBox(width: t.space(3)),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label, style: pageText(t, t.fontSize('sm'), weight: 'semibold')),
                  if (hint != null) ...[
                    const SizedBox(height: 2),
                    Text(hint, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'), height: 1.35)),
                  ],
                ]),
              ),
              SizedBox(width: t.space(2)),
              AppIcon(Lucide.chevronRight, size: 16, color: t.color('app-ink-3')),
            ]),
          ),
        ),
      );

  Widget _rule(Tokens t) => Container(height: t.len('glacier-hairline'), margin: EdgeInsets.symmetric(vertical: t.space(1)), color: t.color('app-rule'));

  /// A network to choose, by its face and name: Deposit's, where the wallet has more than one.
  Widget _chainChip(Tokens t, WalletChain c, bool chosen, VoidCallback onPressed) => GlacierPressable(
        key: ValueKey('wallet-home-deposit-on-${c.id}'),
        onPressed: onPressed,
        semanticLabel: c.name,
        builder: (context, state) => Container(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(2), t.space(2) - 2, t.space(3), t.space(2) - 2),
          decoration: BoxDecoration(
            color: chosen ? WalletHues.deposit.withValues(alpha: 0.14) : t.color(state.pressed ? 'app-paper-3' : 'app-paper'),
            borderRadius: BorderRadius.circular(isBevelChrome(t) ? 0 : 999),
            border: Border.all(color: chosen ? WalletHues.deposit.withValues(alpha: 0.6) : t.color('app-rule')),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            NetworkIcon(c, size: 20),
            SizedBox(width: t.space(2)),
            Text(c.name, style: pageText(t, t.fontSize('sm'), weight: chosen ? 'semibold' : 'medium', color: t.color(chosen ? 'app-ink' : 'app-ink-2'))),
          ]),
        ),
      );

  /// The network Deposit shows: the one chosen, else the wallet's first.
  WalletChain? get _depositChain {
    final id = _display.deposit;
    return id == null ? null : WalletChain.of(id);
  }

  /// Deposit: the address as a QR code and in full, for the network chosen, and what arrives there; Stardust into the app.
  List<Widget> _deposit(Tokens t) {
    final c = _mainnet ? WalletChain.monad : _depositChain;
    final address = _mainnet ? _liveAddress : c == null ? null : wallet.addressOn(c);
    if (c == null || address == null) return const [];
    final qr = Container(
      padding: EdgeInsets.all(t.space(2)),
      decoration: BoxDecoration(color: const Color(0xFFFFFFFF), borderRadius: BorderRadius.circular(isBevelChrome(t) ? 0 : 18), border: Border.all(color: t.color('app-rule'))),
      child: QrView(key: const ValueKey('wallet-home-qr'), data: address, size: 184, radius: isBevelChrome(t) ? 0 : 12, label: 'Your wallet address, as a QR code'.t),
    );
    final details = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        NetworkIcon(c, size: 24),
        SizedBox(width: t.space(2)),
        Expanded(child: Text('Your address on {network}'.tf({'network': c.name}), style: pageText(t, t.fontSize('md'), weight: 'semibold'))),
      ]),
      SizedBox(height: t.space(3)),
      Container(
        width: double.infinity,
        padding: EdgeInsets.all(t.space(3)),
        decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(_r(t, 'md'))),
        // An address reads left to right in every language.
        child: Directionality(textDirection: TextDirection.ltr, child: Text(address, key: const ValueKey('wallet-home-address'), style: pageText(t, t.fontSize('sm'), mono: true, height: 1.45))),
      ),
      SizedBox(height: t.space(2)),
      // Which network it takes coins on: sent on another, they are lost.
      Text(_mainnet ? 'Receive MON on Monad Mainnet.'.t : wallet.usingOwn ? ownFundWords() : walletReceiveWords(c), key: const ValueKey('wallet-home-deposit-words'), style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.4)),
      SizedBox(height: t.space(3)),
      Wrap(spacing: t.space(2), runSpacing: t.space(2), children: [
        _pill(t, key: const ValueKey('wallet-home-deposit-copy'), icon: Lucide.copy, label: 'Copy address'.t, hue: WalletHues.deposit, filled: true, onPressed: () => walletCopy(context, address, 'Address copied'.t)),
        _pill(t, key: const ValueKey('wallet-home-deposit-explorer'), icon: Lucide.externalLink, label: 'View on {explorer}'.tf({'explorer': c.explorerName}), onPressed: () => _go(c.addressPage(address))),
      ]),
    ]);
    return [
      if (wallet.chains.length > 1) ...[
        Wrap(key: const ValueKey('wallet-home-deposit-chains'), spacing: t.space(2), runSpacing: t.space(2), children: [
          for (final x in wallet.chains) _chainChip(t, x, x == c, () => setState(() => _depositOn = x)),
        ]),
        _gap,
      ],

      LayoutBuilder(builder:(_,box){
        final left=Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          _card(t,key:const ValueKey('wallet-receive-account'),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            _cardHead(t,LucideMore.wallet,WalletHues.deposit,widget.ledger!=null?'Ledger ${widget.ledger!.account}':wallet.usingOwn?'Uplink wallet'.t:wallet.walletName),
            _short(t,address),
            const SizedBox(height:10),
            Row(children:[NetworkIcon(c,size:20),const SizedBox(width:8),Expanded(child:Text(c.name,style:pageText(t,14,weight:'medium')))]),
          ])),_gap,
          _note(t,Lucide.shieldCheck,'Use {network} only. Confirm the address on the sending device.'.tf({'network':c.name}),hue:WalletHues.deposit),
          if(_mainnet)...[_gap,MainnetFunds(key:ValueKey(address),address:address,showAddress:false)],
        ]);
        final right=_card(t,key:const ValueKey('wallet-home-deposit'),hue:WalletHues.deposit,padding:EdgeInsets.all(box.maxWidth<380?12:20),
          child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[Center(child:FittedBox(fit:BoxFit.scaleDown,child:qr)),_gap,details]));
        if(box.maxWidth<700)return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[left,_gap,right]);
        return Row(crossAxisAlignment:CrossAxisAlignment.start,children:[Expanded(flex:4,child:left),const SizedBox(width:20),Expanded(flex:5,child:right)]);
      }),
      if (widget.ledger == null && StardustChain.current(Me.instance.chain) != null) ...[
        _gap,
        _note(t, Lucide.sparkles, 'Your Stardust is in your wallet already.'.t, mark: const StardustIcon(size: 15), key: const ValueKey('wallet-home-stardust-here')),
      ],
    ];
  }

  // ---- Withdraw to an address ----

  /// What can be sent to an address pasted in: each network's coins the wallet in use sends (the Uplink wallet's MON and
  /// Stardust; a connected wallet's coins and USDC on each network it shared).
  List<WalletAsset> get _outAssets => widget.ledger != null ? [WalletAsset.mon] : [for (final c in wallet.chains) ...wallet.assetsOn(c)];

  WalletAsset? get _outAsset {
    final id = core.walletVisibleAsset([for (final a in _outAssets) a.id], _outChosen?.id);
    return id == null ? null : WalletAsset.ofId(id);
  }

  /// What is typed as whom to pay and how much, or why it can't be paid.
  core.Typed _outTarget(WalletAsset a) => core.paymentTarget(coin: a.id, typed: _outTo.text, from: (_mainnet ? _liveAddress : wallet.addressOn(a.chain)) ?? '');
  core.Typed _outValue(WalletAsset a) => core.paymentAmount(coin: a.id, typed: _outAmount.text, held: balanceFor(a).held?.toString());

  /// Why the address can't be sent to, in words; null where it can, or nothing is typed yet.
  String? _outAddressWhy(WalletAsset a) => core.walletEntry(_outTo.text) == null
      ? null
      : switch (_outTarget(a).no) {
          null => null,
          core.MoneyNo.ownAddress => 'That is your own address.'.t,
          core.MoneyNo.theContract => 'That is the {coin} contract itself, not an address to send to.'.tf({'coin': a.label}),
          _ => 'That isn\'t an address on {network}.'.tf({'network': a.chain.name}),
        };

  /// Why Review and send can't be pressed yet; null where it can.
  String? _outWhy(WalletAsset a) {
    if (core.walletEntry(_outTo.text) == null) return 'Paste the address to send to.'.t;
    return _outAddressWhy(a) ??
        switch (_outValue(a).no) {
          null => null,
          core.MoneyNo.noAmount => 'Say how much to send.'.t,
          core.MoneyNo.tooMuch => 'Your wallet holds {amount}.'.tf({'amount': a.amount(balanceFor(a).held!)}),
          _ => 'That isn\'t an amount.'.t,
        };
  }

  Future<void> _outPaste() async {
    if (sending) return;
    final revision = ++_pasteRevision;
    final asset = _outAsset;
    final previous = _outTo.text;
    final clipboard = await readClipboardText(context);
    if (!mounted) return;
    final text = core.walletPaste(
      clipboard: clipboard, sameRevision: revision == _pasteRevision, sending: sending,
      sameAsset: _outAsset == asset, sameText: _outTo.text == previous,
    );
    if (text == null) return;
    _outTo.text = text;
    edited();
  }

  /// Fills in all that is held; a network's own coin less nothing, so the fee is the wallet's to say it can't pay.
  void _outAll(WalletAsset a) {
    final held = balanceFor(a).held;
    if (held == null) return;
    _outAmount.text = coinsWords(held, places: a.places);
    edited();
  }

  /// Asked once more with the amount, its network and the whole address (the Uplink wallet asks on its own sheet, with
  /// the fee, once the transfer is worked out), then sent.
  void _outAsk() {
    final a = _outAsset;
    if (a == null || _outWhy(a) != null || sending) return;
    final to = _outTarget(a).it!, v = BigInt.parse(_outValue(a).it!);
    _pasteRevision++;
    if (widget.ledger != null || wallet.usingOwn) {
      unawaited(_outSend(a, v, to));
      return;
    }
    core.PayReview review(WalletAsset coin, String recipient, String amount) => (
      coin: coin.id,
      from: wallet.addressOn(coin.chain) ?? '',
      to: recipient,
      amount: amount,
      friend: '',
      chat: '',
      note: '',
      request: null,
    );
    final shown = review(a, to, '$v');
    final session = wallet.session;
    showChoices(context, title: 'Send {amount} to {address} on {network}? It can\'t be taken back.'.tf({'amount': a.amount(v), 'address': to, 'network': a.chain.name}), choices: [
      Choice('Send {amount}'.tf({'amount': a.amount(v)}), Lucide.send, () {
        if (!mounted || sending) return;
        final current = _outAsset;
        if (current == null ||
            !core.payCheck(
              shown: shown,
              current: review(current, _outTarget(current).it ?? '', _outValue(current).it ?? ''),
              sameSession: wallet.session == session,
              ready: wallet.ready,
              own: wallet.usingOwn,
              valid: _outWhy(current) == null,
            )) {
          toast(context, 'The wallet or transfer changed. Review it again.'.t);
          return;
        }
        unawaited(_outSend(a, v, to));
      }, hint: 'Your wallet shows the transfer and asks you to approve it.'.t),
    ]);
  }

  /// No conversation: nothing is written into a chat, and nobody is named on the approval sheet.
  Future<void> _outSend(WalletAsset a, BigInt v, String to) {
    final from = _mainnet ? _liveAddress : null;
    final ledger = widget.ledger;
    final page = _place;
    final recent = _recipients;
    final selected = wallet;
    bool current() =>
        mounted &&
        identical(selected, wallet) &&
        _mainnet &&
        _outAsset == a && _place == page &&
        _liveAddress == from &&
        identical(ledger, widget.ledger) &&
        _outTarget(a).it == to &&
        _outValue(a).it == v.toString();
    Future<bool> approve(OwnSendQuote q) async => current() && await approveOwnSend(context, q, from: from, ledger: ledger != null) && current();
    return sendCoins(
      () => ledger != null
          ? ledger.sendMon(to: to, amount: v, current: current, approve: approve)
          : from == null || a != WalletAsset.mon
          ? selected.send(asset: a, to: to, value: v, address: '', approve: from != null ? approve : (q) => approveOwnSend(context, q))
          : selected.sendMainnetMon(from: from, to: to, value: v, approve: approve),
      (it) {
        setState(() {
          sending = false;
          _timeline.clear();
          if(recent!=null)unawaited(recent.remember(to));
          _outSent = (asset: a, value: v, to: to, tx: it.hash);
          _outTo.clear();
          _outAmount.clear();
          clearBalances();
        });
        toast(context, 'Sent {amount}'.tf({'amount': a.amount(v)}));
      },
    );
  }

  /// A coin to choose for Withdraw's form: its mark, its name and what is held of it.
  Widget _outChip(Tokens t, WalletAsset a, bool chosen) => GlacierPressable(
        key: ValueKey('wallet-home-out-asset-${a.id}'),
        onPressed: sending
            ? null
            : () => setState(() {
                  _pasteRevision++;
                  _outChosen = a;
                  problem = null;
                }),
        semanticLabel: a.label,
        builder: (context, state) => Container(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(2), t.space(2) - 2, t.space(3), t.space(2) - 2),
          decoration: BoxDecoration(
            color: chosen ? WalletHues.withdraw.withValues(alpha: 0.14) : t.color(state.pressed ? 'app-paper-3' : 'app-paper'),
            borderRadius: BorderRadius.circular(isBevelChrome(t) ? 0 : 999),
            border: Border.all(color: chosen ? WalletHues.withdraw.withValues(alpha: 0.6) : t.color('app-rule')),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            CoinIcon(a, size: 22),
            SizedBox(width: t.space(2)),
            Text(a.label, style: pageText(t, t.fontSize('sm'), weight: chosen ? 'semibold' : 'medium', color: t.color(chosen ? 'app-ink' : 'app-ink-2'))),
          ]),
        ),
      );

  /// A field's name over it.
  Widget _outLabel(Tokens t, String words) => Padding(
        padding: EdgeInsets.only(bottom: t.space(2)),
        child: Text(words, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink-2'))),
      );

  /// Scope recent recipients to the selected account and wallet.
  WalletRecents? get _recipients {
    final holder=_firstAddress?.toLowerCase();
    if(holder==null)return null;
    if(_recent?.sender!=holder||_recent?.active!=true)_recent=WalletRecents(holder);
    return _recent;
  }

  void _suggest(String address){
    if(sending)return;
    _pasteRevision++;
    _outTo.value=TextEditingValue(text:address,selection:TextSelection.collapsed(offset:address.length));
    edited();
  }

  Widget _suggestions(Tokens t){
    final toContact=_place==WalletPlace.send;
    final source=_recipients;
    final asset=_outAsset;
    if(source==null||asset==null)return const SizedBox.shrink();
    final people=toContact?_friends:const <Buddy>[];

    return FutureBuilder<List<String>>(
      key:ObjectKey(source),future:source.addresses,builder:(context,snapshot){
        final past=source.active?snapshot.data??const <String>[]:const <String>[];
        final items=<Widget>[];
        final used=<String>{};
        Widget option(String address,Buddy? friend){
          final person=friend==null?null:Person(address:'@${friend.username}',name:friend.shown);
          return SettingRow(
            label:friend?.shown??shortAddress(address),
            icon:person==null?const AppIcon(LucideMore.wallet,size:19):Avatar(people:[person],size:32,presence:false),
            hint:friend==null?Text(asset.chain.name):_short(t,address),
            onPress:sending?null:()=>_suggest(address),
          );
        }
        if(toContact){
          final friends=people.where((b)=>wallet.book.of(b.id)?.card.addressOn(asset.chain)!=null).toList();
          final order={for(final (i,address) in past.indexed)address.toLowerCase():i};
          int rank(Buddy b)=>order[wallet.book.of(b.id)?.card.addressOn(asset.chain)?.toLowerCase()]??past.length;
          friends.sort((a,b){
            final sent=rank(a).compareTo(rank(b));
            return sent!=0?sent:wallet.book.of(b.id)!.at.compareTo(wallet.book.of(a.id)!.at);
          });
          for(final b in friends){
            final dest=wallet.book.of(b.id)!.card.addressOn(asset.chain)!;
            if(used.add(dest.toLowerCase()))items.add(option(dest,b));
            if(items.length==5)break;
          }
        }else{
          for(final dest in past){items.add(option(dest,null));}
        }
        return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          PaneSection(title:toContact?'Recent contacts'.t:'Recent wallets'.t,children:[
            if(items.isEmpty)SettingRow(label: toContact?'No shared addresses yet'.t:'No recent wallets'.t,icon:AppIcon(toContact?Lucide.users:WalletIcons.history,size:19),
              hint:Text(toContact?'Addresses shared by your contacts appear here.'.t:'Addresses you send to appear here.'.t)),
            ...items,
            if(toContact&&widget.ledger==null&&people.isNotEmpty)
              SettingRow(key:const ValueKey('wallet-show-contacts'),label:_contactsOpen?'Hide contacts'.t:'All contacts'.t,icon:const AppIcon(WalletIcons.addressBook,size:18),onPress:_showRecipients),
          ]),
        ]);
      });
  }

  bool _contactsOpen=false;
  void _showRecipients()=>setState(()=>_contactsOpen=!_contactsOpen);
  Widget _transferPane(Tokens t){
    final form=_sendOut(t);
    return LayoutBuilder(builder:(_,box){
      final two=box.maxWidth>=780;
      final suggestions=_suggestions(t);
      final list=Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        if(!two)...[suggestions,_gap],
        if(_place==WalletPlace.send&&_contactsOpen&&widget.ledger==null)...[..._send(t),_gap],
        form,
      ]);
      if(!two)return list;
      return Row(crossAxisAlignment:CrossAxisAlignment.start,children:[Expanded(child:list),const SizedBox(width:18),SizedBox(width:245,child:suggestions)]);
    });
  }

  Widget _sendOut(Tokens t) {
    final assets = _outAssets;
    final a = _outAsset;
    final hue = _place==WalletPlace.send ? WalletHues.send : WalletHues.withdraw;
    if (a == null) return const SizedBox.shrink();
    final held = balanceFor(a);
    final addressWhy = _outAddressWhy(a);
    final why = _outWhy(a);
    final sent = _outSent;
    final own = widget.ledger != null || wallet.usingOwn;
    final walletName = widget.ledger!=null ? 'Ledger' : wallet.walletName;
    final hint = sending
        ? (widget.ledger!=null ? 'Waiting for {wallet}…'.tf({'wallet':'Ledger'}) : own ? 'Working out the fee, then asking you to approve it.'.t : (wallet.onPhone ? 'Approve it in {wallet}, then come back here.'.tf({'wallet': walletName}) : 'Approve it in {wallet} on your phone.'.tf({'wallet': walletName})))
        : (problem ?? why);
    return _card(
      t,
      key: const ValueKey('wallet-home-out'),
      hue: hue,
      padding: EdgeInsets.all(t.space(5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _cardHead(t, _place == WalletPlace.send ? WalletIcons.arrowUpRight : WalletIcons.handWithdraw, hue, 'Send to an address'.t),
        Text('An exchange, another wallet of yours, anyone\'s: paste the address they give you for {network}.'.tf({'network': _mainnet ? 'Monad Mainnet'.t : a.chain.name}), style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'), height: 1.4)),
        SizedBox(height: t.space(4)),
        _outLabel(t, 'What to send'.t),
        Wrap(key: const ValueKey('wallet-home-out-assets'), spacing: t.space(2), runSpacing: t.space(2), children: [for (final x in assets) _outChip(t, x, x == a)]),
        SizedBox(height: t.space(2)),
        Row(children: [
          NetworkIcon(a.chain, size: 16),
          SizedBox(width: t.space(1) + 2),
          Expanded(child: Text(a.native ? '{network}\'s own coin'.tf({'network': a.chain.name}) : '{coin} on {network}'.tf({'coin': a.name, 'network': a.chain.name}), style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')))),
        ]),
        SizedBox(height: t.space(4)),
        _outLabel(t, 'To'.t),
        Row(children: [
          Expanded(
            child: GlacierInput(
              key: const ValueKey('wallet-home-out-to'),
              controller: _outTo,
              placeholder: _addressHint,
              ariaLabel: 'The address to send to'.t,
              autoCorrect: false,
              spellCheck: false,
              maxLength: 120,
              disabled: sending,
              onChange: (_) {
                _pasteRevision++;
                edited();
              },
            ),
          ),
          SizedBox(width: t.space(2)),
          _pill(t, key: const ValueKey('wallet-home-out-paste'), icon: Lucide.clipboardPaste, label: 'Paste'.t, onPressed: () => unawaited(_outPaste())),
        ]),
        if (core.walletEntry(_outTo.text) != null) ...[
          SizedBox(height: t.space(2)),
          addressWhy != null
              ? _note(t, Lucide.circleAlert, addressWhy, hue: hue, key: const ValueKey('wallet-home-out-bad'))
              : Row(key: const ValueKey('wallet-home-out-good'), children: [
                  AppIcon(WalletIcons.sealCheck, size: 15, color: WalletHues.deposit),
                  SizedBox(width: t.space(2)),
                  Flexible(child: Text('An address on {network}:'.tf({'network': a.chain.name}), style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2')))),
                  SizedBox(width: t.space(1)),
                  _short(t, _outTarget(a).it!),
                ]),
        ],
        SizedBox(height: t.space(4)),
        _outLabel(t, 'How much'.t),
        Row(children: [
          Expanded(
            child: GlacierInput(
              key: const ValueKey('wallet-home-out-amount'),
              controller: _outAmount,
              placeholder: a.native ? '0.05' : '25',
              ariaLabel: 'How much {coin}'.tf({'coin': a.label}),
              inputMode: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9.,]'))],
              maxLength: 40,
              disabled: sending,
              onChange: (_) => edited(),
            ),
          ),
          SizedBox(width: t.space(2)),
          Text(a.symbol, style: pageText(t, t.fontSize('md'), weight: 'semibold', color: t.color('app-ink-2'))),
          if (!a.native && held.held != null && held.held! > BigInt.zero) ...[
            SizedBox(width: t.space(2)),
            _pill(t, key: const ValueKey('wallet-home-out-all'), icon: WalletIcons.stack, label: 'All of it'.t, onPressed: () => _outAll(a)),
          ],
        ]),
        SizedBox(height: t.space(2)),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('You hold'.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
          SizedBox(width: t.space(2)),
          Flexible(child: _holding(t, a, size: t.fontSize('md'))),
        ]),
        SizedBox(height: t.space(2)),
        _note(t, WalletIcons.gasPump, own ? 'The network\'s fee is paid in MON, and shown before anything is sent.'.t : (a.native ? 'Your wallet adds the network\'s fee.'.t : 'Your wallet pays the network\'s fee in {coin}, so it needs a little {coin} too.'.tf({'coin': WalletAsset.nativeOf(a.chain).symbol})), hue: WalletHues.balances),
        SizedBox(height: t.space(2)),
        _note(t, WalletIcons.scan, 'Check the address and its network before sending: coins sent to a wrong address, or on a network the other side doesn\'t take, are lost.'.t, hue: WalletHues.network, key: const ValueKey('wallet-home-withdraw-elsewhere')),
        SizedBox(height: t.space(2)),
        _note(t, Lucide.triangleAlert, 'Coins sent can\'t be taken back'.t, hue: WalletHues.withdraw),
        SizedBox(height: t.space(4)),
        Wrap(spacing: t.space(2), runSpacing: t.space(2), crossAxisAlignment: WrapCrossAlignment.center, children: [
          Opacity(
            opacity: why == null && !sending ? 1 : 0.5,
            child: _pill(
              t,
              key: const ValueKey('wallet-home-out-send'),
              icon: Lucide.send,
              label: sending ? (own ? 'Sending…'.t : 'Waiting for {wallet}…'.tf({'wallet': walletName})) : (why == null ? 'Review and send {amount}'.tf({'amount': a.amount(BigInt.parse(_outValue(a).it!))}) : 'Review and send'.t),
              hue: hue,
              filled: true,
              onPressed: why == null && !sending ? _outAsk : () {},
            ),
          ),
          if (sending && !own && wallet.walletLink != null)
            _pill(t, key: const ValueKey('wallet-home-out-open'), icon: Lucide.externalLink, label: 'Open {wallet}'.tf({'wallet': walletName}), onPressed: () => unawaited(wallet.openWallet())),
          if (sending && !own) _pill(t, key: const ValueKey('wallet-home-out-stop'), icon: Lucide.x, label: 'Stop waiting'.t, onPressed: wallet.stopWaiting),
        ]),
        if (hint != null) ...[
          SizedBox(height: t.space(2)),
          Text(
            hint,
            key: const ValueKey('wallet-home-out-hint'),
            style: unsure && !sending ? pageText(t, t.fontSize('xs'), color: t.color('app-ink'), weight: 'semibold', height: 1.4) : pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'), height: 1.4),
          ),
        ],
        // It opens under the button once it has gone, its ring drawn and then its tick.
        Unfold(from: Alignment.topCenter, child: sent == null ? null : Padding(
          padding: EdgeInsets.only(top: t.space(4)),
          child: Container(
            key: const ValueKey('wallet-home-out-sent'),
            padding: EdgeInsets.all(t.space(3)),
            decoration: BoxDecoration(color: WalletHues.deposit.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(_r(t, 'md'))),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: t.space(2),
              runSpacing: t.space(2),
              children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  DrawnSeal(key: ValueKey(sent.tx), size: 32, color: WalletHues.deposit),
                  SizedBox(width: t.space(3)),
                  Flexible(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Sent {amount}'.tf({'amount': sent.asset.amount(sent.value)}), style: pageText(t, t.fontSize('sm'), weight: 'semibold')),
                      _short(t, sent.to),
                    ]),
                  ),
                ]),
                _pill(t, key: const ValueKey('wallet-home-out-tx'), icon: Lucide.externalLink, label: 'View on {explorer}'.tf({'explorer': sent.asset.chain.explorerName}), onPressed: () => _go(sent.asset.chain.txPage(sent.tx))),
              ],
            ),
          ),
        )),
      ]),
    );
  }

  /// Withdraw: coins to any address, to a friend, Stardust out of the app, and Stardust put aside for posts in paid
  /// circles.
  List<Widget> _withdraw(Tokens t) => [
    _transferPane(t),
    SizedBox(height: t.space(3)),
        _rowTile(t, key: const ValueKey('wallet-home-withdraw-friend'), icon: WalletIcons.arrowUpRight, hue: WalletHues.send, label: 'Send coins to a friend'.t, hint: 'Choose a friend: the coins go to the address they shared.'.t, onPressed: () => choose(WalletPlace.send)),
        _gap,
        // Stardust put aside for posts in paid circles, and taking it back (lib/ui/circles/circle_paid.dart).
        const PostBalancesSection(),
      ];

  /// A friend's row on Send and request: who, and the address they shared. Pressed, coins are sent to them; at its end,
  /// asking them for some and sharing one's own address.
  Widget _friendRow(Tokens t, Buddy b) {
    final address = '@${b.username}';
    final WalletFriend friend = (id: b.id, name: b.shown, address: address, write: (String words) => Friends.instance.sendText(address, words));
    final theirs = wallet.book.of(b.id)?.card.address;
    return GlacierPressable(
      key: ValueKey('wallet-home-friend-send-${b.id}'),
      onPressed: () => openSendCoins(context, friend, wallet: widget.wallet),
      semanticLabel: 'Send coins'.t,
      builder: (context, state) => GlacierFocusRing(
        visible: state.focused,
        radius: _r(t, 'md'),
        child: Container(
          padding: EdgeInsets.all(t.space(2)),
          decoration: BoxDecoration(color: state.pressed ? t.color('app-paper-2') : null, borderRadius: BorderRadius.circular(_r(t, 'md'))),
          child: Row(children: [
            Avatar(people: [Person(address: address, name: b.shown)], size: 40, presence: false),
            SizedBox(width: t.space(3)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(b.shown, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold')),
                if (theirs != null)
                  Row(children: [
                    AppIcon(WalletIcons.sealCheck, size: 12, color: WalletHues.deposit),
                    SizedBox(width: t.space(1)),
                    Flexible(child: _short(t, theirs)),
                  ])
                else
                  Text('No wallet address shared yet'.t, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
              ]),
            ),
            SizedBox(width: t.space(2)),
            _round(t, key: ValueKey('wallet-home-friend-request-${b.id}'), icon: WalletIcons.arrowDownLeft, hue: WalletHues.balances, label: 'Request coins'.t, onPressed: () => unawaited(push<void>(context, (_) => RequestCoinsScreen(name: friend.name, write: friend.write, wallet: widget.wallet)))),
            SizedBox(width: t.space(2)),
            _round(t, key: ValueKey('wallet-home-friend-share-${b.id}'), icon: Lucide.keyRound, hue: WalletHues.wallet, label: 'Share my wallet address'.t, onPressed: () => shareWalletAddress(context, friend, wallet: widget.wallet)),
          ]),
        ),
      ),
    );
  }

  /// Send and request: each friend, or the way to Contacts with none yet.
  List<Widget> _send(Tokens t) {
    final friends = _friends;
    if (friends.isEmpty) {
      return [
        _card(
          t,
          key: const ValueKey('wallet-home-no-friends'),
          padding: EdgeInsets.all(t.space(6)),
          child: Column(children: [
            _disc(Lucide.users, WalletHues.send, size: 56),
            SizedBox(height: t.space(4)),
            Text('Add friends in Contacts to send them coins.'.t, textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.45)),
            SizedBox(height: t.space(4)),
            _pill(t, key: const ValueKey('wallet-home-contacts'), icon: WalletIcons.addressBook, label: 'Contacts'.t, hue: WalletHues.send, filled: true, onPressed: () => AppShell.maybeOf(context)?.go('contacts')),
          ]),
        ),
      ];
    }
    return [
      _card(
        t,
        key: const ValueKey('wallet-home-friends'),
        padding: EdgeInsets.all(t.space(2)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, b) in friends.indexed) ...[
            if (i > 0) _rule(t),
            _friendRow(t, b),
          ],
        ]),
      ),
      _gap,
      _note(t, WalletIcons.arrowsLeftRight, 'Coins sent and asked for in a chat are cards in that chat.'.t, hue: WalletHues.send),
    ];
  }

  /// What an address on Monad starts with, shown in an empty address field: the same in every language, so not a phrase.
  static const _addressHint = '0x…';

  /// The wallet Stardust is in, for the explorer's rows: the one linked to the account (Stardust v2), else this one's
  /// address on Monad.
  String? get _stardustAddress {
    final linked = Me.instance.chain?.wallet;
    if (linked != null) return readAddress(linked) ?? linked;
    final c = wallet.chains.firstOrNull;
    return c == null ? null : wallet.addressOn(c);
  }

  /// Stardust: the count in full, the ways to earn it, what is on chain and locked, moving it, and the explorer.
  List<Widget> _stardust(Tokens t) {
    final me = Me.instance;
    final gold = stardustGold(t);
    final address = _stardustAddress;
    final sale = widget.ledger == null && !StoreBuild.on && StardustHere.spends && identical(wallet, Wallet.instance) ? StardustPurchase.current() : null;
    Widget way(String key, LucideIcon icon, String label, String tip, VoidCallback onPressed) => Expanded(child: SoulsWay(key: ValueKey('wallet-home-way-$key'), icon: icon, label: label, tip: tip, onPressed: onPressed));
    return [
      _card(
        t,
        key: const ValueKey('wallet-home-stardust-card'),
        hue: gold,
        padding: EdgeInsets.all(t.space(5)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(width: 64, height: 64, alignment: Alignment.center, decoration: BoxDecoration(shape: BoxShape.circle, color: gold.withValues(alpha: 0.16)), child: SoulFlame(size: 34, twinkleOn: _stardustAmount)),
            SizedBox(width: t.space(4)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Stardust'.t, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink-2'))),
                FittedBox(fit:BoxFit.scaleDown,child:_figure(t, _stardustCount, '', size: t.fontSize('3xl'), key: const ValueKey('wallet-home-stardust-count'), ink: gold)),
                if (_unlinked)
                  Text('No wallet is linked to your account yet.'.t, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')))
                else if (me.souls < (_stardustAmount ?? 0))
                  Text('{n} available to spend'.tf({'n': groupedCoins(BigInt.from(me.souls), places: 0)}), style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
              ]),
            ),
          ]),
        ]),
      ),
      if (sale != null && sale.active) ...[
        _gap,
        PaneSection(children: [
          SettingRow(
            key: const ValueKey('wallet-buy-stardust'),
            icon: CoinIcon(WalletAsset.usdcMonad, size: 24),
            label: 'Buy Stardust',
            hint: sale.pending == null ? Text(WalletAsset.usdcMonad.label) : Text('Waiting for confirmation…'.t),
            onPress: () async {
              if (!sale.active) return;
              await push<void>(context, (_) => StardustBuyPage(purchase: sale, open: widget.open));
              if (mounted && sale.active) _readAgain();
            },
          ),
        ]),
      ],
      if (StardustChain.current(me.chain) case final chain?) ...[_gap, ChainStardustCard(chain: chain, displayBalance: _stardustAmount)]
      else ...[_gap, launchOffer()],
      _gap,
      _card(
        t,
        key: const ValueKey('wallet-home-stardust-ways'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _cardHead(t, WalletIcons.gift, gold, 'How to earn Stardust'.t, end: _round(t, key: const ValueKey('wallet-home-stardust-guide'), icon: Lucide.circleQuestionMark, hue: gold, label: 'How to earn Stardust'.t, onPressed: () => unawaited(showStardustGuide(context)))),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            way('feedback', LucideMore.bug, 'Feedback'.t, 'Share feedback'.t, () => FeedbackButton.open(context)),
            way('invite', Lucide.userPlus, 'Invite'.t, 'Invite friends'.t, () => unawaited(push<void>(context, (_) => const ReferralPage()))),
            if (!StoreBuild.on) way('shop', LucideMore.store, 'Shop'.t, 'Name effects'.t, () => unawaited(push<void>(context, (_) => const ShopPage()))),
          ]),
        ]),
      ),
      if (me.locked case final locked?) ...[_gap, LockedSoulsCard(locked: locked, onVerify: () => openSettingsMe(context))],
      // The token, the bridge and this wallet's Stardust on the explorer: off an iPhone, as on the wallet's own page.
      if (StardustHere.spends && address != null) ...[
        _gap,
        StardustChainLinks(address: address, open: widget.open),
      ],
    ];
  }

  /// Activity: every network's transfers on its explorer; what was sent and asked for in chats is in those chats.
  List<Widget> _activity(Tokens t) {
    final rows = [for (final c in wallet.chains) if (wallet.addressOn(c) case final a?) (c, a)];
    return [
      _card(
        t,
        key: const ValueKey('wallet-home-activity'),
        padding: EdgeInsets.all(t.space(2)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, (c, a)) in rows.indexed) ...[
            if (i > 0) _rule(t),
            GlacierPressable(
              key: ValueKey('wallet-home-activity-${c.id}'),
              onPressed: () => _go(c.addressPage(a)),
              semanticLabel: 'View on {explorer}'.tf({'explorer': c.explorerName}),
              builder: (context, state) => GlacierFocusRing(
                visible: state.focused,
                radius: _r(t, 'md'),
                child: Container(
                  padding: EdgeInsets.all(t.space(3)),
                  decoration: BoxDecoration(color: state.pressed ? t.color('app-paper-2') : null, borderRadius: BorderRadius.circular(_r(t, 'md'))),
                  child: Row(children: [
                    NetworkIcon(c, size: 36),
                    SizedBox(width: t.space(3)),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(c.name, style: pageText(t, t.fontSize('sm'), weight: 'semibold')),
                        Text('View on {explorer}'.tf({'explorer': c.explorerName}), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
                      ]),
                    ),
                    SizedBox(width: t.space(2)),
                    _short(t, a),
                    SizedBox(width: t.space(3)),
                    AppIcon(Lucide.externalLink, size: 16, color: WalletHues.activity),
                  ]),
                ),
              ),
            ),
          ],
        ]),
      ),
      if (rows.length == 1) ...[
        SizedBox(height: t.space(2)),
        Text('Each opens {explorer} in your browser.'.tf({'explorer': rows.first.$1.explorerName}), style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
      ],
      _gap,
      _note(t, WalletIcons.arrowsLeftRight, 'Coins sent and asked for in a chat are cards in that chat.'.t, hue: WalletHues.send),
    ];
  }
}
