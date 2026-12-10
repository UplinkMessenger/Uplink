/// The wallet's own page, the whole window's (Matt, 2026-12-10: "add a wallet icon in the sidebar to open the wallet, it
/// should use the same kinda wallet as the popup wallet in DMs make it have tons of iconography and clear numbers and
/// places to withdraw and deposit etc make it a full screen experience with a sidebar and main content area"). The
/// rail's wallet ring opens it in the pane (lib/ui/shell.dart), with the list put away beside it while it is open, so
/// the window is the wallet's: a sidebar of its places at the start, and the place chosen in the main area. Narrower
/// than [WalletHome.sidebarAt] (a phone), the places are a row of chips over it.
///
/// Drawn as the chat's wallet drawer is (lib/ui/wallet/wallet_panel.dart): cards on the page's ground, a coloured disc
/// for each thing (lib/ui/wallet/wallet_icons.dart has the pictures the app's set had none of), coins by their own
/// marks, and every number large, its decimals quieter, grouped by thousands.
///
/// The places ([WalletPlace]):
/// - **Overview**: what the wallet holds, coin by coin, and its Stardust; the five things to do; its networks.
/// - **Balances**: each network's coins.
/// - **Deposit**: the address as a QR code and in full, the network to send on, and the steps.
/// - **Withdraw**: coins to a friend, Stardust out of the app (where it moves: off an iPhone, before Stardust v2), and
///   Stardust put aside for posts in paid circles.
/// - **Send and request**: each friend, with Send coins, Request coins and Share my wallet address.
/// - **Stardust**: the count, what is on chain, locked and on its way, and the ways to earn it.
/// - **Activity**: every transfer, on each network's explorer.
/// - **Settings**: the wallet's own page (WalletScreen): which wallet, connecting another, letting go.
///
/// Not in the App Store build (lib/store_build.dart), which leaves out the wallet: the rail has no ring for it there.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../analytics/analytics.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../art/lucide.g.dart';
import '../../art/lucide_more.dart';
import '../../desktop/ui/qr.dart';
import '../../friends/buddies.dart';
import '../../friends/friends.dart';
import '../../kit/settings_kit.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../me/me.dart' show Me;
import '../../sms.dart' show Person, Sms;
import '../../stardust/stardust_here.dart';
import '../../stardust/stardust_v2.dart' show StardustV2;
import '../../store_build.dart';
import '../../wallet/chains.dart';
import '../../wallet/payments.dart' show WalletBook;
import '../../wallet/wallet.dart';
import '../circles/circle_paid.dart' show PostBalancesSection;
import '../common.dart';
import '../dialup/bevel.dart' show isBevelChrome;
import '../feedback_screen.dart' show FeedbackButton;
import '../market/market_forms.dart' show openSettingsMe;
import '../nav_bar.dart' show HoverTip;
import '../referral_page.dart';
import '../shell.dart' show AppShell;
import '../shop_page.dart';
import '../souls.dart' show LockedSoulsCard, SoulFlame, SoulsWay, soulsCount, stardustGold;
import '../stardust_guide.dart' show showStardustGuide;
import '../stardust_onchain.dart' show ChainStardustCard;
import 'coin_icon.dart';
import 'stardust_links.dart';
import 'stardust_move.dart';
import 'wallet_cards.dart' show WalletFriend, openSendCoins, shareWalletAddress;
import 'wallet_icons.dart';
import 'wallet_request.dart';
import 'wallet_screen.dart';

/// What each of the wallet's things is, at a glance: the chat drawer's colours (wallet_panel.dart), and a few more.
abstract final class WalletHues {
  static const wallet = Color(0xFFE39B2F);
  static const send = Color(0xFF2F80ED);
  static const deposit = Color(0xFF1FA971);
  static const withdraw = Color(0xFFE5673A);
  static const balances = Color(0xFF0EA5B7);
  static const activity = Color(0xFF8B5CF6);
  static const network = Color(0xFF6366F1);
}

/// The wallet page's places, in its sidebar's order.
enum WalletPlace {
  overview(label: 'Overview', hint: 'What your wallet holds, and what you can do with it.', icon: WalletIcons.overview),
  balances(label: 'Balances', hint: 'Every coin you hold, network by network.', icon: WalletIcons.chartPie),
  deposit(label: 'Deposit', hint: 'Your address, and how to send coins to it.', icon: WalletIcons.trayDown),
  withdraw(label: 'Withdraw', hint: 'Take coins and Stardust out of your wallet.', icon: WalletIcons.trayUp),
  send(label: 'Send and request', hint: 'Send coins to a friend, ask one for some, or share your address.', icon: WalletIcons.arrowsLeftRight),
  stardust(label: 'Stardust', hint: 'What you have earned, where it is, and ways to earn more.', icon: Lucide.sparkles),
  activity(label: 'Activity', hint: 'Every transfer your wallet has made, on each network\'s explorer.', icon: WalletIcons.history),
  settings(label: 'Settings', hint: 'Which wallet is used here, and connecting another.', icon: LucideMore.settings);

  const WalletPlace({required this.label, required this.hint, required this.icon});

  /// Its name and its line under the name, in English: [WalletPlace.label]`.t` says them.
  final String label;
  final String hint;
  final LucideIcon icon;

  /// Its colour: the drawer's for the things it has, Stardust's gold, Settings in the ink.
  Color hue(Tokens t) => switch (this) {
        overview => WalletHues.wallet,
        balances => WalletHues.balances,
        deposit => WalletHues.deposit,
        withdraw => WalletHues.withdraw,
        send => WalletHues.send,
        stardust => stardustGold(t),
        activity => WalletHues.activity,
        settings => t.color('app-ink-2'),
      };
}

/// [units] for the wallet page's big numbers: cut to [most] decimals, as the drawer's are (coinsAbout), with the whole
/// part grouped by thousands ("12,345.67"), as Stardust's count is (soulsCount).
@visibleForTesting
String groupedCoins(BigInt units, {required int places, int most = 4}) {
  final words = coinsAbout(units, places: places, most: places < most ? places : most);
  final negative = words.startsWith('-');
  final body = negative ? words.substring(1) : words;
  final dot = body.indexOf('.');
  final whole = dot < 0 ? body : body.substring(0, dot);
  final part = dot < 0 ? '' : body.substring(dot);
  final grouped = whole.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  return '${negative ? '-' : ''}$grouped$part';
}

/// Where the faucet that gives Monad's test coins is.
const monadFaucet = 'https://faucet.monad.xyz';

class WalletHome extends StatefulWidget implements UsagePage {
  const WalletHome({super.key, this.place = WalletPlace.overview, this.wallet, this.open});

  /// The place shown first.
  final WalletPlace place;

  /// For a test; the app's own otherwise.
  final Wallet? wallet;

  /// Opens an explorer's page or the faucet; the browser unless a test says.
  final OpenUrl? open;

  /// How wide the page must be for its sidebar beside the place; narrower, the places are chips over it.
  static const sidebarAt = 720.0;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'wallet/home';

  @override
  State<WalletHome> createState() => WalletHomeState();
}

class WalletHomeState extends State<WalletHome> with WidgetsBindingObserver, WalletAttending<WalletHome> {
  @override
  Wallet get wallet => widget.wallet ?? Wallet.instance;

  late WalletPlace _place = widget.place;

  /// The place shown.
  WalletPlace get place => _place;

  /// The network Deposit shows the address of, where the wallet has more than one.
  WalletChain? _depositOn;

  final _scroll = ScrollController();

  /// What each coin holds once read, by the address it was read for and the coin's id; and which were asked.
  final Map<String, BigInt?> _holds = {};
  final Set<String> _asked = {};

  @override
  void initState() {
    super.initState();
    attendWallet();
    unawaited(wallet.load());
    // Stardust's count and what is on chain come with the souls message; friends as they are heard.
    Me.instance.addListener(walletChanged);
    Buddies.instance.addListener(walletChanged);
    WalletBook.instance.addListener(walletChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final app = AppState.maybeOf(context);
      if (app != null) WalletBook.instance.attach(app);
    });
  }

  @override
  void dispose() {
    WalletBook.instance.removeListener(walletChanged);
    Buddies.instance.removeListener(walletChanged);
    Me.instance.removeListener(walletChanged);
    leaveWallet();
    _scroll.dispose();
    super.dispose();
  }

  /// Shows [p] in the main area, from its head.
  void choose(WalletPlace p) {
    if (p == _place) return;
    setState(() => _place = p);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _readAgain() => setState(() {
        _asked.clear();
        _holds.clear();
      });

  /// What [a] holds: whether it has been read yet, and what was read (null where it couldn't be).
  ({bool read, BigInt? held}) _held(WalletAsset a) {
    final key = '${wallet.addressOn(a.chain) ?? ''}|${a.id}';
    if (_asked.add(key)) {
      unawaited(wallet.balance(a.chain, asset: a.native ? null : a).then((b) {
        if (mounted) setState(() => _holds[key] = b);
      }, onError: (_) {
        if (mounted) setState(() => _holds[key] = null);
      }));
    }
    return (read: _holds.containsKey(key), held: _holds[key]);
  }

  void _go(String url) => unawaited((widget.open ?? Sms.instance.openLink)(url));

  /// The address shown first: the wallet's on its first network.
  String? get _firstAddress => wallet.chains.isEmpty ? null : wallet.addressOn(wallet.chains.first);

  bool get _test => wallet.usingOwn && OwnChain.chain == WalletChain.monadTestnet;

  /// Stardust moved in and out of the app as a token: the Uplink wallet's, where the token is and Stardust v2 is not (in
  /// v2 the chain is the only ledger, so it is in the wallet already), and off an iPhone (StardustHere).
  bool get _movesStardust => wallet.usingOwn && WalletAsset.stardust != null && Me.instance.chain == null && StardustHere.spends;

  // ---- The page's pieces ----

  double _r(Tokens t, [String size = 'lg']) => isBevelChrome(t) ? 0 : t.radius(size);

  /// [icon] in a round of [hue], a little of it under the picture.
  Widget _disc(LucideIcon icon, Color hue, {double size = 40, double? iconSize}) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: hue.withValues(alpha: 0.15)),
        child: AppIcon(icon, size: iconSize ?? size * 0.5, color: hue),
      );

  /// A card on the page's ground; washed with [hue] at its head where given.
  Widget _card(Tokens t, {required Widget child, Key? key, Color? hue, EdgeInsetsGeometry? padding}) => Container(
        key: key,
        padding: padding ?? EdgeInsets.all(t.space(4)),
        decoration: BoxDecoration(
          color: t.color('app-paper'),
          gradient: hue == null ? null : LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color.alphaBlend(hue.withValues(alpha: 0.12), t.color('app-paper')), t.color('app-paper')], stops: const [0, 0.7]),
          borderRadius: BorderRadius.circular(_r(t)),
          border: Border.all(color: t.color('app-rule')),
        ),
        child: child,
      );

  /// A card's own heading: its disc, its name, and anything at its end.
  Widget _cardHead(Tokens t, LucideIcon icon, Color hue, String title, {Widget? end, Widget? lead}) => Padding(
        padding: EdgeInsets.only(bottom: t.space(3)),
        child: Row(children: [
          lead ?? _disc(icon, hue, size: 32),
          SizedBox(width: t.space(2) + 2),
          Expanded(child: Text(title, style: pageText(t, t.fontSize('md'), weight: 'semibold'))),
          ?end,
        ]),
      );

  /// [amount] large, its decimals quieter, and [symbol] after it, always left to right: the page's numbers.
  Widget _figure(Tokens t, String amount, String symbol, {double? size, Key? key, Color? ink}) {
    final px = size ?? t.fontSize('2xl');
    final dot = amount.indexOf('.');
    final whole = dot < 0 ? amount : amount.substring(0, dot);
    final part = dot < 0 ? '' : amount.substring(dot);
    final strong = pageText(t, px, weight: 'bold', color: ink ?? t.color('app-ink'), height: 1.15).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Text.rich(
        key: key,
        TextSpan(children: [
          TextSpan(text: whole, style: strong),
          if (part.isNotEmpty) TextSpan(text: part, style: strong.copyWith(color: t.color('app-ink-3'))),
          if (symbol.isNotEmpty) TextSpan(text: ' $symbol', style: pageText(t, px * 0.55, weight: 'semibold', color: t.color('app-ink-2'))),
        ]),
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.fade,
      ),
    );
  }

  /// What [a] holds, as [_figure] draws it: "…" while it is read, "Couldn't read" where it can't be.
  Widget _holding(Tokens t, WalletAsset a, {double? size, bool symbol = true}) {
    final h = _held(a);
    final key = ValueKey('wallet-home-held-${a.id}');
    if (!h.read) return Text('…', key: key, style: pageText(t, size ?? t.fontSize('2xl'), weight: 'bold', color: t.color('app-ink-3')));
    if (h.held == null) return Text('Couldn\'t read'.t, key: key, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink-3')));
    return _figure(t, groupedCoins(h.held!, places: a.places), symbol ? a.symbol : '', size: size, key: key);
  }

  /// [children] in rows as wide as the room allows, each at least [least] across, and all of a row's the same height.
  Widget _grid(Tokens t, List<Widget> children, {double least = 160, int most = 5}) => LayoutBuilder(builder: (context, box) {
        final gap = t.space(3);
        final across = ((box.maxWidth + gap) / (least + gap)).floor().clamp(1, most);
        final rows = <Widget>[];
        for (var i = 0; i < children.length; i += across) {
          final row = [for (var j = i; j < i + across; j++) Expanded(child: j < children.length ? children[j] : const SizedBox.shrink())];
          rows.add(Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : gap),
            child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: gap, children: row)),
          ));
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
      });

  /// A tile to press: its disc, its name, and a line under it; the chat drawer's actions, taller.
  Widget _tile(Tokens t, {required Key key, required LucideIcon icon, required Color hue, required String label, String? hint, required VoidCallback onPressed, bool center = true}) => GlacierPressable(
        key: key,
        onPressed: onPressed,
        semanticLabel: label,
        builder: (context, state) => GlacierFocusRing(
          visible: state.focused,
          radius: _r(t),
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(3) + 2),
            decoration: BoxDecoration(
              color: t.color(state.pressed ? 'app-paper-3' : (state.hovered ? 'app-paper-2' : 'app-paper')),
              borderRadius: BorderRadius.circular(_r(t)),
              border: Border.all(color: state.hovered ? hue.withValues(alpha: 0.5) : t.color('app-rule')),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: center ? CrossAxisAlignment.center : CrossAxisAlignment.start,
              children: [
                _disc(icon, hue, size: 44),
                SizedBox(height: t.space(2)),
                Text(label, textAlign: center ? TextAlign.center : TextAlign.start, style: pageText(t, t.fontSize('sm'), weight: 'semibold')),
                if (hint != null) ...[
                  SizedBox(height: t.space(1)),
                  Text(hint, textAlign: center ? TextAlign.center : TextAlign.start, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'), height: 1.35)),
                ],
              ],
            ),
          ),
        ),
      );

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
            color: filled ? (hue ?? WalletHues.wallet).withValues(alpha: state.pressed ? 0.8 : 1) : t.color(state.pressed ? 'app-paper-3' : (state.hovered ? 'app-paper-2' : 'app-paper')),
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
              decoration: BoxDecoration(shape: BoxShape.circle, color: hue.withValues(alpha: state.pressed ? 0.3 : (state.hovered ? 0.22 : 0.14))),
              child: AppIcon(icon, size: 17, color: hue),
            ),
          ),
        ),
      );

  /// A line with its small icon: a card's note.
  Widget _note(Tokens t, LucideIcon icon, String words, {Color? hue, Key? key}) => Row(key: key, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 1), child: AppIcon(icon, size: 15, color: hue ?? t.color('app-ink-3'))),
        SizedBox(width: t.space(2)),
        Expanded(child: Text(words, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2'), height: 1.4))),
      ]);

  /// [address] short, in the code's letters, left to right in every language.
  Widget _short(Tokens t, String address, {double? size}) => Directionality(
        textDirection: TextDirection.ltr,
        child: Text(shortAddress(address), maxLines: 1, style: pageText(t, size ?? t.fontSize('xs'), color: t.color('app-ink-3'), mono: true)),
      );

  // ---- The sidebar, and the chips in its place on a phone ----

  /// The friends coins can be sent to: friends by username, on Uplink's own network, as a chat's wallet is offered with.
  List<Buddy> get _friends => Sms.ownNetwork ? [for (final b in Buddies.instance.shownFriends) if (b.state == 'yes') b] : const [];

  /// What stands at a place's end in the sidebar: Stardust's count, how many friends.
  String? _count(WalletPlace p) => switch (p) {
        WalletPlace.stardust => soulsCount(Me.instance.souls),
        WalletPlace.send => _friends.isEmpty ? null : '${_friends.length}',
        _ => null,
      };

  /// The wallet in use at the sidebar's head: its disc, its name, how it is had, and its address to copy.
  Widget _walletCard(Tokens t) {
    final ready = wallet.ready;
    final name = !ready ? 'Not connected'.t : (wallet.usingOwn ? 'Uplink wallet'.t : wallet.walletName);
    final how = !ready ? null : (wallet.usingOwn ? 'Built in'.t : 'Connected'.t);
    final first = _firstAddress;
    return _card(
      t,
      key: const ValueKey('wallet-home-card'),
      hue: WalletHues.wallet,
      padding: EdgeInsets.all(t.space(3)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          _disc(LucideMore.wallet, WalletHues.wallet, size: 40),
          SizedBox(width: t.space(2) + 2),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'semibold')),
              if (how != null)
                Row(children: [
                  AppIcon(wallet.usingOwn ? WalletIcons.sealCheck : Lucide.link, size: 13, color: WalletHues.deposit),
                  SizedBox(width: t.space(1)),
                  Flexible(child: Text(how, style: pageText(t, t.fontSize('xs'), weight: 'medium', color: t.color('app-ink-2')))),
                ]),
            ]),
          ),
        ]),
        if (first != null) ...[
          SizedBox(height: t.space(3)),
          GlacierPressable(
            key: const ValueKey('wallet-home-card-copy'),
            onPressed: () => walletCopy(context, first, 'Address copied'.t),
            semanticLabel: 'Copy address'.t,
            builder: (context, state) => Container(
              padding: EdgeInsets.symmetric(horizontal: t.space(2) + 2, vertical: t.space(2)),
              decoration: BoxDecoration(color: t.color(state.pressed || state.hovered ? 'app-paper-3' : 'app-paper-2'), borderRadius: BorderRadius.circular(_r(t, 'md'))),
              child: Row(children: [
                NetworkIcon(wallet.chains.first, size: 16),
                SizedBox(width: t.space(2)),
                Expanded(child: _short(t, first)),
                AppIcon(Lucide.copy, size: 14, color: t.color('app-ink-3')),
              ]),
            ),
          ),
        ],
        if (_test) ...[
          SizedBox(height: t.space(2)),
          Row(key: const ValueKey('wallet-home-test'), children: [
            AppIcon(Lucide.flaskConical, size: 13, color: WalletHues.activity),
            SizedBox(width: t.space(1)),
            Expanded(child: Text('Test network: its coins are worth nothing.'.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')))),
          ]),
        ],
      ]),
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
        semanticLabel: p.label.t,
        builder: (context, state) => GlacierFocusRing(
          visible: state.focused,
          radius: _r(t, 'md'),
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(2) - 1),
            decoration: BoxDecoration(
              color: shown ? hue.withValues(alpha: 0.14) : (state.pressed ? t.color('app-paper-3') : (state.hovered ? t.color('app-paper-2') : null)),
              borderRadius: BorderRadius.circular(_r(t, 'md')),
            ),
            child: Row(children: [
              _disc(p.icon, hue, size: 30, iconSize: 16),
              SizedBox(width: t.space(2) + 2),
              Expanded(child: Text(p.label.t, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: shown ? 'semibold' : 'medium', color: t.color(shown ? 'app-ink' : 'app-ink-2')))),
              if (count != null)
                Container(
                  padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: 1),
                  decoration: BoxDecoration(color: t.color('app-paper-3'), borderRadius: BorderRadius.circular(999)),
                  child: Directionality(textDirection: TextDirection.ltr, child: Text(count, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink-2')))),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _sidebar(Tokens t, double bottom) => GlacierScope(
        classes: const {'app-side'},
        child: Builder(builder: (context) {
          final t = context.tokens;
          return ColoredBox(
            key: const ValueKey('wallet-home-side'),
            color: t.color('glacier-bg'),
            child: ListView(
              padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(4), t.space(3), t.space(4) + bottom),
              children: [
                _walletCard(t),
                SizedBox(height: t.space(4)),
                for (final p in WalletPlace.values) ...[
                  if (p == WalletPlace.stardust || p == WalletPlace.settings) SizedBox(height: t.space(3)),
                  _sideRow(t, p),
                ],
                SizedBox(height: t.space(5)),
                _note(t, Lucide.shieldCheck, (wallet.usingOwn ? 'Nothing leaves your wallet until you approve it here.' : 'Uplink never holds your keys or your coins. Every transfer is shown and approved in your wallet.').t, hue: WalletHues.deposit),
              ],
            ),
          );
        }),
      );

  /// The places as a row of chips over the main area, where there is no room for the sidebar.
  Widget _chips(Tokens t) => SizedBox(
        height: t.space(10) + t.space(2),
        child: ListView(
          key: const ValueKey('wallet-home-chips'),
          scrollDirection: Axis.horizontal,
          padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), t.space(3), t.space(2)),
          children: [
            for (final p in WalletPlace.values)
              Padding(
                padding: EdgeInsetsDirectional.only(end: t.space(2)),
                child: GlacierPressable(
                  key: ValueKey('wallet-home-chip-${p.name}'),
                  onPressed: () => choose(p),
                  semanticLabel: p.label.t,
                  builder: (context, state) {
                    final shown = p == _place, hue = p.hue(t);
                    return Container(
                      padding: EdgeInsets.symmetric(horizontal: t.space(3)),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: shown ? hue.withValues(alpha: 0.16) : t.color(state.pressed ? 'app-paper-3' : 'app-paper'),
                        borderRadius: BorderRadius.circular(isBevelChrome(t) ? 0 : 999),
                        border: Border.all(color: shown ? hue.withValues(alpha: 0.55) : t.color('app-rule')),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        AppIcon(p.icon, size: 15, color: hue),
                        SizedBox(width: t.space(2) - 2),
                        Text(p.label.t, style: pageText(t, t.fontSize('sm'), weight: shown ? 'semibold' : 'medium', color: t.color(shown ? 'app-ink' : 'app-ink-2'))),
                      ]),
                    );
                  },
                ),
              ),
          ],
        ),
      );

  /// The place's head: its disc, its name large, and what it is for.
  Widget _placeHead(Tokens t, WalletPlace p) => Padding(
        padding: EdgeInsets.only(bottom: t.space(5)),
        child: Row(key: const ValueKey('wallet-home-head'), children: [
          _disc(p.icon, p.hue(t), size: 52, iconSize: 26),
          SizedBox(width: t.space(3)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.label.t, style: pageText(t, t.fontSize('2xl'), weight: 'bold', height: 1.2)),
              SizedBox(height: 2),
              Text(p.hint.t, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'), height: 1.35)),
            ]),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return GhostPage(
      title: 'Wallet',
      rule: true,
      // The way out beside the rail too, where the list is put away while the page is open (lib/ui/shell.dart).
      onBack: () => unawaited(Navigator.of(context).maybePop()),
      actions: [
        if (wallet.ready) IconTap(key: const ValueKey('wallet-home-refresh'), icon: Lucide.refreshCw, label: 'Read the balances again', size: 18, onPressed: _readAgain),
      ],
      body: SettingsPaneScope(
        finder: SettingsFinder(),
        child: LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth >= WalletHome.sidebarAt;
          final room = wide ? box.maxWidth - _sideWidth(box.maxWidth) - 1 : box.maxWidth;
          final side = room > 880 + 2 * t.space(6) ? (room - 880) / 2 : (wide ? t.space(6) : t.space(4));
          final main = ListView(
            key: const ValueKey('wallet-home-main'),
            controller: _scroll,
            padding: EdgeInsetsDirectional.fromSTEB(side, t.space(wide ? 6 : 4), side, t.space(8) + bottom),
            children: [_placeHead(t, _place), ..._body(t)],
          );
          if (!wide) {
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _chips(t),
              Container(height: t.len('glacier-hairline'), color: t.color('app-rule')),
              Expanded(child: main),
            ]);
          }
          return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(width: _sideWidth(box.maxWidth), child: _sidebar(t, bottom)),
            Container(width: t.len('glacier-hairline'), color: t.color('app-rule')),
            Expanded(child: main),
          ]);
        }),
      ),
    );
  }

  static double _sideWidth(double width) => (width * 0.26).clamp(232.0, 288.0);

  List<Widget> _body(Tokens t) {
    if (!wallet.loaded) return const [];
    if (_place == WalletPlace.settings) return [WalletScreen(pane: true, wallet: widget.wallet, open: widget.open)];
    if (_place == WalletPlace.stardust) return _stardust(t);
    if (!wallet.ready) return _notReady(t);
    return switch (_place) {
      WalletPlace.overview => _overview(t),
      WalletPlace.balances => _balances(t),
      WalletPlace.deposit => _deposit(t),
      WalletPlace.withdraw => _withdraw(t),
      WalletPlace.send => _send(t),
      WalletPlace.activity => _activity(t),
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
            Row(mainAxisAlignment: MainAxisAlignment.center, spacing: t.space(2), children: [for (final a in WalletAsset.all.where((a) => a.native)) CoinIcon(a, size: 34)]),
            SizedBox(height: t.space(4)),
            Text('Connect a wallet you already have, like MetaMask, Phantom or Rainbow, to send ETH, MON, SOL and USDC to friends from a chat.'.t, textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.45)),
            SizedBox(height: t.space(4)),
            _pill(t, key: const ValueKey('wallet-home-connect-go'), icon: LucideMore.wallet, label: 'Connect a wallet'.t, hue: WalletHues.wallet, filled: true, onPressed: () => choose(WalletPlace.settings)),
          ]),
        ),
      ];

  // ---- The places ----

  /// The coins this wallet has on [c], its own coin first: the built-in wallet's MON (its Stardust token is Stardust's,
  /// on the Stardust place), or the network's own coin and USDC.
  List<WalletAsset> _coinsOn(WalletChain c) => wallet.usingOwn ? [for (final a in WalletAsset.builtIn) if (a.chain == c && a != WalletAsset.stardust) a] : WalletAsset.on(c);

  /// Stardust's count, every digit of it: "12,345", where the top bar says "12.3k".
  String get _stardustCount => groupedCoins(BigInt.from(Me.instance.souls), places: 0);

  /// What is locked: shown, not spendable yet (LockedSoulsCard), and what waits on chain for a wallet to be linked.
  int get _locked => (Me.instance.locked?.n ?? 0) + (Me.instance.chain?.locked ?? 0);

  /// A coin's face: its own (CoinIcon), and Stardust's token as Stardust is drawn everywhere, its sparkles in gold.
  Widget _face(Tokens t, WalletAsset a, double size) => a == WalletAsset.stardust
      ? Container(width: size, height: size, alignment: Alignment.center, decoration: BoxDecoration(shape: BoxShape.circle, color: stardustGold(t).withValues(alpha: 0.18)), child: AppIcon(Lucide.sparkles, size: size * 0.55, color: stardustGold(t)))
      : CoinIcon(a, size: size);

  /// A coin on Overview: its face, its symbol and network, and what is held, large.
  Widget _coinTile(Tokens t, WalletAsset a) => Container(
        key: ValueKey('wallet-home-coin-${a.id}'),
        padding: EdgeInsets.all(t.space(3)),
        decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(_r(t, 'md'))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            _face(t, a, 34),
            SizedBox(width: t.space(2)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(a.symbol, style: pageText(t, t.fontSize('sm'), weight: 'semibold')),
                Text(a.chain.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
              ]),
            ),
          ]),
          SizedBox(height: t.space(3)),
          _holding(t, a, size: t.fontSize('xl'), symbol: false),
        ]),
      );

  /// Stardust on Overview, in its gold: the count in full, what is locked, and the way to its place.
  Widget _stardustTile(Tokens t) {
    final gold = stardustGold(t);
    final locked = _locked;
    return GlacierPressable(
      key: const ValueKey('wallet-home-stardust'),
      onPressed: () => choose(WalletPlace.stardust),
      semanticLabel: 'Stardust'.t,
      builder: (context, state) => GlacierFocusRing(
        visible: state.focused,
        radius: _r(t, 'md'),
        child: Container(
          padding: EdgeInsets.all(t.space(3)),
          decoration: BoxDecoration(
            color: Color.alphaBlend(gold.withValues(alpha: state.hovered || state.pressed ? 0.18 : 0.11), t.color('app-paper')),
            borderRadius: BorderRadius.circular(_r(t, 'md')),
            border: Border.all(color: gold.withValues(alpha: 0.35)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              SizedBox(width: 34, height: 34, child: Center(child: SoulFlame(size: 26, twinkleOn: Me.instance.souls))),
              SizedBox(width: t.space(2)),
              Expanded(child: Text('Stardust'.t, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold'))),
              AppIcon(Lucide.chevronRight, size: 15, color: t.color('app-ink-3')),
            ]),
            SizedBox(height: t.space(3)),
            _figure(t, _stardustCount, '', size: t.fontSize('xl'), key: const ValueKey('wallet-home-stardust-n'), ink: gold),
            if (locked > 0) ...[
              SizedBox(height: t.space(1)),
              Row(children: [
                AppIcon(Lucide.lock, size: 12, color: t.color('app-ink-3')),
                SizedBox(width: t.space(1)),
                Flexible(child: Text('{n} stardust locked'.tf({'n': soulsCount(locked)}), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')))),
              ]),
            ],
          ]),
        ),
      ),
    );
  }

  /// A small word in a wash of [hue], beside a card's name.
  Widget _badge(Tokens t, LucideIcon icon, String words, Color hue, {Key? key}) => Container(
        key: key,
        padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: 3),
        decoration: BoxDecoration(color: hue.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(isBevelChrome(t) ? 0 : 999)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          AppIcon(icon, size: 12, color: hue),
          SizedBox(width: t.space(1)),
          Text(words, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: hue)),
        ]),
      );

  Widget get _gap => const SizedBox(height: 16);

  /// The wallet's networks, each with its address to copy and its page on the network's explorer.
  Widget _networks(Tokens t) => _card(
        t,
        key: const ValueKey('wallet-home-networks'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _cardHead(t, Lucide.globe, WalletHues.network, 'Networks'.t),
          for (final (i, c) in wallet.chains.indexed)
            if (wallet.addressOn(c) case final address?) ...[
              if (i > 0) Container(height: t.len('glacier-hairline'), margin: EdgeInsets.symmetric(vertical: t.space(2)), color: t.color('app-rule')),
              Row(key: ValueKey('wallet-home-network-${c.id}'), children: [
                NetworkIcon(c, size: 32),
                SizedBox(width: t.space(3)),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(c.name, style: pageText(t, t.fontSize('sm'), weight: 'semibold')),
                    _short(t, address),
                  ]),
                ),
                _round(t, key: ValueKey('wallet-home-network-copy-${c.id}'), icon: Lucide.copy, hue: WalletHues.network, label: 'Copy address'.t, onPressed: () => walletCopy(context, address, 'Address copied'.t)),
                SizedBox(width: t.space(2)),
                _round(t, key: ValueKey('wallet-home-network-open-${c.id}'), icon: Lucide.externalLink, hue: WalletHues.activity, label: 'View on {explorer}'.tf({'explorer': c.explorerName}), onPressed: () => _go(c.addressPage(address))),
              ]),
            ],
        ]),
      );

  /// Overview: what the wallet holds, coin by coin and its Stardust; the things to do; its networks.
  List<Widget> _overview(Tokens t) => [
        _card(
          t,
          key: const ValueKey('wallet-home-holdings'),
          hue: WalletHues.wallet,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _cardHead(t, WalletIcons.coins, WalletHues.wallet, 'Your coins'.t, end: _test ? _badge(t, Lucide.flaskConical, 'Test network'.t, WalletHues.activity) : null),
            _grid(t, [for (final c in wallet.chains) for (final a in _coinsOn(c)) _coinTile(t, a), _stardustTile(t)], least: 168, most: 4),
          ]),
        ),
        _gap,
        _grid(t, [
          _tile(t, key: const ValueKey('wallet-home-action-deposit'), icon: WalletIcons.deposit, hue: WalletHues.deposit, label: 'Deposit'.t, onPressed: () => choose(WalletPlace.deposit)),
          _tile(t, key: const ValueKey('wallet-home-action-withdraw'), icon: WalletIcons.withdraw, hue: WalletHues.withdraw, label: 'Withdraw'.t, onPressed: () => choose(WalletPlace.withdraw)),
          _tile(t, key: const ValueKey('wallet-home-action-send'), icon: WalletIcons.arrowUpRight, hue: WalletHues.send, label: 'Send'.t, onPressed: () => choose(WalletPlace.send)),
          _tile(t, key: const ValueKey('wallet-home-action-request'), icon: WalletIcons.arrowDownLeft, hue: WalletHues.balances, label: 'Request'.t, onPressed: () => choose(WalletPlace.send)),
          _tile(t, key: const ValueKey('wallet-home-action-activity'), icon: WalletIcons.history, hue: WalletHues.activity, label: 'Activity'.t, onPressed: () => choose(WalletPlace.activity)),
        ], least: 104, most: 5),
        _gap,
        _networks(t),
      ];

  /// Balances: each network's coins, in rows, each number large.
  List<Widget> _balances(Tokens t) => [
        for (final c in wallet.chains)
          if (wallet.addressOn(c) case final address?) ...[
            _card(
              t,
              key: ValueKey('wallet-home-balances-${c.id}'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _cardHead(t, WalletIcons.chartPie, WalletHues.balances, c.name, lead: NetworkIcon(c, size: 32), end: _short(t, address)),
                for (final (i, a) in [..._coinsOn(c), if (_movesStardust && WalletAsset.stardust?.chain == c) WalletAsset.stardust!].indexed) ...[
                  if (i > 0) Container(height: t.len('glacier-hairline'), margin: EdgeInsets.symmetric(vertical: t.space(2)), color: t.color('app-rule')),
                  Row(key: ValueKey('wallet-home-balance-${a.id}'), children: [
                    _face(t, a, 40),
                    SizedBox(width: t.space(3)),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(a.symbol, style: pageText(t, t.fontSize('md'), weight: 'semibold')),
                        Text('${a.name} · ${c.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
                      ]),
                    ),
                    SizedBox(width: t.space(3)),
                    Flexible(child: Align(alignment: AlignmentDirectional.centerEnd, child: _holding(t, a, size: t.fontSize('xl')))),
                  ]),
                ],
              ]),
            ),
            _gap,
          ],
        if (_test) _note(t, Lucide.flaskConical, 'Test network: its coins are worth nothing.'.t, hue: WalletHues.activity),
      ];

  /// A wide tile to press: its disc, its name and a line under it, and the mark of a page that opens.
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
              color: t.color(state.pressed ? 'app-paper-3' : (state.hovered ? 'app-paper-2' : 'app-paper')),
              borderRadius: BorderRadius.circular(_r(t)),
              border: Border.all(color: state.hovered ? hue.withValues(alpha: 0.5) : t.color('app-rule')),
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

  /// A step of a card's steps: its number in a round of [hue], what to do, and more under it where given.
  Widget _step(Tokens t, int n, Color hue, String words, {String? more}) => Padding(
        key: ValueKey('wallet-home-step-$n'),
        padding: EdgeInsets.only(top: n == 1 ? 0 : t.space(3)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: hue.withValues(alpha: 0.16)),
            child: Text('$n', style: pageText(t, t.fontSize('xs'), weight: 'bold', color: hue)),
          ),
          SizedBox(width: t.space(3)),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(words, style: pageText(t, t.fontSize('sm'), weight: 'medium', height: 1.35)),
                if (more != null) ...[
                  SizedBox(height: t.space(1)),
                  Text(more, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'), height: 1.45)),
                ],
              ]),
            ),
          ),
        ]),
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
            color: chosen ? WalletHues.deposit.withValues(alpha: 0.14) : t.color(state.pressed ? 'app-paper-3' : (state.hovered ? 'app-paper-2' : 'app-paper')),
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
    final chains = wallet.chains;
    if (chains.isEmpty) return null;
    final c = _depositOn;
    return c != null && chains.contains(c) ? c : chains.first;
  }

  /// Moves Stardust into the app ([deposit]) or out of it, as tokens in this wallet; what is held is read again after.
  void _moveStardust({required bool deposit}) => unawaited(push<void>(context, (_) => StardustMoveScreen(deposit: deposit, wallet: widget.wallet, open: widget.open)).then((_) {
        if (mounted) _readAgain();
      }));

  /// Deposit: the address as a QR code and in full, for the network chosen; the steps; Stardust into the app.
  List<Widget> _deposit(Tokens t) {
    final c = _depositChain;
    final address = c == null ? null : wallet.addressOn(c);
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
      SizedBox(height: t.space(3)),
      Wrap(spacing: t.space(2), runSpacing: t.space(2), children: [
        _pill(t, key: const ValueKey('wallet-home-deposit-copy'), icon: Lucide.copy, label: 'Copy address'.t, hue: WalletHues.deposit, filled: true, onPressed: () => walletCopy(context, address, 'Address copied'.t)),
        _pill(t, key: const ValueKey('wallet-home-deposit-explorer'), icon: Lucide.externalLink, label: 'View on {explorer}'.tf({'explorer': c.explorerName}), onPressed: () => _go(c.addressPage(address))),
        if (_test) _pill(t, key: const ValueKey('wallet-home-faucet'), icon: WalletIcons.gift, label: 'Open the faucet'.t, hue: WalletHues.activity, onPressed: () => _go(monadFaucet)),
      ]),
    ]);
    return [
      if (wallet.chains.length > 1) ...[
        Wrap(key: const ValueKey('wallet-home-deposit-chains'), spacing: t.space(2), runSpacing: t.space(2), children: [
          for (final x in wallet.chains) _chainChip(t, x, x == c, () => setState(() => _depositOn = x)),
        ]),
        _gap,
      ],
      _card(
        t,
        key: const ValueKey('wallet-home-deposit'),
        hue: WalletHues.deposit,
        padding: EdgeInsets.all(t.space(5)),
        child: LayoutBuilder(
          builder: (context, box) => box.maxWidth >= 520
              ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [qr, SizedBox(width: t.space(5)), Expanded(child: details)])
              : Column(children: [qr, SizedBox(height: t.space(4)), details]),
        ),
      ),
      _gap,
      _card(
        t,
        key: const ValueKey('wallet-home-steps'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _cardHead(t, WalletIcons.handDeposit, WalletHues.deposit, 'How to receive'.t),
          _step(t, 1, WalletHues.deposit, 'Copy your address, or let them scan the code.'.t),
          _step(t, 2, WalletHues.deposit, 'Send on {network}, and nothing else.'.tf({'network': c.name}), more: wallet.usingOwn ? ownFundWords(test: _test) : walletReceiveWords(c)),
          _step(t, 3, WalletHues.deposit, 'It shows in Balances once the network has it, usually within a minute.'.t),
        ]),
      ),
      if (_movesStardust) ...[
        _gap,
        _rowTile(t, key: const ValueKey('wallet-home-deposit-stardust'), icon: Lucide.arrowUpToLine, hue: stardustGold(t), label: 'Deposit Stardust into Uplink'.t, hint: 'Tokens in this wallet, back as Stardust to spend in the app.'.t, onPressed: () => _moveStardust(deposit: true)),
      ] else if (Me.instance.chain != null) ...[
        _gap,
        _note(t, Lucide.sparkles, 'Your Stardust is in your wallet already.'.t, hue: stardustGold(t), key: const ValueKey('wallet-home-stardust-here')),
      ],
    ];
  }

  /// Withdraw: coins to a friend, Stardust out of the app, what can't be done here yet, and Stardust put aside for
  /// posts in paid circles.
  List<Widget> _withdraw(Tokens t) => [
        _rowTile(t, key: const ValueKey('wallet-home-withdraw-friend'), icon: WalletIcons.arrowUpRight, hue: WalletHues.send, label: 'Send coins to a friend'.t, hint: 'Choose a friend: the coins go to the address they shared.'.t, onPressed: () => choose(WalletPlace.send)),
        if (_movesStardust) ...[
          SizedBox(height: t.space(3)),
          _rowTile(t, key: const ValueKey('wallet-home-withdraw-stardust'), icon: Lucide.arrowDownToLine, hue: stardustGold(t), label: 'Withdraw Stardust from Uplink'.t, hint: 'Your Stardust in the app, as tokens in this wallet.'.t, onPressed: () => _moveStardust(deposit: false)),
        ],
        _gap,
        _card(
          t,
          key: const ValueKey('wallet-home-withdraw-notes'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: t.space(3), children: [
            _note(t, Lucide.triangleAlert, 'Coins sent can\'t be taken back'.t, hue: WalletHues.withdraw),
            _note(t, WalletIcons.gasPump, 'Every transfer pays the network a small fee, in its own coin.'.t, hue: WalletHues.balances),
            wallet.usingOwn
                ? _note(t, Lucide.info, 'Sending to any other address, like an exchange\'s, is not in Uplink yet.'.t, hue: WalletHues.network, key: const ValueKey('wallet-home-withdraw-elsewhere'))
                : _note(t, LucideMore.wallet, '{wallet} holds your coins. To send them anywhere else, use {wallet} itself.'.tf({'wallet': wallet.walletName}), hue: WalletHues.wallet, key: const ValueKey('wallet-home-withdraw-elsewhere')),
          ]),
        ),
        _gap,
        // Stardust put aside for posts in paid circles, and taking it back (lib/ui/circles/circle_paid.dart).
        const PostBalancesSection(),
      ];

  /// A friend's row on Send and request: who, the address they shared, and the three things to do.
  Widget _friendRow(Tokens t, Buddy b) {
    final address = '@${b.username}';
    final WalletFriend friend = (id: b.id, name: b.shown, address: address, write: (String words) => Friends.instance.sendText(address, words));
    final theirs = WalletBook.instance.of(b.id)?.card.addresses.firstOrNull;
    return Padding(
      key: ValueKey('wallet-home-friend-${b.id}'),
      padding: EdgeInsets.symmetric(vertical: t.space(2)),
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
        _round(t, key: ValueKey('wallet-home-friend-send-${b.id}'), icon: WalletIcons.arrowUpRight, hue: WalletHues.send, label: 'Send coins'.t, onPressed: () => openSendCoins(context, friend, wallet: widget.wallet)),
        SizedBox(width: t.space(2)),
        _round(t, key: ValueKey('wallet-home-friend-request-${b.id}'), icon: WalletIcons.arrowDownLeft, hue: WalletHues.balances, label: 'Request coins'.t, onPressed: () => unawaited(push<void>(context, (_) => RequestCoinsScreen(name: friend.name, write: friend.write, wallet: widget.wallet)))),
        SizedBox(width: t.space(2)),
        _round(t, key: ValueKey('wallet-home-friend-share-${b.id}'), icon: Lucide.keyRound, hue: WalletHues.wallet, label: 'Share my wallet address'.t, onPressed: () => shareWalletAddress(context, friend, wallet: widget.wallet)),
      ]),
    );
  }

  /// Send and request: each friend with its three things, or the way to Contacts with none yet.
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
        padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(2)),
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

  /// The wallet Stardust is in, for the explorer's rows: the one linked to the account (Stardust v2), else this one's
  /// address on a network of Ethereum's kind.
  String? get _stardustAddress {
    final linked = Me.instance.chain?.wallet;
    if (linked != null) return EthAddress.tidy(linked) ?? linked;
    for (final c in wallet.chains) {
      if (!c.isSolana) return wallet.addressOn(c);
    }
    return null;
  }

  /// Stardust: the count in full, the ways to earn it, what is on chain and locked, moving it, and the explorer.
  List<Widget> _stardust(Tokens t) {
    final me = Me.instance;
    final gold = stardustGold(t);
    final address = _stardustAddress;
    Widget way(String key, LucideIcon icon, String label, String tip, VoidCallback onPressed) => Expanded(child: SoulsWay(key: ValueKey('wallet-home-way-$key'), icon: icon, label: label, tip: tip, onPressed: onPressed));
    return [
      _card(
        t,
        key: const ValueKey('wallet-home-stardust-card'),
        hue: gold,
        padding: EdgeInsets.all(t.space(5)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(width: 64, height: 64, alignment: Alignment.center, decoration: BoxDecoration(shape: BoxShape.circle, color: gold.withValues(alpha: 0.16)), child: SoulFlame(size: 34, twinkleOn: me.souls)),
            SizedBox(width: t.space(4)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Stardust'.t, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink-2'))),
                _figure(t, _stardustCount, '', size: t.fontSize('3xl'), key: const ValueKey('wallet-home-stardust-count'), ink: gold),
              ]),
            ),
          ]),
          if (_movesStardust) ...[
            SizedBox(height: t.space(4)),
            Container(height: t.len('glacier-hairline'), color: t.color('app-rule')),
            SizedBox(height: t.space(3)),
            Row(key: const ValueKey('wallet-home-stardust-tokens'), children: [
              _face(t, WalletAsset.stardust!, 26),
              SizedBox(width: t.space(2)),
              Expanded(child: Text('Tokens in your Uplink wallet'.t, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')))),
              _holding(t, WalletAsset.stardust!, size: t.fontSize('lg')),
            ]),
          ],
        ]),
      ),
      _gap,
      _card(
        t,
        key: const ValueKey('wallet-home-stardust-ways'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _cardHead(t, WalletIcons.gift, gold, 'How to earn Stardust'.t, end: _round(t, key: const ValueKey('wallet-home-stardust-guide'), icon: Lucide.circleQuestionMark, hue: gold, label: 'How to earn Stardust'.t, onPressed: () => unawaited(showStardustGuide(context)))),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            way('feedback', LucideMore.bug, 'Feedback'.t, 'Share feedback'.t, () => FeedbackButton.open(context)),
            way('invite', Lucide.userPlus, 'Invite'.t, 'Invite friends'.t, () => unawaited(push<void>(context, (_) => const ReferralPage()))),
            way('send', Lucide.send, 'Send'.t, 'Press + in a chat to send a friend Stardust'.t, () => toast(context, 'Press + in a chat to send a friend Stardust'.t)),
            if (!StoreBuild.on) way('shop', LucideMore.store, 'Shop'.t, 'Name effects'.t, () => unawaited(push<void>(context, (_) => const ShopPage()))),
          ]),
        ]),
      ),
      if (me.chain case final chain?) ...[_gap, ChainStardustCard(chain: chain)],
      if (me.locked case final locked?) ...[_gap, LockedSoulsCard(locked: locked, onVerify: () => openSettingsMe(context))],
      if (_movesStardust) ...[
        _gap,
        _rowTile(t, key: const ValueKey('wallet-home-stardust-withdraw'), icon: Lucide.arrowDownToLine, hue: gold, label: 'Withdraw Stardust from Uplink'.t, hint: 'Your Stardust in the app, as tokens in this wallet.'.t, onPressed: () => _moveStardust(deposit: false)),
        SizedBox(height: t.space(3)),
        _rowTile(t, key: const ValueKey('wallet-home-stardust-deposit'), icon: Lucide.arrowUpToLine, hue: gold, label: 'Deposit Stardust into Uplink'.t, hint: 'Tokens in this wallet, back as Stardust to spend in the app.'.t, onPressed: () => _moveStardust(deposit: true)),
      ],
      // The token, the bridge and this wallet's Stardust on the explorer: off an iPhone, as on the wallet's own page.
      if (StardustHere.spends && (me.chain != null || WalletAsset.stardust != null) && address != null) ...[
        _gap,
        StardustChainLinks(chain: StardustV2.instance.onChain, address: address, open: widget.open),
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
        padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(2)),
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
                  padding: EdgeInsets.symmetric(vertical: t.space(3), horizontal: t.space(1)),
                  decoration: BoxDecoration(color: state.hovered || state.pressed ? t.color('app-paper-2') : null, borderRadius: BorderRadius.circular(_r(t, 'md'))),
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
