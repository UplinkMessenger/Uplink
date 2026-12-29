import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../wallet/chains.dart';
import '../common/common.dart';

/// A single exact operation. A token approval and the later mint are
/// different authorizations even when they happen within one checkout.
typedef UsernamePayment = ({
  String name, String wallet, String contract, String token, String amount,
  String network, BigInt units, BigInt gas, bool allowance, int expires,
});
typedef ApproveUsernamePayment = Future<bool> Function(UsernamePayment payment);

Future<bool> approveUsernamePayment(BuildContext context, UsernamePayment q, {bool binding = false, bool mainnet = false, bool accountBound = false}) async {
  if (DateTime.now().millisecondsSinceEpoch >= q.expires) return false;
  final t = context.tokens;
  final price = '${q.amount} ${q.token}';
  final total = q.token == 'MON' ? '${coinsWords(q.gas + q.units)} MON' : price;
  var accepted = false;
  Widget row(String label, String value, {bool address = false}) => Padding(
    padding: EdgeInsets.only(bottom: t.space(2)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2'))),
      const SizedBox(height: 2),
      Text(value, textDirection: TextDirection.ltr, style: pageText(t, t.fontSize('sm'), mono: address)),
    ]),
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
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (mainnet && (accountBound || binding))
          Text('This transaction makes your Uplink ID and wallet address public together.'.t, style: pageText(t, 13, height: 1.4)),
        row('Network'.t, q.network),
        row('From wallet'.t, q.wallet, address: true),
        row('Username contract'.t, q.contract, address: true),
        row(q.allowance ? 'Spending limit'.t : 'Registration fee'.t, price),
        row(mainnet ? 'Maximum network fee'.t : 'Network fee'.t, '${coinsWords(q.gas)} MON'),
        if (q.token == 'MON')
          row('Total'.t, total),
      ]),
    ),
    choices: [
      Choice(q.allowance ? 'Sign approval'.t : 'Sign and pay {amount}'.tf({'amount': total}), Lucide.penLine, () => accepted = true,
        hint: binding ? 'People can find your account by this username.'.t : q.allowance ? 'You’ll approve the mint separately.'.t : 'The username will belong to this wallet.'.t),
      Choice('Cancel'.t, Lucide.x, () {}),
    ],
  );
  return accepted && DateTime.now().millisecondsSinceEpoch < q.expires;
}
