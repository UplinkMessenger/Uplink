/// A username backed on Monad, shown:
///
/// - [OwnNameOnMonadRow]: Settings › Profile's line of where this install's username stands on Monad, with Monad's
///   mark, and once it is there, the transaction that put it there on the explorer.
/// - [NameOnMonadPill]: on a profile, a pill with Monad's mark where the chain gives the username to that very account;
///   a press opens the claim's transaction on the explorer.
///
/// What the chain says is read straight from Monad's own server ([NameChain.proof]), so the relay can't make up a pill
/// (the contracts' audit, M2); the transaction it links
/// to is on the explorer for anyone to check without trusting Uplink.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../me/me.dart';
import '../../me/name_chain.dart';
import '../../sms.dart';
import '../dialup/bevel.dart' show isBevelChrome;
import '../shell/nav_bar.dart' show HoverTip;
import 'profile.dart' show chainWords;
import '../wallet/coin_icon.dart';

/// How a link is opened: the browser, unless a test says.
typedef OpenLink = Future<Object?> Function(String url);

/// [nameKey]'s record on Monad, read once as the widget comes and kept in [NameChain]'s own store.
mixin _ProofOf<W extends StatefulWidget> on State<W> {
  NameProof? proof;
  String _asked = '';

  void ask(String nameKey) {
    if (nameKey.isEmpty || NameChain.contract == null) {
      _asked = '';
      proof = null;
      return;
    }
    if (nameKey == _asked) return;
    _asked = nameKey;
    proof = NameChain.provenNow(nameKey);
    unawaited(NameChain.proof(nameKey).then((p) {
      if (mounted && _asked == nameKey) setState(() => proof = p);
    }, onError: (_) {
      if (mounted && _asked == nameKey) setState(() => proof = null);
    }));
  }
}

/// Settings › Profile's line of where this install's username stands on Monad ([Me.ownChain]), with Monad's mark; once
/// the name is there, a press opens the transaction that put it there on the explorer (the contract's page while
/// that is still being found).
class OwnNameOnMonadRow extends StatefulWidget {
  const OwnNameOnMonadRow({super.key, required this.state, required this.username, this.open});
  final String state;
  final String username;
  final OpenLink? open;

  @override
  State<OwnNameOnMonadRow> createState() => _OwnNameOnMonadRowState();
}

class _OwnNameOnMonadRowState extends State<OwnNameOnMonadRow> with _ProofOf {
  void _read() {
    ask(widget.state == 'on' ? Me.nameKeyOf(widget.username) : '');
  }

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(OwnNameOnMonadRow old) {
    super.didUpdateWidget(old);
    _read();
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.state == 'on';
    final page = on ? (proof?.page ?? NameChain.explorerPage()) : null;
    return SettingRow(
      key: const ValueKey('profile-name-chain'),
      icon: NetworkIcon(NameChain.chain, size: 20),
      iconWash: CoinColors.monad.withValues(alpha: 0.16),
      label: chainWords(widget.state),
      hint: page == null ? null : Text(proof?.tx != null ? 'See the transaction on {explorer}'.tf({'explorer': NameChain.chain.explorerName}) : 'See it on {explorer}'.tf({'explorer': NameChain.chain.explorerName})),
      onPress: page == null ? null : () => unawaited((widget.open ?? Sms.instance.openLink)(page)),
    );
  }
}

/// On a profile, where Monad gives [username] to this account ([id], the hub id; any holder where it is not known): a
/// pill with Monad's mark, "Verified on Monad", whose press opens the claim's transaction on the explorer. Nothing
/// where the name isn't there, the chain names someone else, or it couldn't be read.
class NameOnMonadPill extends StatefulWidget {
  const NameOnMonadPill({super.key, required this.username, this.id = '', this.open});
  final String username;
  final String id;
  final OpenLink? open;

  @override
  State<NameOnMonadPill> createState() => _NameOnMonadPillState();
}

class _NameOnMonadPillState extends State<NameOnMonadPill> with _ProofOf {
  void _read() {
    ask(Me.goodUsername(tidyHandle(widget.username)) ? Me.nameKeyOf(widget.username) : '');
  }

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(NameOnMonadPill old) {
    super.didUpdateWidget(old);
    _read();
  }

  @override
  Widget build(BuildContext context) {
    final p = proof;
    if (p == null || (widget.id.isNotEmpty && p.holder.id != widget.id)) return const SizedBox.shrink();
    final page = p.page;
    final t = context.tokens;
    final bevel = isBevelChrome(t);
    final explorer = NameChain.chain.explorerName;
    final name = '@${tidyHandle(widget.username)}';
    final tip = p.tx != null
        ? '{name} is held by this account on Monad. Open the transaction on {explorer}.'.tf({'name': name, 'explorer': explorer})
        : '{name} is held by this account on Monad. Open it on {explorer}.'.tf({'name': name, 'explorer': explorer});
    Widget pill(PressState? s) => Container(
          key: const ValueKey('profile-monad-pill'),
          padding: EdgeInsetsDirectional.fromSTEB(t.space(1) + 1, 3, t.space(2) + 2, 3),
          decoration: BoxDecoration(
            color: CoinColors.monad.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(bevel ? 0 : 999),
            border: Border.all(color: CoinColors.monad.withValues(alpha: 0.55), width: t.len('glacier-hairline')),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            NetworkIcon(NameChain.chain, size: 16),
            SizedBox(width: t.space(1) + 2),
            Text('Verified on Monad'.t, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink'))),
            if (page != null) ...[
              SizedBox(width: t.space(1)),
              AppIcon(Lucide.externalLink, size: 12, color: t.color('app-ink-3')),
            ],
          ]),
        );
    // The space over it comes with it: none is left where there is no pill.
    return Padding(
      padding: EdgeInsets.only(top: t.space(3)),
      child: page == null
          ? Semantics(label: '{name} is held by this account on Monad.'.tf({'name': name}), child: pill(null))
          : HoverTip(
              message: tip,
              below: true,
              child: GlacierPressable(
                onPressed: () => unawaited((widget.open ?? Sms.instance.openLink)(page)),
                semanticLabel: tip,
                builder: (context, s) => GlacierFocusRing(visible: s.focused, radius: 999, child: pill(s)),
              ),
            ),
    );
  }
}
