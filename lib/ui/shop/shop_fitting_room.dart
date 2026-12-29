// The shop's fitting room: wear several things at once in a chat or profile, then see the total and buy them.
// Part of lib/ui/shop/shop_page.dart.
part of 'shop_page.dart';

Color _onAccent(Color color) => color.computeLuminance() > .18 ? const Color(0xff101117) : const Color(0xffffffff);

int _total(List<Cosmetic> items) => _page(selection: items).total;
String _exactCount(int n) => core.moneyGrouped(value: '$n', places: 0, most: 0);

class _Price extends StatelessWidget {
  const _Price(this.amount, {this.textKey, this.ink});
  final int amount;
  final Key? textKey;
  final Color? ink;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      label: '${_exactCount(amount)} ${'Stardust'.t}',
      excludeSemantics: true,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SoulFlame(size: 16),
            const SizedBox(width: 4),
            Text(
              _exactCount(amount),
              key: textKey,
              style: pageText(t, 13, weight: 'bold', color: ink ?? t.color('app-ink')),
            ),
          ],
        ),
      ),
    );
  }
}

/// Show what the initial price buys. The detail view still showcases the
/// fully upgraded piece and explains each additional level.
Cosmetics _preview(List<Cosmetic> items) => _lookOf(items, preview: true);
Cosmetics _lookOf(List<Cosmetic> items, {required bool preview, bool remove = false}) {
  final me = Me.instance;
  final text = core.shopLook(
    worn: jsonEncode(me.cosmetics.toJson()),
    choices: me.choicesText,
    held: me.held,
    items: [for (final c in items) c.shopId],
    preview: preview,
    remove: remove,
  );
  return text == null ? me.cosmetics : Cosmetics.fromJson(jsonDecode(text)) ?? me.cosmetics;
}

class _TryOn extends StatelessWidget {
  const _TryOn({required this.scene, required this.chat, required this.items});
  final String scene;
  final bool chat;
  final List<Cosmetic> items;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final me = Me.instance;
    final cx = _preview(items);
    final name = me.shownName.isEmpty ? 'You'.t : me.shownName;
    const white = Color(0xffffffff);
    Widget avatar(double size) => DressedFace(
      size: size,
      cosmetics: cx,
      face: ProfileFace(name: name, picture: me.pictureSharp, size: size),
    );
    Widget lettering(double size, Color ink) => NameEffectText(
      name,
      id: cx.name,
      style: pageText(t, size, weight: 'bold', color: ink),
    );
    Widget plate(double size) => NameTag(
      name,
      id: cx.nameplate,
      style: pageText(t, size, weight: 'bold'),
    );
    if (chat) {
      final accent = t.color('app-accent');
      Widget bubble(String text, bool mine) => Align(
        alignment: mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: mine ? accent : t.color('app-paper-3'),
              borderRadius: BorderRadiusDirectional.only(
                topStart: const Radius.circular(14),
                topEnd: const Radius.circular(14),
                bottomStart: Radius.circular(mine ? 14 : 3),
                bottomEnd: Radius.circular(mine ? 3 : 14),
              ),
            ),
            child: Text(text, style: pageText(t, 12, color: mine ? _onAccent(accent) : t.color('app-ink'))),
          ),
        ),
      );
      return Container(
        key: const ValueKey('shop-chat-preview'),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: t.color('app-paper'), borderRadius: BorderRadius.circular(13)),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Expanded(
              flex: 3,
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(padding: const EdgeInsets.all(12), child: avatar(41)),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [if (cx.nameplate.isNotEmpty) plate(14), if (cx.nameplate.isEmpty || cx.name.isNotEmpty) lettering(15, t.color('app-ink'))],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Flexible(flex: 2, child: bubble('How’s my new look?'.t, false)),
            const SizedBox(height: 5),
            Flexible(flex: 2, child: bubble('That suits you.'.t, true)),
          ],
        ),
      );
    }
    Widget card = ClipRRect(
      key: const ValueKey('shop-profile-preview'),
      borderRadius: BorderRadius.circular(13),
      child: Stack(
        fit: StackFit.expand,
        children: [
          CosmeticBanner(
            id: cx.banner,
            picture: me.banner,
            fallback: Image.asset('assets/art/shop-$scene.webp', fit: BoxFit.cover, alignment: const Alignment(.64, 0), excludeFromSemantics: true),
          ),
          const DecoratedBox(
            decoration: GradientBox(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x13090821), Color(0x36301d43), Color(0xe50b0923)],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(padding: const EdgeInsets.all(21), child: avatar(72)),
                    if (cx.nameplate.isNotEmpty) plate(17),
                    if (cx.nameplate.isEmpty || cx.name.isNotEmpty) lettering(18, white),
                    if (me.publicUsername case final handle?) ...[
                      const SizedBox(height: 5),
                      Text(handle.startsWith('@') ? handle : '@$handle', style: pageText(t, 12, color: white)),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (cx.effect.isNotEmpty) IgnorePointer(child: ProfileEffectLayer(id: cx.effect)),
        ],
      ),
    );
    if (cx.frame.isEmpty) return card;
    return Center(
      child: FittedBox(
        fit: BoxFit.contain,
        child: Padding(
          padding: CardFrame.reachOf(cx.frame, 166),
          child: CardFrame(
            id: cx.frame,
            child: SizedBox(width: 166, height: 218, child: card),
          ),
        ),
      ),
    );
  }
}

class _FittingRoom extends StatelessWidget {
  const _FittingRoom({
    required this.scene,
    required this.items,
    required this.chat,
    required this.compact,
    required this.busy,
    required this.onMode,
    required this.onRemove,
    required this.onShuffle,
    required this.onReview,
  });
  final String scene;
  final List<Cosmetic> items;
  final bool chat, compact, busy;
  final ValueChanged<bool> onMode;
  final ValueChanged<Cosmetic> onRemove;
  final VoidCallback onShuffle, onReview;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final page = _page(selection: items);
    final amount = page.total;
    final enabled = !busy && page.action != core.ShopAction.preview;
    final accent = enabled ? t.color('app-accent') : t.color('app-paper-3');
    final ink = enabled ? _onAccent(accent) : t.color('app-ink-2');
    final action = switch (page.action) {
      core.ShopAction.putOn => 'Put on'.t,
      core.ShopAction.takeOff => 'Take off'.t,
      core.ShopAction.review => 'Review'.t,
      core.ShopAction.preview => 'Preview only'.t,
    };
    final preview = _TryOn(scene: scene, chat: chat, items: items);
    Widget mode(bool chatMode, String label) {
      final active = chat == chatMode;
      return GlacierPressable(
        key: ValueKey(chatMode ? 'shop-mode-chat' : 'shop-mode-profile'),
        onPressed: () => onMode(chatMode),
        semanticLabel: label,
        builder: (context, state) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(9), color: active ? t.color('app-paper') : null),
          child: Text(
            label,
            maxLines: 1,
            style: pageText(t, 12, weight: 'semibold', color: t.color(active ? 'app-ink' : 'app-ink-2')),
          ),
        ),
      );
    }

    final order = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'Select items to preview them together.'.t,
              textAlign: TextAlign.center,
              style: pageText(t, 13, color: t.color('app-ink-2'), height: 1.35),
            ),
          )
        else
          for (final c in items) _OrderLine(piece: c, compact: compact, remove: () => onRemove(c)),
        const SizedBox(height: 10),
        if (items.isNotEmpty)
          GlacierPressable(
            key: const ValueKey('shop-review'),
            onPressed: enabled ? onReview : null,
            semanticLabel: amount > 0 ? '$action ${_exactCount(amount)} ${'Stardust'.t}' : action,
            builder: (context, state) => Container(
              height: 42,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(13)),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      action,
                      style: pageText(t, 14, weight: 'bold', color: ink),
                    ),
                    if (amount > 0) ...[
                      Container(height: 16, width: 1, margin: const EdgeInsets.symmetric(horizontal: 9), color: ink.withValues(alpha: .45)),
                      _Price(amount, ink: ink, textKey: const ValueKey('shop-total')),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
    return Container(
      key: const ValueKey('shop-fitting-room'),
      padding: EdgeInsets.all(compact ? 10 : 14),
      decoration: BoxDecoration(
        color: t.color('app-paper-2'),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: t.color('app-rule')),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                flex: 4,
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        'Fitting room'.t,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: pageText(t, 16, weight: 'bold', color: t.color('app-ink')),
                      ),
                    ),
                    _ShopButton(key: const ValueKey('shop-shuffle'), label: 'Shuffle look'.t, icon: Lucide.refreshCw, compact: true, onTap: onShuffle),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Flexible(
                flex: 3,
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), color: t.color('app-paper-3')),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [mode(false, 'Profile'.t), mode(true, 'Chat'.t)]),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (compact)
            Row(
              children: [
                Expanded(child: SizedBox(height: 164, child: preview)),
                const SizedBox(width: 11),
                Expanded(child: order),
              ],
            )
          else ...[
            SizedBox(height: 196, child: preview),
            const SizedBox(height: 6),
            order,
          ],
        ],
      ),
    );
  }
}

class _OrderLine extends StatelessWidget {
  const _OrderLine({required this.piece, this.compact = false, this.remove});
  final Cosmetic piece;
  final bool compact;
  final VoidCallback? remove;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = piece;
    final mine = _stateOf(c).mine;
    final price = mine ? Text('Owned'.t, style: pageText(t, 12, color: t.color('app-ink-2'))) : _Price(c.price!);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  compact ? _itemName(c) : c.label,
                  maxLines: compact ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: pageText(t, 13, weight: 'bold', color: t.color('app-ink')),
                ),
                const SizedBox(height: 1),
                if (!compact)
                  Text(
                    c.kind.label.t,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: pageText(t, 12, color: t.color('app-ink-2')),
                  )
                else
                  price,
              ],
            ),
          ),
          if (!compact) price,
          if (remove != null)
            IconTap(key: ValueKey('shop-remove-${_keyOf(c)}'), label: '${'Remove'.t} ${_itemName(c)}', icon: Lucide.x, size: 15, onPressed: remove!, box: 35),
        ],
      ),
    );
  }
}

class _OrderSummary extends StatelessWidget {
  const _OrderSummary({required this.items});
  final List<Cosmetic> items;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final page = _page(selection: items);
    final total = page.total;
    final order = core.shopOrder(total: total, count: page.owed.length, balance: Me.instance.souls);
    final left = order.left;
    // Bought one at a time: with several, no press pays the sum, so only what is missing for all of them is said.
    final several = order.several;
    return Padding(
      key: const ValueKey('shop-order'),
      padding: const EdgeInsets.all(10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Review purchase'.t,
            style: pageText(t, 18, weight: 'bold', color: t.color('app-ink')),
          ),
          const SizedBox(height: 8),
          for (final c in items) _OrderLine(piece: c),
          const SizedBox(height: 8),
          if (!several) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Total'.t,
                    style: pageText(t, 14, weight: 'bold', color: t.color('app-ink')),
                  ),
                ),
                _Price(total),
              ],
            ),
            const SizedBox(height: 6),
          ],
          if (!several || left < 0)
            Row(
              children: [
                Expanded(
                  child: Text(left < 0 ? 'Still needed'.t : 'Balance after purchase'.t, style: pageText(t, 13, color: t.color('app-ink-2'))),
                ),
                _Price(left.abs(), textKey: const ValueKey('shop-remaining')),
              ],
            ),
          if (several)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Each item is purchased separately.'.t, style: pageText(t, 13, color: t.color('app-ink-2'))),
            ),
        ],
      ),
    );
  }
}

class _BackToLook extends StatelessWidget {
  const _BackToLook({required this.items, required this.onTap});
  final List<Cosmetic> items;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final total = _total(items);
    return Center(
      child: GlacierPressable(
        key: const ValueKey('shop-return'),
        onPressed: onTap,
        semanticLabel: 'Fitting room'.t,
        builder: (context, state) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 13),
          decoration: BoxDecoration(
            color: t.color(state.pressed ? 'app-ink-2' : 'app-ink'),
            borderRadius: BorderRadius.circular(32),
            boxShadow: const [BoxShadow(color: Color(0x42000000), blurRadius: 14)],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(Lucide.arrowUp, size: 16, color: t.color('app-paper')),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  'Fitting room'.t,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: pageText(t, 14, weight: 'bold', color: t.color('app-paper')),
                ),
              ),
              if (total > 0) ...[const SizedBox(width: 11), _Price(total, ink: t.color('app-paper'))],
            ],
          ),
        ),
      ),
    );
  }
}
