/// Moving Stardust between Uplink and the built-in wallet. Stardust is the app's first (docs/payments/stardust-token.md): it
/// crosses to the chain only when it is withdrawn, as
/// a voucher the relay signs and the wallet claims on the bridge, and comes back when the wallet sends tokens to the
/// app with a one-time code. The core does both; the wallet's every transaction is shown on the approval sheet first
/// (lib/ui/wallet/own_approve.dart).
///
/// Withdrawing asks the most of the person: the wallet linked a week before, an account and a phone number a month
/// old. The page says which is missing, in the relay's words, rather than hiding the way.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show FilteringTextInputFormatter, TextInputType;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../common/boned.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../me/me.dart' show Me;
import '../../stardust/stardust_v2.dart';
import '../../wallet/chains.dart';
import '../../wallet/own_wallet.dart' show OwnSendQuote;
import '../../wallet/wallet.dart';
import '../common/common.dart';
import '../network/network.dart' show dayWords;
import 'own_approve.dart';
import 'stardust_links.dart';

/// The page: [deposit] for tokens into the app, otherwise withdrawing Stardust to the wallet.
class StardustMoveScreen extends StatefulWidget {
  const StardustMoveScreen({super.key, required this.deposit, this.stardust, this.open});
  final bool deposit;

  /// Opens a page of the chain's explorer; the browser unless a test says.
  final OpenUrl? open;

  /// For a test; the app's own otherwise.
  final StardustV2? stardust;

  @override
  State<StardustMoveScreen> createState() => _StardustMoveScreenState();
}

class _StardustMoveScreenState extends State<StardustMoveScreen> {
  late final StardustV2 _stardust = widget.stardust ?? StardustV2.instance;
  Wallet get wallet => _stardust.wallet;
  final _amount = TextEditingController();

  BigInt? _tokens;
  String? _problem;
  String? _readProblem;
  String? _done;

  /// The last transaction sent from here (a claim or a deposit), for its page on the explorer.
  String? _tx;
  bool _busy = false;
  bool _read = false;

  String get _address => wallet.own!.address;
  core.StandingSeen? get _standing => _stardust.standing;
  final _asset = WalletAsset.stardust;

  @override
  void initState() {
    super.initState();
    // What was said of the last thing done goes once another amount is typed.
    _amount.addListener(() => setState(() => _done = _problem = null));
    if (Me.instance.chain == null && wallet.own != null) unawaited(_readAll());
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _readAll() async {
    String? problem;
    // The account's standing and the wallet's coins are asked for at once.
    final held = wallet.balance(_asset.chain, asset: _asset);
    try {
      await _stardust.readStanding();
    } on StardustSpendError catch (e) {
      problem = stardustMoveWords(e.code);
    }
    final tokens = await held;
    if (!mounted) return;
    setState(() {
      _tokens = tokens;
      // Refreshing balances must not erase the result of a transfer.
      _readProblem = problem;
      _read = true;
    });
  }

  int? get _n => core.panelAmount(_amount.text, true);

  Future<void> _run(Future<String?> Function() job) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _problem = null;
      _readProblem = null;
      _done = null;
    });
    try {
      final done = await job();
      if (mounted) setState(() => _done = done);
    } on StardustSpendError catch (e) {
      if (mounted) setState(() => _problem = stardustMoveWords(e.code));
    } on WalletError catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      // A withdrawal changes the available amount and can create a pending
      // claim. Don't enable another transfer against the old standing.
      try {
        if (mounted && wallet.own != null) await _readAll();
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Future<void> _link() => _run(() async {
    final (:ready, moved: _) = await _stardust.link();
    return core.stardustPending(ready, DateTime.now().millisecondsSinceEpoch) ? 'Linked. Stardust can be withdrawn to it from {date}.'.tf({'date': dayWords(ready)}) : 'Linked.'.t;
  });

  /// Sends one transaction, keeps it for its page on the explorer, and gives what to say of it.
  Future<void> _move(Future<String> Function() send, String Function(String hash) words) => _run(() async {
    final hash = await send();
    if (mounted) setState(() => _tx = hash);
    return words(hash);
  });

  Future<bool> _approve(OwnSendQuote quote) => approveOwnSend(context, quote);
  String _claimed(String hash) => 'Claimed. It reaches your wallet in a few seconds ({hash}).'.tf({'hash': '${hash.substring(0, 10)}…'});
  Future<void> _claim(core.VoucherSeen voucher) => _move(() => _stardust.claim(voucher, _approve), _claimed);
  Future<void> _withdraw() => _move(() => _stardust.withdraw(_n!, _approve), _claimed);
  Future<void> _deposit() => _move(() => _stardust.deposit(_n!, _approve), (_) => 'Sent. Your Stardust in Uplink goes up once Monad has made it final, in a minute or so.'.t);

  String? _why() => switch (core.stardustMoveProblem(count: _n ?? 0, deposit: widget.deposit, linked: _stardust.linkedHere, free: _standing?.free, tokens: _tokens?.toString())) {
    core.SpendProblem.amount => 'Say how many, in whole Stardust.'.t,
    core.SpendProblem.link => 'Link your Uplink wallet first.'.t,
    core.SpendProblem.tooMuch when widget.deposit => 'Your wallet holds {n} Stardust.'.tf({'n': coinsAbout(_tokens!, most: 0)}),
    core.SpendProblem.tooMuch => '{n} of your Stardust can be withdrawn now.'.tf({'n': '${_standing?.free}'}),
    _ => null,
  };

  List<Widget> _body(Tokens t) {
    final gap = SizedBox(height: t.space(5));
    final deposit = widget.deposit;
    final style = pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink-2'));
    final s = _standing;
    final vouchers = s?.open ?? const <core.VoucherSeen>[];
    final valid = core.panelVouchers([for (final v in vouchers) v.until], DateTime.now().millisecondsSinceEpoch);
    final open = [for (final i in valid) vouchers[i]];
    final actions = core.stardustClaims(deposit: deposit, standing: s != null, linked: _stardust.linkedHere, vouchers: open.isNotEmpty);
    final why = _why();
    final n = _n;
    return [
      PaneSection(
        title: deposit ? 'Deposit Stardust into Uplink' : 'Withdraw Stardust to your wallet',
        description: Text(
          deposit
              ? 'Stardust in your Uplink wallet goes back into the app, where it can be spent. The tokens are burned on {network}, and your Stardust here goes up by as many.'.tf({
                  'network': _asset.chain.name,
                })
              : 'Stardust leaves the app as tokens in your Uplink wallet, on {network}. You approve a claim, which costs a little MON.'.tf({'network': _asset.chain.name}),
        ),
        children: [
          SettingRow(
            key: const ValueKey('stardust-move-in-app'),
            icon: const StardustIcon(),
            label: 'Free to withdraw',
            hint: const Tr('Gifts stay in the app, and earnings wait 30 days.'),
            value: s == null && !_read ? BonedText('1,250', label: null, style: style) : Text(s == null ? '—' : '${s.free}', style: style),
          ),
          SettingRow(
            key: const ValueKey('stardust-move-in-wallet'),
            icon: AppIcon(LucideMore.wallet, size: 18),
            label: 'In your Uplink wallet',
            value: _tokens == null && !_read ? BonedText('1,250', label: null, style: style) : Text(_tokens == null ? '—' : coinsWords(_tokens!), style: style),
          ),
        ],
      ),
      if (actions.link && s != null) ...[
        gap,
        PaneSection(
          children: [
            SettingRow(
              key: const ValueKey('stardust-move-link'),
              icon: AppIcon(Lucide.link, size: 18),
              label: 'Link your Uplink wallet',
              hint: Text(
                s.wallet == null
                    ? 'Stardust is only withdrawn to the wallet linked to your account. A wallet can be withdrawn to a week after it is linked.'.t
                    : 'Another wallet is linked now. Linking this one starts the week again.'.t,
              ),
              disabled: _busy,
              onPress: _busy ? null : _link,
            ),
          ],
        ),
      ],
      if (actions.claims) ...[
        gap,
        PaneSection(
          title: 'Waiting to be claimed',
          children: [
            for (final v in open)
              SettingRow(
                key: ValueKey('stardust-move-claim-${v.id}'),
                icon: AppIcon(Lucide.arrowDownToLine, size: 18),
                label: 'Claim {n} Stardust'.tf({'n': '${v.count}'}),
                hint: Text('Not claimed by {date}, it comes back to the app.'.tf({'date': dayWords(v.until * 1000)})),
                disabled: _busy,
                onPress: _busy ? null : () => unawaited(_claim(v)),
              ),
          ],
        ),
      ],
      gap,
      PaneSection(
        title: 'How much Stardust',
        children: [
          SettingRowBox(
            child: GlacierInput(
              key: const ValueKey('stardust-move-amount'),
              controller: _amount,
              placeholder: '1000',
              ariaLabel: 'How much Stardust',
              inputMode: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              maxLength: 9,
              disabled: _busy,
            ),
          ),
        ],
      ),
      gap,
      PaneSection(
        children: [
          SettingRow(
            key: const ValueKey('stardust-move-go'),
            icon: AppIcon(deposit ? Lucide.arrowUpToLine : Lucide.arrowDownToLine, size: 18),
            label: _busy ? 'Working…'.t : (deposit ? (n == null ? 'Deposit'.t : 'Deposit {n} Stardust'.tf({'n': '$n'})) : (n == null ? 'Withdraw'.t : 'Withdraw {n} Stardust'.tf({'n': '$n'}))),
            hint: Text(_problem ?? _done ?? _readProblem ?? why ?? 'You see the network\'s fee and approve it before anything is sent.'.t, key: const ValueKey('stardust-move-hint')),
            disabled: why != null || _busy,
            onPress: why == null && !_busy ? (deposit ? _deposit : _withdraw) : null,
          ),
        ],
      ),
      gap,
      StardustChainLinks(address: _address, tx: _tx, open: widget.open),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GhostPage(
      title: widget.deposit ? 'Deposit Stardust'.t : 'Withdraw Stardust'.t,
      body: SettingsPaneScope(
        finder: SettingsFinder(),
        child: LayoutBuilder(
          builder: (context, box) {
            final side = math.max(t.space(4), (box.maxWidth - 640) / 2);
            return ListView(
              padding: EdgeInsetsDirectional.fromSTEB(side, t.space(3), side, t.space(8) + MediaQuery.paddingOf(context).bottom),
              children: [
                // Stardust v2: the chain is the only ledger, and Stardust is in the wallet already. Nothing to move.
                if (Me.instance.chain != null)
                  PaneSection(children: [SettingRow(key: const ValueKey('stardust-move-chain-only'), icon: AppIcon(LucideMore.wallet, size: 18), label: 'Your Stardust is in your wallet already.')])
                else if (wallet.own == null)
                  const SizedBox.shrink()
                else
                  ..._body(t),
              ],
            );
          },
        ),
      ),
    );
  }
}
