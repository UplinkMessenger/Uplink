/// Settings › VPN, beside Security and drawn like it: a hero with the switch and how it stands, the
/// relays to leave through with their pings, this month's data on a ring ([UsageMeter]), the wallet that signs each
/// connection (why the VPN needs one, that it is testnet money alone, and its QR code), and a footnote on what the exit
/// sees. What it does is lib/vpn/vpn.dart.
///
/// On Windows, Linux and in a browser there is no tunnel in Uplink yet: the hero says it is coming soon, and nothing
/// else is offered.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:glacier/glacier.dart';

import '../common/boned.dart';
import '../../art/app_icon.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../kit/usage_meter.dart';
import '../../l10n/words.dart';
import '../../me/me.dart' show Me;
import '../../net/official_relays.dart';
import '../../souls/souls_send.dart' show soulsWords;
import '../../stardust/stardust_here.dart';
import '../../vpn/vpn.dart';
import '../../desktop/ui/qr.dart';
import '../../wallet/chains.dart' show shortAddress;
import '../../stardust/stardust_chain.dart';
import '../../wallet/wallet.dart' show Wallet;
import '../common/common.dart';
import '../dialup/bevel.dart' show isBevelChrome;
import 'network.dart' show dayWords;
import '../wallet/wallet_screen.dart' show WalletScreen, walletCopy;
import '../motion/motion.dart';

/// The settings page and title bar show the same live VPN.
core.InspectionVpn vpnInspection(Vpn v) => core.inspectionVpn(
  phase: v.phase, wanted: v.wanted, on: v.on, nodes: v.nodes.length, asked: v.nodesAsked,
);

/// The VPN row's line in Settings' list.
String vpnSummary({Vpn? vpn}) {
  final v = vpn ?? Vpn.instance;
  if (!v.offered) return 'Coming soon'.t;
  return switch (v.phase) {
    VpnPhase.on => 'On · {city}'.tf({'city': v.node?.city ?? ''}),
    VpnPhase.connecting || VpnPhase.signing => 'Connecting…'.t,
    VpnPhase.off => 'Off'.t,
  };
}

/// The page. [vpn] and [relays] are a test's; the app's own otherwise.
List<Widget> vpnPage(BuildContext context, {Vpn? vpn, OfficialRelays? relays}) {
  final v = vpn ?? Vpn.instance;
  final r = relays ?? OfficialRelays.instance;
  if (!v.offered) {
    return [
      VpnHero(vpn: v, relays: r),
      SettingsFootnote(child: Text('Uplink\'s VPN runs in the app on Android, Mac, Windows and Linux, not in a browser. iPhone is next.'.t)),
    ];
  }
  final everything = Listenable.merge([v, v.wallet, r]);
  return [
    VpnHero(vpn: v, relays: r),
    PaneLive(listenable: everything, cards: () => _relays(v, r)),
    PaneLive(listenable: v, cards: () => _usage(v)),
    PaneLive(listenable: Listenable.merge([v, Me.instance]), cards: () => _buy(context, v)),
    _VpnWallet(vpn: v),
    SettingsFootnote(
      key: const ValueKey('vpn-footnote'),
      child: Text('Only Uplink goes through the VPN: the relays, link previews and files it reaches see the relay\'s VPN address, not yours. Other apps on this device go out as usual. The relay passes Uplink\'s traffic on and counts how much, never where it went, and keeps no logs of it. Your wallet signs once, the first time; nothing is spent.'.t),
    ),
  ];
}

Widget _icon(LucideIcon icon) => AppIcon(icon, size: 18);

/// The relays to leave through: each by its city, with its ping where Uplink has one and "Full" where it has no room.
PaneSection _relays(Vpn v, OfficialRelays relays) {
  final nodes = v.nodes;
  final locations = vpnInspection(v).locations;
  final choices = [for (final n in nodes) core.vpnPlace(code: n.code, chosen: v.node?.code, full: n.full, lat: n.lat, lon: n.lon)];
  return PaneSection(
    title: 'Exit relay',
    children: [
      if (locations == core.InspectionLocations.finding)
        ...BonedRow.many(6, icon: _icon(Lucide.mapPin), label: 10, hint: 6, control: Pick(checked: false, label: '', onPress: () {}), press: true, said: 'Finding relays…')
      else if (locations == core.InspectionLocations.empty)
        SettingRow(
          key: const ValueKey('vpn-no-nodes'),
          icon: _icon(Lucide.mapPin),
          label: 'No relays offer the VPN yet'.t,
          hint: v.problem != null ? Text(vpnProblemWords(v.problem!)) : null,
        ),
      for (final (i, n) in nodes.indexed)
        SettingRow(
          key: ValueKey('vpn-node-${n.code}'),
          icon: _icon(Lucide.mapPin),
          label: n.city,
          labelAfter: n.full ? const _FullBadge() : null,
          hint: Text(_pingWords(n, relays, choices[i].official)),
          disabled: choices[i].disabled,
          control: Pick(
            checked: choices[i].checked,
            label: 'Leave through {city}'.tf({'city': n.city}),
            disabled: choices[i].disabled,
            onPress: () => unawaited(v.choose(n.code)),
          ),
          onPress: choices[i].select ? () => unawaited(v.choose(n.code)) : null,
        ),
    ],
  );
}

String _pingWords(VpnNodeInfo n, OfficialRelays relays, int? index) {
  final r = index == null ? null : officialRelays[index];
  final s = r == null ? null : relays.statusOf(r);
  if (s == null) return n.code.toUpperCase();
  if (!s.up) return 'Not answering'.t;
  return s.ms == null ? n.code.toUpperCase() : '{ms} ms'.tf({'ms': s.ms});
}

class _FullBadge extends StatelessWidget {
  const _FullBadge();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      key: const ValueKey('vpn-full'),
      padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.lenOf('0.05rem')),
      decoration: BoxDecoration(color: t.color('app-paper-3'), borderRadius: BorderRadius.circular(t.radius('full'))),
      child: Text('Full'.t, style: pageText(t, t.fontSize('xs'), weight: 'medium', color: t.warn)),
    );
  }
}

/// This month's data: the ring, and what makes it up.
PaneSection _usage(Vpn v) {
  final u = v.usage;
  final remaining = core.inspectionVpnCredit(u?.extra ?? 0, u?.usedBought ?? 0);
  return PaneSection(
    title: 'This month',
    children: [
      SettingRowBox(
        key: const ValueKey('vpn-usage'),
        child: Builder(builder: (context) {
          final t = context.tokens;
          final quiet = pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'));
          final reset = u == null ? null : DateTime(u.resetsAt.year, u.resetsAt.month, u.resetsAt.day);
          return Row(children: [
            UsageMeter(
              key: const ValueKey('vpn-meter'),
              used: u?.used ?? 0,
              free: u?.free ?? 0,
              extra: u?.extra ?? 0,
              size: t.lenOf('7.5rem'),
              semanticLabel: u == null ? null : '{used} of {limit} used'.tf({'used': meterBytes(u.used), 'limit': meterBytes(u.limit)}),
              center: UsageMeterWords(big: u == null ? '–' : meterBytes(u.used), small: u == null ? '' : 'of {limit}'.tf({'limit': meterBytes(u.limit)})),
            ),
            SizedBox(width: t.space(4)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(
                  u == null ? 'Free each month' : '{n} free each month'.tf({'n': meterBytes(u.free)}),
                  style: pageText(t, t.fontSize('md'), weight: 'medium', color: t.color('app-ink')),
                ),
                SizedBox(height: t.lenOf('0.2rem')),
                if (u != null && remaining != null)
                  Text('{n} bought, {left} left'.tf({'n': meterBytes(u.extra), 'left': meterBytes(remaining)}), key: const ValueKey('vpn-bought'), style: quiet)
                else if (v.packs.isEmpty)
                  Text('Buying more is coming later.'.t, style: quiet),
                if (reset != null) Text('Starts again {day}'.tf({'day': dayWords(reset.millisecondsSinceEpoch)}), key: const ValueKey('vpn-reset'), style: quiet),
                if (u != null) Text('Up to {n} Mbit/s'.tf({'n': u.mbit}), style: quiet),
              ]),
            ),
          ]);
        }),
      ),
    ],
  );
}

/// More data for Stardust: a row for each size on offer, its price, and what the account has.
Widget _buy(BuildContext context, Vpn v) {
  // Not on an iPhone, where nothing is bought with Stardust (lib/stardust/stardust_here.dart).
  final have = Me.instance.souls;
  final packs = core.vpnDataChoices(spends: StardustHere.spends, packs: v.packs, perGb: v.stardustPerGb, buying: v.buying, have: have);
  if (packs.isEmpty) return const SizedBox.shrink();
  final problem = v.buyProblem;
  return PaneSection(
    title: 'Buy more',
    footer: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (problem != null) Builder(builder: (context) => Text(vpnProblemWords(problem), key: const ValueKey('vpn-buy-problem'), style: TextStyle(color: context.tokens.danger))),
      Text('You have {n}. Bought data is used after the free data and carries over to next month.'.tf({'n': soulsWords(have)}), key: const ValueKey('vpn-stardust')),
    ]),
    children: [
      for (final (:gb, :price, :disabled) in packs)
        SettingRow(
          key: ValueKey('vpn-buy-$gb'),
          icon: _icon(Lucide.gauge),
          label: '{n} GB'.tf({'n': gb}),
          hint: Text(soulsWords(price)),
          disabled: disabled,
          value: Text('Buy'.t),
          onPress: disabled ? null : () => unawaited(_askBuy(context, v, gb, price)),
        ),
    ],
  );
}

/// Asked before Stardust is spent.
Future<void> _askBuy(BuildContext context, Vpn v, int gb, int price) async {
  var yes = false;
  await showChoices(
    context,
    title: 'Buy {n} GB of VPN data for {price}?'.tf({'n': gb, 'price': soulsWords(price)}),
    choices: [Choice('Buy', Lucide.check, () => yes = true, hint: 'Used after your free data, and kept from month to month.')],
  );
  if (!yes) return;
  final done = await v.buy(gb, confirmedPrice: price);
  if (done && context.mounted) toast(context, '{n} GB added'.tf({'n': gb}));
}

/// The wallet that signs for the VPN (once, the first time), why the VPN asks for one, and its QR code (the built-in
/// wallet's code first, he chose).
///
/// Where the built-in wallet signs, its address as a QR code, as Settings › Wallet shows it. Where this device has no
/// wallet at all (it keeps no recovery words, and none is connected), a WalletConnect pairing code here on the page,
/// once asked for: a pairing reaches WalletConnect's relay, so it isn't started by opening the page. A pairing started
/// here is given up as the page goes, as the Wallet page gives up its own.
class _VpnWallet extends StatefulWidget {
  const _VpnWallet({required this.vpn});
  final Vpn vpn;

  @override
  State<_VpnWallet> createState() => _VpnWalletState();
}

class _VpnWalletState extends State<_VpnWallet> {
  /// Whether this page started a pairing, and so holds the wallet's line for it.
  bool _pairing = false;

  Wallet get w => widget.vpn.wallet;

  void _connect() {
    if (!_pairing) {
      _pairing = true;
      w.hold();
    }
    unawaited(w.startConnecting());
  }

  @override
  void dispose() {
    if (_pairing) {
      w.cancelConnecting();
      w.release();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: Listenable.merge([widget.vpn, w]), builder: (context, _) => _section(context));

  Widget _section(BuildContext context) {
    final t = context.tokens;
    final v = widget.vpn;
    final s = w.session;
    final own = w.usingOwn;
    final page = core.vpnWalletPage(addresses: [for (final chain in w.chains) w.addressOn(chain)], own: own, reconnect: v.problem?.reconnect ?? false, ready: w.ready, setup: w.setUp);
    final address = page.address;
    final again = page.again;
    final ownAddress = own ? w.own?.address : null;
    final uri = page.showCode ? w.connectUri : null;
    final problem = page.showCode ? w.connectProblem : null;
    final test = !StardustChain.mainnet;
    final corners = isBevelChrome(t) ? 0.0 : 14.0;
    return PaneSection(
      title: 'Signed by',
      description: Text('The VPN needs a wallet because it has no sign-up: your wallet signs once to link it to your account, and your month of data is counted against it instead of a name, email or phone number.'.t, key: const ValueKey('vpn-wallet-why')),
      footer: problem == null && !test
          ? null
          : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              if (problem != null) Text(problem, key: const ValueKey('vpn-wallet-problem'), style: TextStyle(color: t.danger)),
              if (test) Text('Test funds only, for now: Uplink\'s wallet is on Monad\'s testnet, where MON and Stardust are test coins worth nothing.'.t, key: const ValueKey('vpn-testnet')),
            ]),
      children: [
        SettingRow(
          key: const ValueKey('vpn-wallet'),
          icon: _icon(LucideMore.wallet),
          label: 'Your wallet',
          // The built-in wallet signs by itself, with no prompt: turning the VPN on is the asking, and
          // these words say so.
          hint: Text(own
              ? '{wallet} signs by itself the first time you turn the VPN on.'.tf({'wallet': '${'Your Uplink wallet'.t}${address == null ? '' : ' (${shortAddress(address)})'}'})
              : s == null
                  ? 'Connect a wallet to sign for the VPN once.'.t
                  : again
                      ? 'Connect it again so it can sign.'.t
                      : '${s.name}${address == null ? '' : ' · ${shortAddress(address)}'}'),
          value: Text(own ? 'Built in'.t : (s == null || again ? 'Connect'.t : 'Connected'.t)),
          onPress: () => push<void>(context, (_) => WalletScreen(wallet: w)),
        ),
        if (ownAddress != null)
          SettingRowBox(
            key: const ValueKey('vpn-wallet-qr'),
            child: Center(child: Padding(padding: EdgeInsets.symmetric(vertical: t.space(2)), child: QrView(data: ownAddress, size: 184, radius: corners, label: 'Your wallet address, as a QR code'.t))),
          ),
        if (uri != null) ...[
          SettingRowBox(
            key: const ValueKey('vpn-connect-qr'),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(padding: EdgeInsets.symmetric(vertical: t.space(2)), child: QrView(data: uri, size: 232, radius: corners, label: 'The wallet connection, as a QR code'.t)),
              Text('In your wallet\'s app, choose WalletConnect or its scanner and point it at this code. Then approve the connection there.'.t, textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
            ]),
          ),
          SettingRow(
            key: const ValueKey('vpn-connect-copy'),
            icon: _icon(Lucide.copy),
            label: 'Copy the link',
            hint: const Tr('For a wallet\'s WalletConnect field. Anyone with it could answer in your place, so paste it only into your wallet.'),
            onPress: () => walletCopy(context, uri, 'Link copied.'.t),
          ),
          SettingRow(key: const ValueKey('vpn-connect-cancel'), icon: _icon(Lucide.x), label: 'Cancel', onPress: w.cancelConnecting),
        ] else if (page.connect)
          SettingRow(
            key: const ValueKey('vpn-connect'),
            icon: _icon(LucideMore.qrCode),
            label: 'Show a code to connect a wallet',
            hint: const Tr('Over WalletConnect. Your wallet asks you before it shares anything.'),
            onPress: _connect,
          ),
      ],
    );
  }
}

/// The top of the page: a ring with the shield, how the VPN stands, and its switch.
class VpnHero extends StatefulWidget {
  const VpnHero({super.key, required this.vpn, required this.relays});
  final Vpn vpn;
  final OfficialRelays relays;

  @override
  State<VpnHero> createState() => _VpnHeroState();
}

class _VpnHeroState extends State<VpnHero> {
  Vpn get v => widget.vpn;

  @override
  void initState() {
    super.initState();
    v.addListener(_changed);
    if (v.offered) {
      // Held while the page is open: the relays are pinged and the usage asked.
      widget.relays.addListener(_changed);
      unawaited(() async {
        await v.load();
        if (vpnInspection(v).loadNodes) await v.loadNodes();
        await v.refreshUsage();
      }());
    }
  }

  @override
  void dispose() {
    v.removeListener(_changed);
    if (v.offered) widget.relays.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _flip(bool on) => unawaited(on ? v.turnOn() : v.turnOff());

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hue = settingsHue(t);
    final side = t.lenOf('4.5rem');
    final plan = vpnInspection(v);
    final busy = plan.busy;
    final title = !v.offered
        ? 'Coming soon'.t
        : switch (v.phase) {
            VpnPhase.on => 'VPN on'.t,
            VpnPhase.connecting => 'Connecting…'.t,
            VpnPhase.signing => 'Sign in your wallet'.t,
            VpnPhase.off => 'VPN off'.t,
          };
    final city = v.node?.city;
    final line = !v.offered
        ? 'The VPN is coming soon on this device.'.t
        : switch (v.phase) {
            VpnPhase.on => city == null ? 'Uplink\'s connections leave through an Uplink relay'.t : 'Uplink\'s connections leave through {city}'.tf({'city': city}),
            VpnPhase.signing => 'Your wallet asks you to sign once, to link it to your account. Nothing is spent.'.t,
            VpnPhase.connecting => city == null ? 'Connecting to the relay'.t : 'Connecting to {city}'.tf({'city': city}),
            VpnPhase.off => city == null ? 'Uplink\'s connections go out as usual'.t : 'Turn on to leave through {city}'.tf({'city': city}),
          };
    final problem = v.problem;
    return Semantics(
      container: true,
      child: DecoratedBox(
        key: const ValueKey('vpn-hero'),
        decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(t.radius('lg'))),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(5)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            // Its ring is the wait: light runs round it while a way out is found, closes the ring, and the shield is there.
            TraceBorder(
              state: busy ? Trace.busy : v.on ? Trace.done : Trace.none,
              color: hue,
              width: t.lenOf('0.15rem'),
              child: AnimatedContainer(
                duration: Pace.time(context, Pace.large),
                width: side,
                height: side,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: settingsHueWash(t),
                  border: Border.all(color: hue.withValues(alpha: v.on ? 0.9 : busy ? 0.12 : 0.35), width: t.lenOf('0.15rem')),
                ),
                alignment: Alignment.center,
                child: Passage(
                  place: v.on,
                  reach: 0,
                  child: AppIcon(v.on ? LucideMore.shieldCheck : Lucide.globe, size: side * 0.5, color: v.offered ? hue : t.color('app-ink-3')),
                ),
              ),
            ),
            SizedBox(height: t.space(3)),
            Text(title, key: const ValueKey('vpn-title'), textAlign: TextAlign.center, style: pageText(t, t.fontSize('xl'), weight: 'semibold', color: t.color('app-ink'))),
            SizedBox(height: t.lenOf('0.2rem')),
            Text(line, key: const ValueKey('vpn-status'), textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
            if (problem != null) ...[
              SizedBox(height: t.space(2)),
              Text(vpnProblemWords(problem), key: const ValueKey('vpn-problem'), textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.danger)),
            ],
            if (v.offered) ...[
              SizedBox(height: t.space(4)),
              GlacierSwitch(key: const ValueKey('vpn-switch'), checked: plan.checked, onCheckedChange: _flip, ariaLabel: 'VPN'),
            ],
          ]),
        ),
      ),
    );
  }
}
