import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../account/account.dart';
import '../../art/app_icon.dart';
import '../../desktop/ui/qr.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../me/me.dart';
import '../../me/username_approval_link.dart';
import '../../platform_info.dart';
import '../../store_build.dart';
import '../../wallet/wallet.dart';
import '../common/common.dart';
import '../dialup/bevel.dart' show isBevelChrome;

/// The sender. The public code contains a lookup hint only. A WalletConnect
/// pairing is separate, private and only created after an explicit press.
class UsernameApprovalQr extends StatelessWidget {
  const UsernameApprovalQr({super.key, required this.name, required this.expires, required this.local, this.stillAllowed, this.wallet, this.includeWallet = true});

  final String name;
  final int expires;
  final bool local;
  final bool Function()? stillAllowed;
  final Wallet? wallet;
  final bool includeWallet;

  @override
  Widget build(BuildContext context) {
    if (StoreBuild.on || name.length > 20 || name.contains('#') || core.collectibleName(name)?.name != name) {
      return const SizedBox.shrink();
    }
    final link = local ? null : UsernameApprovalLink.fromHold(name, expires);
    if (!local && link == null) return const SizedBox.shrink();
    return _BoundReservation(
      key: ValueKey((name, expires, local)),
      expires: expires,
      local: local,
      stillAllowed: stillAllowed,
      builder: (context, allowed) {
        if (local) {
          return PaneSection(
            title: 'Local simulation'.t,
            footer: Text('This code is a read-only receipt. Pairing an external wallet requires a live network.'.t),
            children: [_code(context, 'local-receipt', 'Local simulation\n@$name\n1 MON plus simulated gas', 'Local simulation receipt'.t)],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PaneSection(
              title: 'Continue on your phone'.t,
              footer: Text(
                'Scan with your phone and sign in to the same Uplink account. Check the reservation before reviewing any payment.'.t,
              ),
              children: [_code(context, 'uplink-hold', link!.url, 'Open this reservation in Uplink'.t)],
            ),
            if (includeWallet && (PlatformInfo.isMacOS || PlatformInfo.isLinux || PlatformInfo.isWindows)) ...[
              SizedBox(height: context.tokens.space(4)),
              UsernameWalletConnect(wallet: wallet ?? Wallet.instance, allowed: allowed),
            ],
          ],
        );
      },
    );
  }
}

Widget _code(BuildContext context, String key, String data, String label) => SettingRowBox(
  child: Center(
    child: QrView(key: ValueKey('username-$key-qr'), data: data, size: 212, radius: isBevelChrome(context.tokens) ? 0 : 14, label: label),
  ),
);

/// Invalidate both the visible code and any pending callback on expiry or
/// account changes. The local simulation never loads an account or wallet.
class _BoundReservation extends StatefulWidget {
  const _BoundReservation({super.key, required this.expires, required this.builder, this.local = false, this.stillAllowed});
  final int expires;
  final bool local;
  final bool Function()? stillAllowed;
  final Widget Function(BuildContext, bool Function()) builder;

  @override
  State<_BoundReservation> createState() => _BoundReservationState();
}

class _BoundReservationState extends State<_BoundReservation> {
  Account? _account;
  String? _owner;
  Timer? _expiry;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    if (!widget.local) {
      _account = Account.instance..addListener(_accountChanged);
      _owner = _account!.address;
    }
    final remaining = widget.expires - DateTime.now().millisecondsSinceEpoch;
    if (remaining > 0) _expiry = Timer(Duration(milliseconds: remaining), _close);
  }

  void _close() {
    if (mounted && !_closed) setState(() => _closed = true);
  }

  void _accountChanged() {
    if (_owner != _account?.address) _close();
  }

  bool _allowed() =>
      mounted &&
      !_closed &&
      !StoreBuild.on &&
      (widget.local || (_owner != null && _owner!.isNotEmpty && identical(_account, Account.instance) && _owner == _account?.address)) &&
      (widget.stillAllowed?.call() ?? true) &&
      DateTime.now().millisecondsSinceEpoch < widget.expires;

  @override
  void dispose() {
    _expiry?.cancel();
    _account?.removeListener(_accountChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_allowed()) return widget.builder(context, _allowed);
    return Text('Check the reservation again with the account that made it.'.t, style: pageText(context.tokens, 14));
  }
}

/// Start a private pairing only. Never ask for payment or reuse another page’s code.
class UsernameWalletConnect extends StatefulWidget {
  const UsernameWalletConnect({super.key, required this.wallet, required this.allowed});
  final Wallet wallet;
  final bool Function() allowed;

  @override
  State<UsernameWalletConnect> createState() => _UsernameWalletConnectState();
}

class _UsernameWalletConnectState extends State<UsernameWalletConnect> {
  bool _starting = false, _held = false;
  String? _uri, _problem;

  Future<void> _connect() async {
    final wallet = widget.wallet;
    if (_starting || _held || !widget.allowed() || !wallet.setUp || wallet.connecting || wallet.session != null) return;
    setState(() {
      _starting = true;
      _problem = null;
    });
    try {
      await wallet.load();
      if (!mounted || !identical(wallet, widget.wallet) || !widget.allowed() || wallet.session != null || wallet.connecting) return;
      wallet.hold();
      _held = true;
      await wallet.startConnecting();
      if (!mounted || !identical(wallet, widget.wallet)) return;
      _uri = wallet.connectUri;
      if (!widget.allowed()) _release(wallet);
    } catch (_) {
      if (mounted) {
        _problem = 'Couldn’t start WalletConnect. Try again.'.t;
        _release(wallet);
      }
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  void _release(Wallet wallet) {
    if (!_held) return;
    if (_uri != null && wallet.connectUri == _uri) wallet.cancelConnecting();
    wallet.release();
    _uri = null;
    _held = false;
  }

  @override
  void didUpdateWidget(UsernameWalletConnect oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.wallet, widget.wallet)) _release(oldWidget.wallet);
  }

  @override
  void dispose() {
    _release(widget.wallet);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wallet = widget.wallet;
    return ListenableBuilder(
      listenable: wallet,
      builder: (context, _) {
        if (!widget.allowed()) return const SizedBox.shrink();
        final uri = _uri;
        final pairing = _held && uri != null && uri.startsWith('wc:') && wallet.connectUri == uri;
        final connected = wallet.session != null;
        return PaneSection(
          title: 'External wallet'.t,
          footer: Text('Pair privately with WalletConnect. Connecting never signs a payment.'.t),
          children: [
            if (connected)
              SettingRow(label: 'Wallet connected'.t, hint: Text('Any payment needs a separate review.'.t))
            else if (!wallet.setUp)
              SettingRow(label: 'WalletConnect is unavailable in this build.'.t)
            else if (pairing) ...[
              if (wallet.onPhone)
                for (final app in WalletApp.known.where((app) => app.name == 'MetaMask'))
                  SettingRow(
                    label: 'Open MetaMask',
                    icon: const AppIcon(Lucide.externalLink, size: 18),
                    onPress: () async {
                      if (!widget.allowed() || wallet.connectUri != uri) return;
                      final opened = await wallet.openIn(app, uri);
                      if (!opened && context.mounted) toast(context, 'Open MetaMask and scan the pairing code.'.t);
                    },
                  ),
              _code(context, 'private-wallet', uri, 'Private WalletConnect pairing code'.t),
              SettingRow(label: 'Cancel pairing'.t, onPress: () => setState(() => _release(wallet))),
            ] else if (_held && !_starting)
              SettingRow(
                label: 'Close pairing'.t,
                hint: Text(wallet.connectProblem ?? 'No connection yet.'.t),
                onPress: () => setState(() => _release(wallet)),
              )
            else
              SettingRow(
                key: const ValueKey('username-connect-wallet'),
                icon: const AppIcon(LucideMore.wallet, size: 18),
                label: _starting ? 'Connecting…'.t : 'Connect a wallet'.t,
                hint: wallet.connecting
                    ? Text('Finish the existing wallet connection first.'.t)
                    : Text(_problem ?? 'Use MetaMask or another WalletConnect wallet on Monad Mainnet.'.t),
                disabled: _starting || wallet.connecting,
                onPress: _connect,
              ),
          ],
        );
      },
    );
  }
}

/// The receiving device verifies the hold through the signed-in directory.
/// A future live host may open a new native price and gas review through
/// [onReviewPayment]. That callback must never treat this QR as consent.
class UsernameApprovalReview extends StatelessWidget {
  const UsernameApprovalReview({super.key, required this.link, this.onReviewPayment});

  final UsernameApprovalLink link;
  final Future<void> Function(String name, int expires)? onReviewPayment;

  @override
  Widget build(BuildContext context) => GhostPage(
    title: 'Review reservation'.t,
    body: ListView(
      padding: EdgeInsets.all(context.tokens.space(4)),
      children: [
        _BoundReservation(
          key: ValueKey(link.url),
          expires: link.expires,
          builder: (_, allowed) => _Review(link: link, allowed: allowed, review: onReviewPayment),
        ),
      ],
    ),
  );
}

class _Review extends StatefulWidget {
  const _Review({required this.link, required this.allowed, this.review});
  final UsernameApprovalLink link;
  final bool Function() allowed;
  final Future<void> Function(String, int)? review;

  @override
  State<_Review> createState() => _ReviewState();
}

class _ReviewState extends State<_Review> {
  bool _matched = false, _checking = false;
  String? _problem;

  Future<void> _check() async {
    if (_checking || !widget.allowed()) return;
    final link = widget.link;
    final review = _matched ? widget.review : null;
    setState(() {
      _checking = true;
      _matched = false;
      _problem = null;
    });
    try {
      final frame = core.collectibleRequest(link.name, 'lookup');
      if (frame == null) return;
      final reply = await Me.instance.moneyDirectory(frame, 'collectible');
      if (!mounted || !widget.allowed()) return;
      final result = core.collectibleStatus(typed: link.name, op: 'lookup', reply: reply, now: DateTime.now().millisecondsSinceEpoch);
      if (!link.matches(result)) {
        _problem = 'This reservation is no longer available to this account.'.t;
      } else if (review == null || review != widget.review) {
        // A host replacement while the lookup was pending needs another press.
        _matched = true;
      } else {
        await review(link.name, link.expires);
      }
    } catch (_) {
      if (mounted) _problem = 'Couldn’t verify this reservation. Check again.'.t;
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) => PaneSection(
    title: '@${widget.link.name}',
    footer: Text(
      _problem ??
          (_matched
              ? widget.review == null
                    ? 'Reserved for this account. Minting isn’t available yet.'.t
                    : 'Check the price and network fee before signing.'.t
              : 'Only the account that reserved this name can continue.'.t),
    ),
    children: [
      SettingRow(
        key: const ValueKey('username-review-hold'),
        label: _checking
            ? 'Checking…'.t
            : _matched
            ? 'Review payment'.t
            : 'Check reservation'.t,
        disabled: _checking || (_matched && widget.review == null),
        onPress: _check,
      ),
    ],
  );
}
