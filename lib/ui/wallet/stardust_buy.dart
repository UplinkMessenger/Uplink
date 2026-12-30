import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../account/account.dart';
import '../../art/app_icon.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../me/me.dart';
import '../../sms.dart' show Sms;
import '../../stardust/stardust_here.dart';
import '../../store_build.dart';
import '../../wallet/chains.dart';
import '../../wallet/stardust_purchase.dart';
import '../../wallet/wallet.dart';
import '../account/computers.dart' show PairButton;
import '../common/boned.dart' show bonedWhile;
import '../common/common.dart';
import 'coin_icon.dart';
import 'stardust_links.dart' show OpenUrl;

/// A quote authorizes nothing. The wallet presents each allowance change and
/// the purchase as separate, explicit reviews. A pending hash only allows reads.
class StardustBuyPage extends StatefulWidget {
  const StardustBuyPage({super.key, required this.purchase, this.open});
  final StardustPurchase purchase;
  final OpenUrl? open;

  @override
  State<StardustBuyPage> createState() => _StardustBuyPageState();
}

class _StardustBuyPageState extends State<StardustBuyPage> {
  // Quick amounts are USDC inputs to the same Rust preview used for custom entries.
  static const _packs = ['0.50', '1.00', '2.50', '5.00'];
  bool _custom = false;
  final _amount = TextEditingController();
  final _scroll = ScrollController();
  final _wallet = Listenable.merge([Wallet.instance, Account.instance, Me.instance]);
  late final _sale = widget.purchase;
  bool get _active => mounted && identical(_sale, widget.purchase) && !StoreBuild.on && StardustHere.spends && _sale.active;
  bool get _current => _active && (ModalRoute.of(context)?.isCurrent ?? true);
  bool _busy = false;
  int? _rate;
  String? _error;
  Timer? _expiry, _poll;
  String? _pollHash, _previousAmount;
  int _attempts = 0;
  StardustQuote? _review;
  StardustReceipt? _receipt;

  @override
  void initState() {
    super.initState();
    if (!_active) return;
    _receipt = _sale.pending;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_current) return;
      if (_receipt == null) {
        _readRate();
      } else {
        _check();
      }
    });
  }

  @override
  void dispose() {
    _expiry?.cancel();
    _poll?.cancel();
    _scroll.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() work) async {
    if (_busy || !_current) return;
    _poll?.cancel();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
    } on StardustPurchaseError catch (e) {
      _error = e.message;
    } catch (_) {
      _error = "That didn't work. Try again.".t;
    } finally {
      if (mounted) {
        final pending = _active ? _sale.pending : null;
        if (pending != null) {
          // A lost broadcast reply is not proof of failure. Never prompt
          // for another payment while a receipt could still arrive.
          _error = null;
          _review = null;
          _receipt = pending;
          _scheduleCheck(pending.hash);
        }
        if (_error != null) _top();
        setState(() => _busy = false);
      }
    }
  }

  void _scheduleCheck(String hash) {
    if (_pollHash != hash) {
      _pollHash = hash;
      _attempts = 0;
    }
    if (_attempts >= 5) return;
    _poll = Timer(const Duration(seconds: 5), () {
      if (!_current || _busy || _receipt?.hash != hash || _sale.pending?.hash != hash) return;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
      _attempts++;
      unawaited(_check());
    });
  }

  void _top() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _readRate() => _run(() async {
    _rate = await _sale.rate();
  });

  void _edit() {
    if (_busy || !_current || _sale.pending != null) return;
    _expiry?.cancel();
    setState(() {
      _error = null;
      _receipt = null;
      _previousAmount = null;
      _review = null;
    });
    _top();
    if (_rate == null) _readRate();
  }

  Future<void> _loadQuote() async {
    if (!_current || _sale.pending != null) return;
    FocusScope.of(context).unfocus();
    _expiry?.cancel();
    final typed = _amount.text.trim();
    final draft = await _sale.quote(typed);
    if (!_current) return;
    // A successful approval or a retry is not agreement to a different price.
    // Use only the amounts returned by the service or the Rust preview.
    final prior = _review?.sdust ?? _receipt?.sdust;
    final rate = _rate;
    _previousAmount = null;
    if (prior != null && prior != draft.sdust) {
      _previousAmount = '$prior SDUST';
    } else if (rate != null && rate != draft.rate) {
      final old = core.stardustSalePreview(typed, rate);
      if (old != null) _previousAmount = _dust(old.stardust);
    }
    _rate = draft.rate;
    _review = draft;
    _expiry = Timer(draft.expires.difference(DateTime.now()), () {
      if (mounted && identical(_review, draft)) setState(() {});
    });
    _top();
  }

  Future<void> _quote() => _run(_loadQuote);

  Future<void> _showResult(StardustReceipt result) async {
    if (!_active) return;
    _review = null;
    _receipt = result;
    _amount.text = result.usdc;
    // Receipts may use a canonical amount without trailing zeroes.
    _custom = !_packs.contains(result.usdc);
    _top();
    if (result.approval && !result.pending && !result.reverted) {
      // A finalized allowance never spends the buyer's USDC on its own.
      // Fetch a fresh gas quote, then wait for a new press on the next review.
      await _loadQuote();
    }
  }

  Future<void> _check() => _run(() async {
    final sent = _receipt;
    if (sent == null || !sent.pending) return;
    await _showResult(await _sale.refresh(sent));
  });

  Future<void> _sign(StardustQuote shown) => _run(() async {
    bool current() => _current && identical(_review, shown) && shown.expires.isAfter(DateTime.now());
    if (!current() || _previousAmount != null || _sale.pending != null) return;
    _expiry?.cancel();
    try {
      await _showResult(await _sale.submit(shown, current));
    } finally {
      // A reviewed transaction is single use, even when transport fails.
      if (identical(_review, shown)) _review = null;
    }
  });

  Widget _space(Tokens t) => SizedBox(height: t.space(4));
  Widget _copy(Tokens t, String value) => Text(value, style: pageText(t, t.fontSize('sm'), height: 1.45, color: t.color('app-ink-2')));
  Widget _mono(Tokens t, String address) => Text(address, textDirection: TextDirection.ltr, style: pageText(t, 12, height: 1.4, mono: true));
  Widget _title(Tokens t, String title) => Semantics(
    header: true,
    child: Text(title, style: pageText(t, t.fontSize('2xl'), weight: 'bold', height: 1.24)),
  );
  Widget _action(String key, String label, LucideIcon icon, VoidCallback? onPressed) =>
      PairButton(key: ValueKey('dust-$key'), label: _busy ? 'Please wait…'.t : label, icon: icon, onPressed: _busy ? null : onPressed);
  Widget _editButton(Tokens t) => RowAction(
    key: const ValueKey('dust-edit'),
    disabled: _busy,
    onPress: _edit,
    child: Text('Another amount'.t, style: pageText(t, 14, weight: 'semibold')),
  );

  Widget _walletRow(Tokens t) => SettingRow(label: 'Your wallet', hint: _mono(t, _sale.buyer), value: Text('Monad Mainnet'.t));
  // Keep every digit on a payment path, also above the sidebar's 10k cutoff.
  String _dust(int units) => '${core.moneyGrouped(value: '$units', places: 0, most: 0)} SDUST';
  String _price(int rate) => '1 USDC = ${_dust(rate)}';
  Widget _coin(Tokens t, WalletAsset asset, String label, String value, {String? hint}) => SettingRow(
    icon: CoinIcon(asset, size: 24),
    label: label,
    hint: hint == null ? null : Text(hint, textDirection: TextDirection.ltr),
    value: Text(
      value,
      textDirection: TextDirection.ltr,
      style: pageText(t, t.fontSize('md'), weight: 'semibold'),
    ),
  );

  void _choose({String amount = '', bool custom = false}) {
    if (_busy || !_current || _sale.pending != null) return;
    FocusScope.of(context).unfocus();
    final changedMode = _custom != custom;
    setState(() {
      _error = null;
      _custom = custom;
      _amount.text = amount;
    });
    if (changedMode) _top();
  }

  Widget _pack(Tokens t, String amount, int rate) {
    final preview = core.stardustSalePreview(amount, rate);
    final selected = _amount.text == amount;
    return Semantics(
      selected: selected,
      child: SettingRow(
        key: ValueKey('dust-pack-$amount'),
        icon: CoinIcon(WalletAsset.stardust, size: 24),
        label: preview == null ? '—' : _dust(preview.stardust),
        value: Text(
          '$amount USDC',
          textDirection: TextDirection.ltr,
          style: pageText(t, 16, weight: 'semibold'),
        ),
        control: selected ? const AppIcon(Lucide.check, size: 20) : const SizedBox(width: 20),
        disabled: _busy || preview == null,
        onPress: () => _choose(amount: amount),
      ),
    );
  }

  List<Widget> _entry(Tokens t) {
    final rate = _rate;
    final typed = _amount.text.trim();
    final preview = rate == null || typed.isEmpty ? null : core.stardustSalePreview(typed, rate);
    final invalid = rate != null && typed.isNotEmpty && preview == null;
    if (!_custom && rate != null) {
      return [
        _title(t, 'Choose an amount'.t),
        SizedBox(height: t.space(1)),
        _copy(t, _price(rate)),
        _space(t),
        PaneSection(
          children: [
            for (final amount in _packs) _pack(t, amount, rate),
            SettingRow(
              key: const ValueKey('dust-custom'),
              label: 'Custom amount'.t,
              icon: const AppIcon(Lucide.pencil, size: 18),
              disabled: _busy,
              onPress: () => _choose(custom: true),
            ),
          ],
        ),
        _space(t),
        PaneSection(children: [_walletRow(t)]),
        _space(t),
        _copy(t, 'You’ll review the USDC approval and the purchase separately. Network fees are paid in MON.'.t),
        _space(t),
        _action('review', 'Review purchase'.t, Lucide.arrowRight, preview == null ? null : _quote),
        _space(t),
        _copy(t, 'Uplink sets this price. Resale and cash-out aren’t guaranteed.'.t),
      ];
    }
    return [
      PaneSection(children: [_walletRow(t)]),
      _space(t),
      Text('Amount'.t, style: pageText(t, t.fontSize('md'), weight: 'semibold')),
      SizedBox(height: t.space(2)),
      GlacierInput(
        key: const ValueKey('dust-input'),
        controller: _amount,
        inputMode: const TextInputType.numberWithOptions(decimal: true),
        readOnly: _busy || rate == null,
        autoCorrect: false,
        spellCheck: false,
        ariaLabel: 'How much {coin}'.tf({'coin': 'USDC'}),
        ariaInvalid: invalid,
        placeholder: '0.00',
        leadingIcon: CoinIcon(WalletAsset.usdcMonad, size: 19),
        trailingExtent: 54,
        trailing: Text('USDC', style: pageText(t, t.fontSize('sm'), weight: 'semibold')),
        onChange: (_) => setState(() => _error = null),
        onSubmitted: (_) {
          if (preview != null) _quote();
        },
      ),
      _space(t),
      PaneSection(
        children: [
          bonedWhile(
            rate == null && _error == null,
            _coin(t, WalletAsset.stardust, 'You receive'.t, preview == null ? '—' : _dust(preview.stardust), hint: rate == null ? '—' : _price(rate)),
          ),
        ],
      ),
      _space(t),
      if (invalid)
        _copy(t, 'Enter a USDC amount that buys whole Stardust.'.t)
      else
        _copy(t, 'Uplink sets this price. Resale and cash-out aren’t guaranteed.'.t),
      _space(t),
      if (rate == null && _error != null)
        _action('retry', 'Try again'.t, Lucide.refreshCw, _readRate)
      else
        _action('review', 'Review purchase'.t, Lucide.arrowRight, preview == null ? null : _quote),
      if (_custom)
        RowAction(
          key: const ValueKey('dust-packs'),
          disabled: _busy,
          onPress: () => _choose(),
          child: Text('Choose a pack'.t, style: pageText(t, 14, weight: 'semibold')),
        ),
    ];
  }

  Widget _transaction(Tokens t, StardustReceipt receipt) => SettingRow(
    key: const ValueKey('dust-explorer'),
    label: 'View on MonadScan',
    hint: _mono(t, receipt.hash),
    value: const AppIcon(Lucide.externalLink, size: 16),
    onPress: () => unawaited((widget.open ?? Sms.instance.openLink)(WalletChain.monad.txPage(receipt.hash))),
  );

  List<Widget> _terms(Tokens t, StardustQuote order) {
    final expired = !order.expires.isAfter(DateTime.now());
    final old = _previousAmount;
    if (!expired && old != null) {
      return [
        _title(t, 'Price changed'.t),
        _space(t),
        PaneSection(
          children: [
            _coin(t, WalletAsset.usdcMonad, 'Amount'.t, '${order.usdc} USDC'),
            _coin(t, WalletAsset.stardust, 'You receive'.t, '$old → ${order.sdust} SDUST', hint: _price(order.rate)),
          ],
        ),
        _space(t),
        _action('changed', 'Review purchase'.t, Lucide.arrowRight, () {
          if (!_busy && _current && identical(_review, order)) setState(() => _previousAmount = null);
        }),
        _editButton(t),
      ];
    }
    final (title, label) = order.reset
        ? ('Reset USDC approval'.t, 'Reset USDC approval'.t)
        : order.approval
        ? ('Approve USDC'.t, 'Sign approval'.t)
        : ('Review purchase'.t, 'Sign and pay {amount}'.tf({'amount': '${order.usdc} USDC'}));
    return [
      _title(t, title),
      _space(t),
      PaneSection(
        children: [
          _walletRow(t),
          SettingRow(label: 'Sale contract', hint: _mono(t, order.contract)),
          if (!order.approval) SettingRow(label: 'Recipient', hint: _mono(t, order.treasury)),
        ],
      ),
      _space(t),
      if (order.reset)
        _copy(t, 'This sets the USDC allowance to zero. You pay only the network fee.'.t)
      else if (order.approval)
        _copy(
          t,
          'This contract can spend up to {price}. The approval stays active until used or revoked. You’ll review the purchase separately.'.tf({
            'price': '${order.usdc} USDC',
          }),
        )
      else
        _copy(t, 'Uplink sets this price. Resale and cash-out aren’t guaranteed.'.t),
      _space(t),
      PaneSection(
        children: [
          if (!order.reset) ...[
            _coin(t, WalletAsset.usdcMonad, order.approval ? 'Amount'.t : 'Buyer pays'.t, '${order.usdc} USDC'),
            _coin(t, WalletAsset.stardust, 'You receive'.t, '${order.sdust} SDUST', hint: _price(order.rate)),
          ],
          _coin(t, WalletAsset.mon, 'Maximum network fee'.t, '${order.maximumFee} MON'),
        ],
      ),
      _space(t),
      if (expired) ...[
        _copy(t, 'Quote expired'.t),
        _action('requote', 'Refresh'.t, Lucide.refreshCw, _quote),
      ] else
        _action(
          order.reset
              ? 'reset'
              : order.approval
              ? 'approve'
              : 'pay',
          label,
          Lucide.penLine,
          () => _sign(order),
        ),
      _editButton(t),
      if (_receipt case final previous?) PaneSection(children: [_transaction(t, previous)]),
    ];
  }

  List<Widget> _status(Tokens t, StardustReceipt receipt) {
    final pending = receipt.pending, reverted = receipt.reverted;
    final success = !pending && !reverted;
    return [
      _title(
        t,
        pending
            ? 'Waiting for confirmation…'.t
            : reverted
            ? 'Failed'.t
            : 'Confirmed'.t,
      ),
      _space(t),
      PaneSection(
        children: [
          if (receipt.approval)
            _coin(t, WalletAsset.usdcMonad, receipt.reset ? 'Reset USDC approval'.t : 'Approve USDC'.t, receipt.reset ? '0 USDC' : '${receipt.usdc} USDC')
          else ...[
            _coin(t, WalletAsset.usdcMonad, success ? 'Paid'.t : 'Amount'.t, '${receipt.usdc} USDC'),
            if (success) _coin(t, WalletAsset.stardust, 'You received'.t, '${receipt.sdust} SDUST'),
          ],
          _walletRow(t),
          _transaction(t, receipt),
        ],
      ),
      _space(t),
      if (pending) ...[
        _copy(t, 'Still waiting for confirmation. Check your wallet before paying again.'.t),
        _space(t),
        _action('check', 'Check transaction'.t, Lucide.refreshCw, _check),
      ] else if (reverted) ...[
        _copy(t, 'The transaction reverted. Network fees may still apply.'.t),
        _space(t),
        _action('retry', 'Try again'.t, Lucide.refreshCw, _edit),
      ] else if (receipt.approval) ...[
        _action('review', 'Review purchase'.t, Lucide.arrowRight, _quote),
        _editButton(t),
      ] else
        _action('done', 'Done'.t, Lucide.check, () => Navigator.of(context).pop()),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GhostPage(
      title: 'Buy Stardust'.t,
      titleLeading: const StardustIcon(size: 22),
      body: ListenableBuilder(
        listenable: _wallet,
        builder: (context, _) => Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!_active)
                    _copy(t, 'Connect to Uplink and choose a wallet on Monad Mainnet.'.t)
                  else ...[
                    if (_error case final message?) ...[
                      Semantics(
                        liveRegion: true,
                        child: Text(message, style: pageText(t, t.fontSize('sm'), height: 1.45, color: t.danger)),
                      ),
                      _space(t),
                    ],
                    if (_review case final order?) ..._terms(t, order) else if (_receipt case final receipt?) ..._status(t, receipt) else ..._entry(t),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
