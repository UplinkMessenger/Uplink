import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import '../../account/account.dart';
import '../../analytics/analytics.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../plugins/username_registrations.dart';
import '../../wallet/chains.dart';
import '../../wallet/ledger_wallet.dart';
import '../../wallet/wallet.dart';
import '../account/computers.dart' show PairButton;
import '../common/common.dart';
import 'wallet_home.dart';
import 'wallet_usernames.dart';
import 'wallet_screen.dart';

enum _Route { choose, pair, ledger, portfolio }

/// Entering Wallet is distinct from entering the Uplink account. Only the
/// method and account number can be remembered. Ledger is always verified.
class WalletEntry extends StatefulWidget implements UsagePage {
  @override
  String get usagePage => 'wallet/home';
  const WalletEntry({super.key, this.wallet, this.device = const LedgerDevice(), this.registration, this.place = WalletPlace.overview});
  final WalletPlace place;
  final UsernameRegistrationReview? registration;
  final Wallet? wallet;
  final LedgerDevice device;
  @override
  State<WalletEntry> createState() => _WalletEntryState();
}

class _WalletEntryState extends State<WalletEntry> with WidgetsBindingObserver, WalletAttending<WalletEntry> {
  @override
  Wallet get wallet => widget.wallet ?? Wallet.instance;
  static const _preference = 'wallet_entry';
  _Route _route = _Route.choose;
  bool _remember = false, _busy = false;
  Wallet? _pairWallet;
  String? _pairUri;
  String? _problem, _preview, _topic, _ownAtEntry;
  int _index = 1, _generation = 0;
  LedgerSession? _ledger;
  late final Account _account;
  String? _signedIn;

  void _accountChanged() {
    if (!mounted || _signedIn == _account.address) return;
    _signedIn = _account.address;
    setState(_reset);
  }

  @override
  void initState() {
    super.initState();
    _account = Account.instance;
    _signedIn = _account.address;
    _account.addListener(_accountChanged);
    attendWallet();
    WidgetsBinding.instance.addPostFrameCallback((_) => _restore());
  }

  Future<void> _restore() async {
    if (!mounted || _generation != 0) return;
    final generation = _generation;
    final choice = AppState.maybeOf(context)?.choice(_preference, '');
    final number = choice != null && choice.startsWith('ledger:') ? int.tryParse(choice.substring(7)) : null;
    if (number != null && number >= 1 && number <= 100 && widget.device.available) {
      if (!_busy && _route == _Route.choose) {
        setState(() {
          _index = number;
          _remember = true;
          _route = _Route.ledger;
        });
      }
      return;
    }
    if (choice != 'own' && choice != 'peer') return;
    if (!wallet.loaded) await wallet.load();
    if (!mounted || generation != _generation || _route != _Route.choose || _busy) return;
    if (choice == 'own' ? wallet.own != null : wallet.session != null) {
      _remember = true;
      await _select(choice == 'own');
    }
  }

  @override
  void walletChanged() {
    if (!mounted) return;
    if (_route == _Route.portfolio &&
        !_busy &&
        (_ownAtEntry != wallet.own?.address ||
            (_ledger == null && (_topic == null ? !wallet.usingOwn : wallet.session?.topic != _topic || wallet.usingOwn)))) {
      _reset();
    }
    super.walletChanged();
  }

  @override
  void didUpdateWidget(WalletEntry oldWidget) {
    if (oldWidget.wallet != widget.wallet || oldWidget.device != widget.device) {
      _reset();
    }
    super.didUpdateWidget(oldWidget);
  }

  void _endPairing() {
    final started = _pairWallet;
    if (_pairUri != null && started != null && started.connectUri == _pairUri) started.cancelConnecting();
    _pairWallet = null;
    _pairUri = null;
  }

  void _reset() {
    _generation++;
    _remember = false;
    _route = _Route.choose;
    _preview = _problem = _topic = _ownAtEntry = null;
    _ledger = null;
    _busy = false;
    _endPairing();
  }

  void _choose() {
    AppState.maybeOf(context)?.set(_preference, '');
    setState(_reset);
  }

  @override
  void dispose() {
    _generation++;
    _ledger = null;
    _account.removeListener(_accountChanged);
    leaveWallet();
    _endPairing();
    super.dispose();
  }

  Future<void> _select(bool own) async {
    if (_busy) return;
    final version = ++_generation;
    final who = wallet.own?.address;
    final topic = wallet.session?.topic;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      if (!own && topic == null) {
        if (!wallet.setUp) throw WalletError('WalletConnect is unavailable in this build.'.t);
        if (wallet.connecting) throw WalletError('Finish the existing wallet connection first.'.t);
        final started = wallet;
        setState(() => _route = _Route.pair);
        await started.startConnecting();
        if (!mounted || version != _generation || !identical(started, wallet)) return;
        _pairWallet = started;
        _pairUri = started.connectUri;
        return;
      }
      if (own && who == null) throw WalletError('Set up your Uplink wallet'.t);
      if (wallet.usingOwn != own) await wallet.useOwn(own);
      if (!mounted || version != _generation) return;
      if (wallet.usingOwn != own || who != wallet.own?.address || !own && wallet.session?.topic != topic) {
        throw WalletError('Check the wallet address.'.t);
      }
      _topic = own ? null : topic;
      _ownAtEntry = who;
      _route = _Route.portfolio;
      _endPairing();
      AppState.maybeOf(context)?.set(_preference, _remember ? (own ? 'own' : 'peer') : '');
    } catch (e) {
      if (mounted && version == _generation) _problem = e is WalletError ? e.message : 'Not connected'.t;
    } finally {
      if (mounted && version == _generation) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    if (_busy || !wallet.loaded || !widget.device.available) return;
    final version = ++_generation;
    final expected = _preview;
    final index = _index;
    final owner = wallet.own?.address;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final result = expected == null ? await widget.device.preview(index) : await widget.device.login(index, expected);
      if (!mounted || version != _generation || _route != _Route.ledger) return;
      final address = result.address;
      if (result.issue != null || address == null || !RegExp(r'^0x[0-9a-fA-F]{40}$').hasMatch(address)) {
        throw WalletError(LedgerDevice.problem(result.issue));
      }
      if (owner != wallet.own?.address || expected != null && address != expected) {
        throw WalletError('Check the wallet address.'.t);
      }
      if (expected == null) {
        _preview = address;
        return;
      }
      _ownAtEntry = owner;
      _ledger = LedgerSession(
        device: widget.device,
        account: index,
        address: address,
        active: () => mounted && version == _generation && _route == _Route.portfolio && wallet.own?.address == owner,
      );
      _route = _Route.portfolio;
      AppState.maybeOf(context)?.set(_preference, _remember ? 'ledger:$index' : '');
    } catch (e) {
      if (mounted && version == _generation) {
        _preview = null;
        _problem = e is WalletError ? e.message : 'Couldn’t connect to Ledger.'.t;
      }
    } finally {
      if (mounted && version == _generation) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_route == _Route.portfolio) {
      if (widget.registration case final review?) {
        return WalletUsernames(bulk: true, ledger: _ledger, registration: review);
      }
      final place = _ledger != null && widget.place == WalletPlace.stardust ? WalletPlace.overview : widget.place;
      return WalletHome(wallet: widget.wallet, ledger: _ledger, onSwitch: _choose, place: place);
    }
    final t = context.tokens;
    final own = wallet.own;
    final peer = wallet.session;
    final usb = _route == _Route.ledger;
    final pairing = _route == _Route.pair;
    final title = usb
        ? 'Ledger · USB'
        : pairing
        ? 'WalletConnect'
        : 'Choose a wallet'.t;
    final next = _busy || !wallet.loaded ? null : _verify;
    return GhostPage(
      title: 'Wallet',
      noBar: true,
      noBarStep: false,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(t.space(5)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 506),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (usb || pairing)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: RowAction(
                        onPress: _choose,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const AppIcon(Lucide.arrowLeft, size: 16),
                            SizedBox(width: t.space(2)),
                            Text('Back'.t, style: pageText(t, 14)),
                          ],
                        ),
                      ),
                    ),
                  SizedBox(height: t.space(4)),
                  _WalletIllustration(usb: usb),
                  SizedBox(height: t.space(5)),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: pageText(t, 28, weight: 'bold', height: 1.22),
                  ),
                  SizedBox(height: t.space(6)),
                  if (usb) ...[
                    Text(
                      'Connect and unlock your Ledger, then open the Ethereum app.'.t,
                      style: pageText(t, 15, color: t.color('app-ink-2'), height: 1.4),
                    ),
                    SizedBox(height: t.space(4)),
                    PaneSection(
                      children: [
                        SettingRow(
                          label: 'Account',
                          hint: Text("m/44'/60'/${_index - 1}'/0/0", textDirection: TextDirection.ltr),
                          value: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _counter(-1),
                              Text('$_index', style: pageText(t, 16, weight: 'medium')),
                              _counter(1),
                            ],
                          ),
                        ),
                        if (_preview case final address?)
                          SettingRow(
                            label: 'Monad Mainnet',
                            hint: Text(
                              address,
                              key: const ValueKey('ledger-preview-address'),
                              textDirection: TextDirection.ltr,
                              style: pageText(t, 13, mono: true),
                            ),
                          ),
                      ],
                    ),
                    if (_preview != null) ...[
                      SizedBox(height: t.space(3)),
                      Text(
                        'Check the address on your Ledger and sign the login message. No payment is made.'.t,
                        style: pageText(t, 14, height: 1.4, color: t.color('app-ink-2')),
                      ),
                    ],
                    SizedBox(height: t.space(4)),
                    PairButton(
                      key: const ValueKey('ledger-verify'),
                      label: _busy
                          ? 'Waiting for {wallet}…'.tf({'wallet': 'Ledger'})
                          : _preview == null
                          ? 'Connect {app}'.tf({'app': 'Ledger'})
                          : 'Verify and sign in'.t,
                      icon: Lucide.usb,
                      onPressed: next,
                    ),
                  ] else if (pairing) ...[
                    if (peer != null)
                      PairButton(
                        key: const ValueKey('wallet-enter-peer'),
                        label: 'Open {wallet}'.tf({'wallet': peer.name}),
                        icon: Lucide.link,
                        onPressed: _busy ? null : () => _select(false),
                      )
                    else if (_pairUri != null && wallet.connectUri == _pairUri && identical(_pairWallet, wallet))
                      WalletScreen(wallet: widget.wallet, pane: true)
                    else if (!_busy) ...[
                      Text(wallet.connectProblem ?? 'Not connected'.t, style: pageText(t, 14)),
                      PairButton(label: 'Try again'.t, icon: Lucide.refreshCw, onPressed: () => _select(false)),
                    ] else
                      Text('Connecting…'.t, style: pageText(t, 15)),
                  ] else ...[
                    PaneSection(
                      children: [
                        SettingRow(
                          key: const ValueKey('wallet-enter-own'),
                          icon: const AppIcon(LucideMore.wallet, size: 22),
                          label: 'Uplink wallet',
                          hint: Text(
                            !wallet.loaded
                                ? 'Loading wallet…'.t
                                : own == null
                                ? 'Set up your Uplink wallet'.t
                                : '${'Built in'.t} · ${shortAddress(own.address)}',
                          ),
                          disabled: _busy || !wallet.loaded || own == null,
                          onPress: () => _select(true),
                        ),
                        if (widget.device.available)
                          SettingRow(
                            key: const ValueKey('wallet-enter-ledger'),
                            icon: const AppIcon(Lucide.usb, size: 22),
                            label: 'Ledger · USB',
                            hint: Text('Monad Mainnet'.t),
                            disabled: _busy || !wallet.loaded,
                            onPress: () => setState(() {
                              _generation++;
                              _route = _Route.ledger;
                              _problem = null;
                            }),
                          ),
                        SettingRow(
                          key: const ValueKey('wallet-enter-connect'),
                          icon: const AppIcon(Lucide.link, size: 22),
                          label: peer?.name ?? 'Connect a wallet'.t,
                          hint: Text(peer != null ? 'WalletConnect' : 'WalletConnect · MetaMask · Rainbow'),
                          disabled: _busy || !wallet.loaded,
                          onPress: () => _select(false),
                        ),
                      ],
                    ),
                    SizedBox(height: t.space(4)),
                    PaneSection(
                      children: [
                        SettingRow(
                          key: const ValueKey('wallet-remember'),
                          label: 'Remember this wallet',
                          disabled: _busy,
                          control: GlacierSwitch(
                            checked: _remember,
                            ariaLabel: 'Remember this wallet'.t,
                            onCheckedChange: (v) => setState(() => _remember = v),
                          ),
                          onPress: () => setState(() => _remember = !_remember),
                        ),
                      ],
                    ),
                  ],
                  if (_problem case final reason?) ...[
                    SizedBox(height: t.space(4)),
                    Semantics(liveRegion: true, child: Text(reason, style: pageText(t, 14, height: 1.4))),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _counter(int by) {
    final enabled = !_busy && _index + by >= 1 && _index + by <= 100;
    return Semantics(
      button: true,
      enabled: enabled,
      label: by == 1 ? 'Next'.t : 'Previous'.t,
      child: RowAction(
        key: ValueKey(by == 1 ? 'ledger-next-account' : 'ledger-previous-account'),
        onPress: () {
          if (enabled) {
            setState(() {
              _index += by;
              _preview = null;
              _problem = null;
            });
          }
        },
        child: SizedBox.square(
          dimension: 42,
          child: Center(
            child: Opacity(opacity: enabled ? 1 : 0.3, child: AppIcon(by == 1 ? Lucide.plus : Lucide.minus, size: 16)),
          ),
        ),
      ),
    );
  }
}

/// A pair of offset, theme-coloured cards behind a wallet or hardware key.
class _WalletIllustration extends StatelessWidget {
  const _WalletIllustration({required this.usb});
  final bool usb;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = t.color('app-ink'), paper = t.color('app-paper'), line = t.color('app-rule');
    if (usb) {
      final shell = Color.lerp(ink, paper, .32)!;
      return Center(
        child: SizedBox(
          width: 140,
          height: 100,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 15,
                top: 46,
                child: Container(
                  width: 110,
                  height: 39,
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: 12),
                  decoration: BoxDecoration(
                    color: line,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: shell),
                  ),
                  child: Container(
                    width: 48,
                    height: 20,
                    decoration: BoxDecoration(color: paper, borderRadius: BorderRadius.circular(3)),
                  ),
                ),
              ),
              Positioned(
                left: 15,
                top: 46,
                child: Transform.rotate(
                  angle: -.48,
                  alignment: const Alignment(-.64, 0),
                  child: Container(
                    width: 110,
                    height: 39,
                    padding: const EdgeInsets.all(8),
                    alignment: Alignment.centerLeft,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [ink, shell], begin: Alignment.topLeft, end: Alignment.bottomRight),
                      borderRadius: BorderRadius.circular(7),
                      boxShadow: [BoxShadow(color: paper.withValues(alpha: .26), offset: const Offset(0, 3), blurRadius: 8)],
                    ),
                    child: Container(
                      width: 23,
                      height: 23,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: line,
                        border: Border.all(color: paper, width: 5),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    Widget card(Color fill, Color color, {bool front = false}) => Container(
      width: 110,
      height: 70,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: fill,
        border: Border.all(color: front ? fill : line),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          AppIcon(LucideMore.wallet, size: 21, color: color),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (var i = 0; i < 4; i++)
                Container(
                  width: 15,
                  height: 3,
                  decoration: BoxDecoration(color: color.withValues(alpha: .66), borderRadius: BorderRadius.circular(4)),
                ),
            ],
          ),
        ],
      ),
    );
    return SizedBox(
      height: 104,
      child: Center(
        child: SizedBox(
          width: 174,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(left: 5, top: 10, child: Transform.rotate(angle: -.19, child: card(Color.lerp(paper, ink, .25)!, ink))),
              Positioned(right: 6, top: 22, child: Transform.rotate(angle: .12, child: card(ink, paper, front: true))),
            ],
          ),
        ),
      ),
    );
  }
}
