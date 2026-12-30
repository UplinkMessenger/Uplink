import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../wallet/chains.dart';
import '../../wallet/username_chain.dart';
import '../../wallet/wallet.dart';
import 'username_approval_qr.dart';
import '../wallet/coin_icon.dart';
import '../common/common.dart';

/// A single exact operation. A token approval and the later mint are
/// different authorizations even when they happen within one checkout.
typedef UsernamePayment = ({
  String name,
  String wallet,
  String contract,
  String token,
  String amount,
  String network,
  BigInt units,
  BigInt gas,
  bool allowance,
  int expires,
});
typedef ApproveUsernamePayment = Future<bool> Function(UsernamePayment payment);

Future<bool> approveUsernamePayment(
  BuildContext context,
  UsernamePayment q, {
  bool binding = false,
  bool mainnet = false,
  bool accountBound = false,
  bool external = false,
  String? linkGasCredit,
  bool sponsoredAllowance = false,
}) async {
  final sponsored = linkGasCredit != null;
  if (sponsored && (!mainnet || binding || external || q.allowance ||
      q.token != 'SDUST' || q.units != UsernameChain.stardustUnits || q.gas != BigInt.zero)) {
    return false;
  }
  if (sponsoredAllowance && (!mainnet || binding || external || !q.allowance ||
      q.token != 'SDUST' || q.units != UsernameChain.stardustUnits || q.gas <= BigInt.zero)) {
    return false;
  }
  if (DateTime.now().millisecondsSinceEpoch >= q.expires) return false;
  final t = context.tokens;
  final price = '${q.amount} ${q.token}';
  final total = q.token == 'MON' ? '${coinsWords(q.gas + q.units)} MON' : price;
  var accepted = false;
  Widget row(String label, String value, {bool address = false}) => Padding(
    padding: EdgeInsets.only(bottom: t.space(2)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2'))),
        const SizedBox(height: 2),
        Text(
          value,
          textDirection: TextDirection.ltr,
          style: pageText(t, t.fontSize('sm'), mono: address),
        ),
      ],
    ),
  );
  await showChoices(
    context,
    title: binding
        ? 'Link @{name} to this account?'.tf({'name': q.name})
        : q.allowance
        ? 'Allow {amount} for @{name}?'.tf({'amount': price, 'name': q.name})
        : 'Mint @{name}?'.tf({'name': q.name}),
    header: Padding(
      padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(1)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (mainnet && (accountBound || binding))
            Text('This transaction makes your Uplink ID and wallet address public together.'.t, style: pageText(t, 13, height: 1.4)),
          if (external) Text('Check the name, amount and network fee in your wallet before signing.'.t, style: pageText(t, 13, height: 1.4)),
          row('Network'.t, q.network),
          row('From wallet'.t, q.wallet, address: true),
          row('Username contract'.t, q.contract, address: true),
          row(q.allowance ? 'Spending limit'.t : 'Registration fee'.t, price),
          if (sponsored) ...[
            row('Network fee'.t, 'Paid by Uplink'.t),
            row('Linking credit'.t, '$linkGasCredit MON'),
            Text('Uplink receives 5,000 SDUST only if your wallet receives the username. You’ll approve linking separately.'.t,
                style: pageText(t, 13, height: 1.4)),
          ] else
            row(mainnet ? 'Maximum network fee'.t : 'Network fee'.t, '${coinsWords(q.gas)} MON'),
          if (sponsoredAllowance)
            Text('Uplink adds any missing MON for this fee. Approval lets the contract use up to 5,000 SDUST and stays active until used or revoked.'.t,
                style: pageText(t, 13, height: 1.4)),
          if (q.token == 'MON') row('Total'.t, total),
        ],
      ),
    ),
    choices: [
      Choice(
        external
            ? 'Continue in wallet'.t
            : q.allowance
            ? 'Sign approval'.t
            : 'Sign and pay {amount}'.tf({'amount': total}),
        Lucide.penLine,
        () => accepted = true,
        hint: binding
            ? 'People can find your account by this username.'.t
            : q.allowance
            ? 'You’ll approve the mint separately.'.t
            : 'The username will belong to this wallet.'.t,
      ),
      Choice('Cancel'.t, Lucide.x, () {}),
    ],
  );
  return accepted && DateTime.now().millisecondsSinceEpoch < q.expires;
}

/// Choose the payer before the issuer assigns the hold to a wallet.
class UsernamePayer extends StatelessWidget {
  const UsernamePayer({
    super.key,
    required this.wallet,
    required this.allowed,
    required this.binding,
    this.selectStardust,
    this.stardust = false,
    this.useWallet,
  });
  final ValueChanged<bool>? selectStardust;
  final bool stardust;
  final VoidCallback? useWallet;
  final Wallet wallet;
  final bool Function() allowed;
  final bool binding;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: wallet,
    builder: (context, _) {
      final own = wallet.usingOwn;
      final choice = own && !binding ? selectStardust : null;
      void choose(bool local) {
        if (!allowed() || own == local) return;
        wallet.useOwn(local);
        useWallet?.call();
      }
      final address = own ? wallet.own?.address : wallet.addressOn(WalletChain.monad);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PaneSection(
            title: 'Monad Mainnet'.t,
            description: choice != null ? null : Text(
              binding
                  ? 'Use the wallet that owns this name. Linking only costs gas.'.t
                  : 'Minting costs 1 MON plus gas. Linking costs a second network fee. Choose the wallet that will own this name before reviewing.'.t,
            ),
            children: [
              if (wallet.own != null)
                SettingRow(
                  label: 'Your Uplink wallet',
                  icon: own ? const AppIcon(Lucide.check, size: 18) : null,
                  onPress: () => choose(true),
                ),
              if (wallet.session case final peer?)
                SettingRow(
                  label: peer.name,
                  icon: !own ? const AppIcon(Lucide.check, size: 18) : null,
                  onPress: () => choose(false),
                ),
              if (address == null) SettingRow(label: wallet.loaded ? 'Choose a wallet that supports Monad Mainnet'.t : 'Loading wallet…'.t),
            ],
          ),
          if (choice != null) ...[
            const SizedBox(height: 12),
            UsernameCurrency(stardust: stardust, select: (value) {
              if (allowed()) choice(value);
            }),
          ],
          if (address != null && !stardust) ...[const SizedBox(height: 12), MainnetFunds(key: ValueKey(address), address: address)],
          if (wallet.session == null && !binding && !stardust) ...[const SizedBox(height: 12), UsernameWalletConnect(wallet: wallet, allowed: allowed)],
        ],
      );
    },
  );
}

/// The payment method never switches automatically when an offer expires.
class UsernameCurrency extends StatelessWidget {
  const UsernameCurrency({super.key, required this.stardust, required this.select});
  final bool stardust;
  final ValueChanged<bool> select;

  @override
  Widget build(BuildContext context) => PaneSection(
    title: 'Pay with'.t,
    children: [
      SettingRow(
        key: const ValueKey('username-pay-mon'),
        icon: CoinIcon(WalletAsset.mon, size: 22),
        label: '1 MON plus gas'.t,
        control: Pick(checked: !stardust, label: '1 MON plus gas'.t, onPress: () => select(false)),
      ),
      SettingRow(
        key: const ValueKey('username-pay-stardust'),
        icon: CoinIcon(WalletAsset.stardust, size: 22),
        label: '5,000 SDUST',
        hint: Text('Uplink pays the network fee.'.t),
        control: Pick(checked: stardust, label: '5,000 SDUST', onPress: () => select(true)),
      ),
    ],
  );
}

/// The same address can have independent mainnet and testnet balances.
class MainnetFunds extends StatefulWidget {
  const MainnetFunds({super.key, required this.address, this.showAddress = true, this.read = UsernameChain.mainnetBalance});
  final bool showAddress;
  final String address;
  final Future<BigInt> Function(String) read;

  @override
  State<MainnetFunds> createState() => _MainnetFundsState();
}

class _MainnetFundsState extends State<MainnetFunds> {
  late Future<BigInt> _balance = widget.read(widget.address);

  @override
  void didUpdateWidget(MainnetFunds oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.address != widget.address) _balance = widget.read(widget.address);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<BigInt>(
    future: _balance,
    builder: (context, current) {
      final checking = current.connectionState != ConnectionState.done;
      return PaneSection(
        footer: Text('Fund only your own wallet on Monad Mainnet. Never send MON directly to the username contract.'.t),
        children: [
          if (widget.showAddress)
            SettingRow(
              key: const ValueKey('username-funding-address'),
              label: 'Your mainnet address',
              value: const Tr('Copy'),
              hint: Text(widget.address, textDirection: TextDirection.ltr, style: pageText(context.tokens, 12, mono: true)),
              onPress: () => copyWithFeedback(context, widget.address, 'Address copied'.t),
            ),
          SettingRow(
            key: const ValueKey('username-funding-balance'),
            label: 'Mainnet balance',
            value: Text(
              checking
                  ? 'Checking…'.t
                  : current.hasData
                  ? '${coinsWords(current.data!)} MON'
                  : 'Unavailable'.t,
            ),
            hint: Text('Refresh balance'.t),
            disabled: checking,
            onPress: () => setState(() {
              _balance = widget.read(widget.address);
            }),
          ),
        ],
      );
    },
  );
}
