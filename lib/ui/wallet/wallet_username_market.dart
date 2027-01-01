import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../kit/settings_type.dart' show bigText;
import '../../l10n/words.dart';
import '../../me/me.dart';
import '../../stardust/stardust_v2.dart' show StardustSpendError;
import '../../wallet/chains.dart';
import '../../wallet/username_book.dart';
import '../../wallet/username_chain.dart';
import '../../wallet/username_market.dart';
import '../../wallet/username_purchase.dart';
import '../../wallet/wallet.dart';
import '../common/common.dart';
import '../common/username_spotlight.dart';
import '../people/collectible_names.dart';

Future<void> showStardustMarket(BuildContext context, {required String name, required bool selling}) async {
  await push<void>(context, (_) => WalletUsernameMarket(name: name, selling: selling));
}

/// A directory row is only a spelling. Recheck the offer and its owner in
/// the wallet before showing terms, and review each signature separately.
class WalletUsernameMarket extends StatefulWidget {
  const WalletUsernameMarket({super.key, required this.name, required this.selling, this.market});
  final String name;
  final bool selling;
  final StardustMarket? market;
  @override
  State<WalletUsernameMarket> createState() => _WalletUsernameMarketState();
}

class _WalletUsernameMarketState extends State<WalletUsernameMarket> {
  static const _public = '0x0000000000000000000000000000000000000000';
  final _price = TextEditingController(text: '5000');
  final _target = TextEditingController();
  late final UsernamePurchase? _source = widget.market == null ? UsernamePurchase.current(() => mounted) : null;
  late final StardustMarket? _market = widget.market ?? (_source == null || _source.external ? null : StardustMarket(_source, widget.name));
  bool get _active => mounted && _market != null && (_source?.allowed() ?? widget.market != null);
  bool _private = false, _busy = false, _loaded = false;
  int _days = 7;
  String? _error, _pending, _complete;
  List<String> _names = const [];
  core.StardustListing? _offer, _draft;
  static String _amount(String value) => '${coinsWords(BigInt.parse(value))} SDUST';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _price.dispose();
    _target.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(StardustMarket) task) async {
    if (_busy || !_active) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await task(_market!);
    } on DifferentStardustAllowance {
      _error = 'This wallet already approved a different SDUST amount. Use or revoke that approval before setting a new one.'.t;
    } on StardustSpendError catch (e) {
      _error = e.message;
    } on WalletError catch (e) {
      _error = e.message;
    } catch (_) {
      _error = 'Couldn’t verify the sale. Check its status before trying again.'.t;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() => _run((market) async {
    _loaded = false;
    _draft = null;
    if (widget.name.isEmpty) {
      final names = await market.names();
      _names = names.where((name) => core.collectibleName(name)?.name == name).toSet().toList();
    } else {
      _offer = await market.offer();
    }
    _loaded = true;
  });

  Future<void> _prepare() => _run((market) async {
    final price = int.tryParse(_price.text.trim());
    if (price == null || price < UsernameChain.stardustCost || price > 1000000000 || '$price' != _price.text.trim()) {
      _error = 'Enter a whole number from 5,000 to 1,000,000,000 SDUST.'.t;
      return;
    }
    final target = _private ? core.walletAddress(_target.text.trim())?.toLowerCase() : null;
    if (_private && (target == null || target == _public || target == market.wallet)) {
      _error = 'Enter the buyer’s Monad wallet address.'.t;
      return;
    }
    _draft = await market.draft(wholePrice: price, target: target, days: _days);
  });

  Future<bool> _review(String action, core.StardustListing listing, BigInt fee) async {
    if (!_active || listing != (_draft ?? _offer) || listing.name != widget.name) return false;
    final quote = _market!.quote(listing);
    if (quote == null) return false;
    final (title, message, button) = switch (action) {
      'allowBuy' => (
        'Approve Stardust'.t,
        'This contract can spend up to {price}. The approval stays active until used or revoked. You’ll review the purchase separately.'.tf({
          'price': _amount(quote.price),
        }),
        'Sign approval'.t,
      ),
      'allowSell' => (
        'Approve this username'.t,
        'This lets the contract transfer only @{name}. You’ll review the listing separately.'.tf({'name': listing.name}),
        'Sign approval'.t,
      ),
      'list' => ('List @{name}?'.tf({'name': listing.name}), 'Once sold, this name leaves your wallet and unlinks from your profile.'.t, 'Sign listing'.t),
      'buy' => (
        'Buy @{name}?'.tf({'name': listing.name}),
        'Payment and transfer happen together. You’ll approve linking separately.'.t,
        'Sign and pay {amount}'.tf({'amount': _amount(quote.price)}),
      ),
      'cancel' => (
        'Cancel the listing for @{name}?'.tf({'name': listing.name}),
        'This invalidates outstanding offers you signed for this name. A sale can still go through until cancellation is confirmed.'.t,
        'Sign cancellation'.t,
      ),
      _ => throw const FormatException('Unknown review'),
    };
    final t = context.tokens;
    var accepted = false;
    await showChoices(
      context,
      title: title,
      header: Padding(
        padding: EdgeInsets.symmetric(horizontal: t.space(4)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('@${listing.name} · ${'Monad Mainnet'.t}', style: pageText(t, 15, weight: 'semibold', color: t.usernameAccent)),
            ..._terms(t, listing, quote),
            _detail(t, 'Your wallet'.t, _market.wallet),
            _detail(t, 'Username contract'.t, listing.helper),
            if (action == 'allowBuy' || action == 'allowSell') ...[
              _detail(t, 'Maximum network fee'.t, '${coinsWords(fee)} MON'),
              Text('Uplink adds any missing MON for this fee.'.t, style: pageText(t, 13, height: 1.4)),
            ] else
              _detail(t, 'Network fee'.t, 'Paid by Uplink'.t),
            Text(message, style: pageText(t, 13, height: 1.4)),
          ],
        ),
      ),
      choices: [Choice(button, Lucide.penLine, () => accepted = true), Choice('Back'.t, Lucide.arrowLeft, () {})],
    );
    return accepted && _active && _market.quote(listing) == quote;
  }

  Future<void> _act(String action, core.StardustListing listing) => _run((market) async {
    final bool done;
    try {
      done = switch (action) {
        'list' => await market.list(listing, _review),
        'buy' => await market.buy(listing, _review),
        'cancel' => await market.cancel(listing, _review),
        _ => throw const FormatException('Unknown action'),
      };
    } finally {
      if (market.pending && action != 'list') {
        _pending = action;
        if (_active && action == 'buy') _remember(false);
      }
    }
    if (_active && done) _finish(action);
  });

  void _remember(bool confirmed) {
    final app = AppState.maybeOf(context);
    if (_source != null && app != null) UsernameBook(app, _source.identity.id, _source.buyer).remember(widget.name, confirmed: confirmed);
  }

  void _finish(String action) {
    _pending = null;
    _complete = action;
    if (action == 'buy') {
      _remember(true);
      if (_source != null) Me.instance.askSouls();
    }
  }

  Future<void> _confirm() => _run((market) async {
    try {
      if (await market.confirm() && _active) _finish(_pending!);
    } finally {
      if (!market.pending) _pending = null;
    }
  });

  Widget _detail(Tokens t, String caption, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(caption, style: pageText(t, 12, color: t.color('app-ink-2'))),
        Text(
          value,
          textDirection: TextDirection.ltr,
          style: pageText(t, 14, mono: value.startsWith('0x')),
        ),
      ],
    ),
  );

  List<Widget> _terms(Tokens t, core.StardustListing listing, core.StardustSaleQuote quote) {
    final credit = BigInt.tryParse(_market!.pin.linkGasCredit);
    final until = DateTime.fromMillisecondsSinceEpoch(listing.deadline * 1000, isUtc: true).toIso8601String();
    return [
      _detail(t, 'Buyer pays'.t, _amount(quote.price)),
      _detail(t, 'Uplink fee (3%)'.t, _amount(quote.fee)),
      _detail(t, 'Seller receives'.t, _amount(quote.proceeds)),
      _detail(t, 'Seller'.t, listing.seller),
      _detail(t, 'Buyer'.t, listing.buyer == _public ? 'Anyone'.t : listing.buyer),
      _detail(t, 'Expires'.t, '${until.substring(0, 10)} ${until.substring(11, 19)} UTC'),
      if (credit != null) _detail(t, 'Buyer’s linking credit'.t, '${coinsWords(credit)} MON'),
    ];
  }

  List<Widget> _editor(Tokens t) => [
    Text('Set a price in Stardust'.t, style: pageText(t, 16, weight: 'semibold')),
    const SizedBox(height: 8),
    GlacierInput(
      key: const ValueKey('sale-price'),
      ariaLabel: 'Sale price in SDUST'.t,
      controller: _price,
      inputMode: TextInputType.number,
      readOnly: _busy,
      autoCorrect: false,
      spellCheck: false,
    ),
    const SizedBox(height: 8),
    Text('At least 5,000 SDUST. Uplink collects 3% when the name sells.'.t, style: pageText(t, 14, height: 1.4)),
    const SizedBox(height: 20),
    Text('Who can buy?'.t, style: pageText(t, 16, weight: 'semibold')),
    const SizedBox(height: 8),
    GlacierSegmentedControl(
      fullWidth: true,
      ariaLabel: 'Who can buy?'.t,
      value: _private ? 'private' : 'public',
      options: [
        GlacierSegmentedOption(value: 'public', label: Text('Anyone'.t)),
        GlacierSegmentedOption(value: 'private', label: Text('One wallet'.t)),
      ],
      onValueChange: (value) {
        if (!_busy) setState(() => _private = value == 'private');
      },
    ),
    if (_private) ...[
      const SizedBox(height: 10),
      GlacierInput(
        key: const ValueKey('sale-target'),
        ariaLabel: 'Buyer’s wallet'.t,
        placeholder: '0x…',
        controller: _target,
        autoCapitalize: TextCapitalization.none,
        readOnly: _busy,
        autoCorrect: false,
        spellCheck: false,
      ),
    ],
    const SizedBox(height: 20),
    Text('Listing duration'.t, style: pageText(t, 16, weight: 'semibold')),
    const SizedBox(height: 8),
    GlacierSegmentedControl(
      fullWidth: true,
      ariaLabel: 'Listing duration'.t,
      value: '$_days',
      options: [
        GlacierSegmentedOption(value: '1', label: Text('1 day'.t)),
        GlacierSegmentedOption(value: '7', label: Text('7 days'.t)),
        GlacierSegmentedOption(value: '30', label: Text('30 days'.t)),
      ],
      onValueChange: (value) {
        if (!_busy) setState(() => _days = int.parse(value));
      },
    ),
    const SizedBox(height: 24),
    UsernameButton(key: const ValueKey('sale-prepare'), label: 'Preview listing'.t, icon: Lucide.arrowRight, onPressed: _busy ? null : _prepare),
  ];

  List<Widget> _listing(Tokens t, core.StardustListing listing) {
    final quote = _market!.quote(listing);
    if (quote == null) {
      return [
        Text('This listing has expired or changed.'.t, style: pageText(t, 15)),
        UsernameButton(label: 'Refresh'.t, icon: Lucide.refreshCw, onPressed: _busy ? null : _refresh),
      ];
    }
    final seller = listing.seller == _market.wallet;
    final action = _draft != null
        ? 'list'
        : seller
        ? 'cancel'
        : 'buy';
    return [
      ..._terms(t, listing, quote),
      const SizedBox(height: 18),
      UsernameButton(
        key: ValueKey('sale-$action'),
        label: _draft != null
            ? 'Review listing'.t
            : seller
            ? 'Cancel listing'.t
            : 'Review purchase'.t,
        icon: seller ? Lucide.tag : Lucide.arrowRight,
        onPressed: _busy ? null : () => _act(action, listing),
      ),
      if (_draft != null)
        RowAction(
          onPress: () => setState(() => _draft = null),
          disabled: _busy,
          child: Text('Edit listing'.t, style: pageText(t, 14)),
        ),
    ];
  }

  List<Widget> _body(Tokens t) {
    if (!_active) return [Text('Choose your built-in wallet on Monad Mainnet.'.t, style: pageText(t, 15))];
    if (_pending != null) {
      return [
        Text('Waiting for confirmation…'.t, style: pageText(t, 15)),
        if (_market!.hash case final hash?) _detail(t, 'Transaction'.t, hash),
        UsernameButton(label: 'Check again'.t, icon: Lucide.refreshCw, onPressed: _busy ? null : _confirm),
      ];
    }
    if (_complete != null) {
      return [
        Text(switch (_complete) {
          'buy' => 'This username is now in your wallet. Link it to your account to use it.'.t,
          'list' => 'Your listing is active.'.t,
          _ => 'Your listing was cancelled.'.t,
        }, style: pageText(t, 15, height: 1.45)),
        const SizedBox(height: 18),
        if (_complete == 'buy')
          UsernameButton(
            label: 'Link to your account'.t,
            icon: Lucide.link,
            onPressed: () => push<void>(context, (_) => CollectibleNamesPage(initialName: widget.name)),
          ),
        UsernameButton(label: 'Done'.t, icon: Lucide.check, quiet: _complete == 'buy', onPressed: () => Navigator.of(context).pop()),
      ];
    }
    if (!_loaded) {
      return [if (!_busy) UsernameButton(label: 'Refresh'.t, icon: Lucide.refreshCw, onPressed: _refresh)];
    }
    if (widget.name.isEmpty) {
      return [
        if (_names.isEmpty)
          Text('No public listings yet.'.t, style: pageText(t, 15))
        else
          PaneSection(
            title: 'Public listings',
            children: [
              for (final name in _names)
                SettingRow(
                  label: '@$name',
                  icon: AppIcon(Lucide.tag, size: 20, color: t.usernameAccent, wash: false),
                  onPress: _busy
                      ? null
                      : () async {
                          await showStardustMarket(context, name: name, selling: false);
                          if (mounted) await _refresh();
                        },
                ),
            ],
          ),
        UsernameButton(label: 'Refresh'.t, quiet: true, icon: Lucide.refreshCw, onPressed: _busy ? null : _refresh),
      ];
    }
    if ((_draft ?? _offer) case final listing?) return _listing(t, listing);
    if (widget.selling) return _editor(t);
    return [
      Text('There’s no active listing for this wallet.'.t, style: pageText(t, 15)),
      UsernameButton(label: 'Refresh'.t, quiet: true, icon: Lucide.refreshCw, onPressed: _busy ? null : _refresh),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GhostPage(
      title: 'Stardust listings'.t,
      titleLeading: const AppIcon(Lucide.tag, size: 22),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (widget.name.isNotEmpty) ...[Text('@${widget.name}', style: bigText(t, 30, 640, t.usernameAccent, height: 1.25)), const SizedBox(height: 14)],
              if (_error != null || _busy) ...[
                Semantics(liveRegion: true, child: Text(_busy ? 'Checking…'.t : _error!, style: pageText(t, 14, height: 1.4))),
                const SizedBox(height: 12),
              ],
              ..._body(t),
            ],
          ),
        ),
      ),
    );
  }
}
