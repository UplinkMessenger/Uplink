import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../desktop/ui/qr.dart';
import '../../wallet/chains.dart';
import '../../wallet/username_chain.dart';
import '../common/common.dart' show copyWithFeedback;
import '../dialup/bevel.dart' show isBevelChrome;
import 'premium_mark.dart';
import '../common/username_spotlight.dart';
import '../wallet/coin_icon.dart' show NetworkIcon;

enum UsernameStage {
  name('Choose a name'),
  wallet('Choose a wallet'),
  mint('Mint your username'),
  link('Link your username'),
  display('Choose your display name');

  const UsernameStage(this.title);
  final String title;
}

/// Only progress is shown here. Moving forward requires a verified hold,
/// selected payer, confirmed mint or confirmed account link.
class UsernameProgress extends StatelessWidget {
  const UsernameProgress({super.key, required this.stage, this.name, this.expires, this.cancel, this.funding = false, this.extraStep});
  final bool funding;
  final UsernameStage? extraStep;
  final UsernameStage stage;
  final String? name;
  final int? expires;
  final VoidCallback? cancel;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final count = UsernameStage.values.length + (extraStep == null ? 0 : 1);
    final current = stage.index + (extraStep != null && stage.index >= extraStep!.index && !funding ? 1 : 0);
    // On the entry screen the 20 ticks belong to the typed name. Avoid
    // stacking two different progress bars directly above each other.
    if (stage == UsernameStage.name) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Row(children: [
          Expanded(child: Text('Step {current} of {count}'.tf({'current': '1', 'count': '$count'}),
              style: pageText(t, 13, weight: 'medium', color: t.color('app-ink-2')))),
          NetworkIcon(WalletChain.monad, size: 16),
          const SizedBox(width: 6),
          Text(WalletChain.monad.name, style: pageText(t, 13, weight: 'medium')),
        ]),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        UsernameStepBar(current: current, count: count, expires: expires),
        Text(funding ? 'Fund your wallet'.t : stage.title.t, style: pageText(t, t.fontSize('2xl'), weight: 'bold', height: 1.22)),
        if (name != null) ...[
          SizedBox(height: t.space(1)),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: t.space(2),
              runSpacing: t.space(2),
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        '@$name',
                        textDirection: TextDirection.ltr,
                        style: pageText(t, 18, weight: 'semibold', color: t.usernameAccent),
                      ),
                    ),
                    if (stage == UsernameStage.display) ...[SizedBox(width: t.space(1)), PremiumMark(size: 17, color: t.usernameAccent)],
                  ],
                ),
                if (cancel != null)
                  RowAction(
                    key: const ValueKey('reserve-action'),
                    onPress: cancel!,
                    child: Text('Cancel reservation'.t, style: pageText(t, 13, color: t.color('app-ink-2'))),
                  ),
              ],
            ),
          ),
        ],
        SizedBox(height: t.space(4)),
      ],
    );
  }
}

/// Shared by individual and batch registration. The index is zero based.
class UsernameStepBar extends StatelessWidget {
  const UsernameStepBar({super.key, required this.current, required this.count, this.expires});
  final int current, count;
  final int? expires;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final step = 'Step {current} of {count}'.tf({'current': '${current + 1}', 'count': '$count'});
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                step,
                style: pageText(t, 13, weight: 'semibold', color: t.color('app-ink-2')),
              ),
            ),
            if (expires case final end?) _HoldTime(end: end),
          ],
        ),
        SizedBox(height: t.space(2)),
        UsernameMeter(value: current + 1, count: count, color: t.usernameAccent),
        SizedBox(height: t.space(5)),
      ],
    );
  }
}

class _HoldTime extends StatefulWidget {
  const _HoldTime({required this.end});
  final int end;
  @override
  State<_HoldTime> createState() => _HoldTimeState();
}

class _HoldTimeState extends State<_HoldTime> {
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (widget.end <= DateTime.now().millisecondsSinceEpoch) timer.cancel();
      setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final left = ((widget.end - DateTime.now().millisecondsSinceEpoch + 999) ~/ 1000).clamp(0, 600);
    final time = '${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}';
    return Text('{time} left'.tf({'time': time}), style: pageText(t, 13, mono: true, color: t.color('app-ink')));
  }
}

/// Show which wallet is paying before requesting the account-bound approval.
class UsernameOrder extends StatelessWidget {
  const UsernameOrder({
    super.key,
    required this.address,
    required this.wallet,
    required this.binding,
    required this.review,
    this.change,
    this.feedback,
    this.linkGasCredit,
  });
  final String? linkGasCredit;
  final String address;
  final String wallet;
  final bool binding;
  final VoidCallback? review;
  final VoidCallback? change;
  final String? feedback;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PaneSection(
          children: [
            SettingRow(label: 'Network', value: Text('Monad Mainnet'.t)),
            SettingRow(
              label: wallet,
              hint: Text(address, textDirection: TextDirection.ltr, style: pageText(t, 12, mono: true)),
              value: change == null ? null : Text('Change'.t),
              onPress: change,
            ),
            if (!binding) SettingRow(label: 'Registration fee', value: Text(linkGasCredit != null ? '5,000 SDUST' : '1 MON')),
            SettingRow(label: 'Network fee', value: Text(linkGasCredit != null && !binding ? 'Paid by Uplink'.t : 'Shown before signing'.t)),
            if (linkGasCredit != null) SettingRow(label: 'Linking credit', value: Text('$linkGasCredit MON')),
          ],
        ),
        SizedBox(height: t.space(3)),
        Text(
          binding
              ? 'Linking makes your Uplink ID and wallet public together. Your original username will still work.'.t
              : linkGasCredit != null
              ? 'Uplink receives 5,000 SDUST only if your wallet receives the username. You’ll approve linking separately.'.t
              : 'You’ll review the maximum network fee next. Linking your new username is a separate transaction.'.t,
          style: pageText(t, 14, color: t.color('app-ink-2'), height: 1.45),
        ),
        if (feedback != null) ...[SizedBox(height: t.space(3)), Semantics(liveRegion: true, child: Text(feedback!, style: pageText(t, 14, height: 1.45)))],
        SizedBox(height: t.space(5)),
        UsernameButton(
          key: const ValueKey('mainnet-username-action'),
          label: binding ? 'Link username'.t : 'Review payment'.t,
          icon: binding ? Lucide.link : LucideMore.wallet,
          onPressed: review,
        ),
      ],
    );
  }
}

/// The public receive code contains only the confirmed payer address. A
/// WalletConnect pairing is private and has its own, separate screen.
class UsernameFunding extends StatelessWidget {
  const UsernameFunding({
    super.key,
    required this.address,
    required this.binding,
    required this.funds,
    required this.refresh,
    this.change,
    this.error,
    this.batchPrice,
  });

  final String address;
  final bool binding;
  final InsufficientUsernameFunds funds;
  final VoidCallback? refresh;
  final VoidCallback? change;
  final String? error;
  final BigInt? batchPrice;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final exact = funds.total != null;
    final missing = !exact && batchPrice != null ? (batchPrice! > funds.balance ? batchPrice! - funds.balance : BigInt.zero) : funds.missing;
    final need = exact || !binding ? '${coinsWords(missing)} MON' : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          batchPrice != null
              ? 'This batch costs {price} MON plus gas.'.tf({'price': coinsWords(batchPrice!)})
              : binding
              ? 'This wallet needs MON for the network fee.'.t
              : 'Minting costs 1 MON plus gas. Linking costs a second network fee.'.t,
          style: pageText(t, 15, height: 1.4),
        ),
        SizedBox(height: t.space(3)),
        PaneSection(
          footer: Text('Send MON to this address on Monad Mainnet, then refresh your balance. Never send funds directly to the username contract.'.t),
          children: [
            SettingRow(label: 'Network', value: Text('Monad Mainnet'.t)),
            SettingRow(label: 'Mainnet balance', value: Text('${coinsWords(funds.balance)} MON')),
            if (need != null && (exact || missing > BigInt.zero))
              SettingRow(label: exact ? 'Needed for this step'.t : 'Still needed, plus gas'.t, value: Text(need)),
            SettingRowBox(
              child: Center(
                child: QrView(
                  key: const ValueKey('username-funding-qr'),
                  data: address,
                  size: 172,
                  radius: isBevelChrome(t) ? 0 : 14,
                  label: 'Your mainnet address'.t,
                ),
              ),
            ),
            SettingRow(
              key: const ValueKey('username-funding-address'),
              label: 'Your mainnet address',
              value: const Tr('Copy'),
              hint: Text(address, textDirection: TextDirection.ltr, style: pageText(t, 12, mono: true)),
              onPress: () => copyWithFeedback(context, address, 'Address copied'.t),
            ),
          ],
        ),
        if (error != null) ...[SizedBox(height: t.space(2)), Semantics(liveRegion: true, child: Text(error!, style: pageText(t, 14)))],
        SizedBox(height: t.space(4)),
        UsernameButton(
          key: const ValueKey('username-funding-refresh'),
          label: refresh == null ? 'Checking…'.t : 'Refresh balance'.t,
          icon: Lucide.refreshCw,
          onPressed: refresh,
        ),
        if (!binding && change != null) ...[
          SizedBox(height: t.space(3)),
          PaneSection(
            children: [
              SettingRow(
                key: const ValueKey('username-funding-switch'),
                label: 'Pay with another wallet'.t,
                hint: Text('The wallet you choose in MetaMask or WalletConnect will own this username.'.t),
                onPress: change,
              ),
            ],
          ),
        ],
      ],
    );
  }
}
