part of 'shop_page.dart';

// Sets are shortcuts into the catalog, never products of their own.
typedef _Collection = ({String label, String scene, List<String> ids});
const _collections = <_Collection>[
  (label: 'Orbit', scene: 'orbit', ids: ['d:orbit', 'np:orbit']),
  (label: 'Sakura', scene: 'sakura', ids: ['d:lotus', 'ne:sakura']),
  (label: 'Aurora', scene: 'aurora', ids: ['d:aurora-ring', 'pe:aurora']),
  (label: 'Crystal Valley', scene: 'crystal-valley', ids: ['d:crystal-valley', 'np:crystal-valley', 'fr:crystal-valley']),
];

List<Cosmetic> _sold() {
  final held = Me.instance.held;
  return [
    for (final c in CosmeticCatalog.forSale)
      if (c.pack == null || c.pack!.heldBy(held)) c,
  ];
}

bool _canBuy(Cosmetic c) => !StoreBuild.on && StardustHere.spends && !c.openTo(Me.instance.held) && _sold().contains(c);

class _ShopBrowser extends StatefulWidget {
  const _ShopBrowser({super.key, required this.wideBar});
  final bool wideBar;
  @override
  State<_ShopBrowser> createState() => _ShopBrowserState();
}

class _ShopBrowserState extends State<_ShopBrowser> {
  // The phone scrolls the whole page, the desktop only its grid. During a
  // resize Flutter attaches the new view before disposing the old one.
  final _pageScroll = ScrollController(keepScrollOffset: false);
  final _gridScroll = ScrollController(keepScrollOffset: false);
  final _random = math.Random();
  final _look = <CosmeticKind, Cosmetic>{};
  _Filter _filter = _Filter.all;
  int _slide = 0;
  bool _sorted = false;
  bool _chat = false;
  bool _busy = false;
  _Collection? _set;
  ({Map<CosmeticKind, Cosmetic> look, _Filter filter, bool sorted, bool chat})? _previous;
  late final _savedKey = 'shop_saved_${Me.instance.username ?? ''}';

  @override
  void dispose() {
    _pageScroll.dispose();
    _gridScroll.dispose();
    super.dispose();
  }

  void _top() {
    if (_pageScroll.hasClients) _pageScroll.jumpTo(0);
    if (_gridScroll.hasClients) _gridScroll.jumpTo(0);
  }

  void _browse(_Filter filter) {
    setState(() {
      _set = null;
      _previous = null;
      _filter = filter;
    });
    _top();
  }

  void _trySet(_Collection set, List<Cosmetic> sold) {
    setState(() {
      if (_set == set) {
        final prior = _previous!;
        _look
          ..clear()
          ..addAll(prior.look);
        _filter = prior.filter;
        _sorted = prior.sorted;
        _chat = prior.chat;
        _previous = null;
        _set = null;
      } else {
        _previous ??= (look: Map.of(_look), filter: _filter, sorted: _sorted, chat: _chat);
        _set = set;
        _filter = _Filter.all;
        _sorted = false;
        _look.clear();
        for (final c in sold.where((c) => set.ids.contains(c.shopId))) {
          _look[c.kind] = c;
        }
        if (_look.containsKey(CosmeticKind.effect)) _chat = false;
      }
    });
    _top();
  }

  void _shuffle(List<Cosmetic> sold) {
    setState(() {
      _set = null;
      _previous = null;
      final kinds = _look.isEmpty ? [CosmeticKind.decoration, CosmeticKind.nameplate] : _look.keys.toList();
      for (final kind in kinds) {
        final pool = sold.where((c) => c.kind == kind && c != _look[kind]).toList();
        if (pool.isNotEmpty) _look[kind] = pool[_random.nextInt(pool.length)];
      }
    });
  }

  void _try(Cosmetic c) {
    setState(() {
      if (_look[c.kind] == c) {
        _look.remove(c.kind);
      } else {
        _look[c.kind] = c;
        if (c.kind == CosmeticKind.effect || c.kind == CosmeticKind.frame) _chat = false;
      }
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !mounted) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _quick(Cosmetic c) {
    final s = _stateOf(c);
    if (_busy || s.label.isEmpty) return;
    if (!s.mine) {
      _run(() => _buy(context, c));
    } else if (!s.worn) {
      wear(Me.instance.cosmetics.withKind(c.kind, Me.instance.wornIdOf(c)));
    } else if (s.next != null) {
      _run(() => levelUp(context, c));
    }
  }

  Future<void> _review(List<Cosmetic> items) async {
    final me = Me.instance;
    final owed = items.where((c) => !c.openTo(me.held)).toList();
    if (items.isEmpty || !items.every(_sold().contains)) return;
    if (owed.isEmpty) {
      final remove = items.every((c) => c.isWorn(me.cosmetics.of(c.kind)));
      var look = me.cosmetics;
      for (final c in items) {
        look = look.withKind(c.kind, remove ? '' : me.wornIdOf(c));
      }
      wear(look);
      if (remove) setState(() => _look.clear());
      return;
    }
    if (!owed.every(_canBuy)) return;
    // One spend authorizes exactly one shopId. Confirm each explicitly.
    Cosmetic? chosen;
    await showChoices(
      context,
      header: _OrderSummary(items: items),
      choices: [
        for (final c in owed)
          Choice(
            'Buy {name}'.tf({'name': _itemName(c)}),
            Lucide.sparkles,
            () => chosen = c,
            hint: '${soulsCount(c.price!)} ${'Stardust'.t}',
            mark: const SoulFlame(size: 19),
          ),
        Choice('Not now'.t, Lucide.x, () {}),
      ],
    );
    if (mounted && chosen != null && _canBuy(chosen!)) await _buy(context, chosen!, ask: false);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.of(context);
    final me = Me.instance;
    final saved = app.choice(_savedKey, '').split(',').where((s) => s.isNotEmpty).toSet();
    final sold = _sold();
    final sets = _collections.where((set) => set.ids.every((id) => sold.any((c) => c.shopId == id))).toList();
    final featured = sets.isEmpty ? null : sets[_slide % sets.length];
    if (!sets.contains(_set)) {
      _set = null;
      _previous = null;
    }
    _look.removeWhere((_, c) => !sold.contains(c));
    final selection = _look.values.toList();
    final kind = switch (_filter) {
      _Filter.names => CosmeticKind.name,
      _Filter.decorations => CosmeticKind.decoration,
      _Filter.effects => CosmeticKind.effect,
      _Filter.nameplates => CosmeticKind.nameplate,
      _Filter.frames => CosmeticKind.frame,
      _ => null,
    };
    final items = sold.where((c) {
      if (_set != null) return _set!.ids.contains(c.shopId);
      if (_filter == _Filter.saved) return saved.contains(c.shopId);
      if (_filter == _Filter.yours) return c.openTo(me.held);
      return kind == null || c.kind == kind;
    }).toList();
    if (_sorted) {
      items.sort((a, b) => a.price == b.price ? a.label.compareTo(b.label) : a.price!.compareTo(b.price!));
    } else if ((_filter == _Filter.all || _filter == _Filter.decorations) && _set == null) {
      const lead = ['d:orbit', 'd:lotus', 'ne:prism', 'd:saturn', 'd:aurora-ring', 'np:galaxy'];
      final byId = {for (final c in items) c.shopId: c};
      items.removeWhere((c) => lead.contains(c.shopId));
      items.insertAll(0, [for (final id in lead) ?byId[id]]);
    }
    final scene = _set?.scene ?? featured?.scene ?? 'orbit';
    final balance = soulsCount(me.souls);
    final t = context.tokens;
    final wideBar = widget.wideBar;
    Widget shortcut(_Filter f, LucideIcon icon, String label) => _ShopButton(
      key: ValueKey('shop-filter-${f.name}'),
      icon: icon,
      label: label,
      compact: !wideBar,
      active: _filter == f,
      onTap: () => _browse(_filter == f ? _Filter.all : f),
    );
    return GhostPage(
      title: 'Shop'.t,
      rule: true,
      titleWidget: LayoutBuilder(
        builder: (context, box) => Row(
          children: [
            if (box.maxWidth >= 92) ...[const SoulFlame(size: 23), const SizedBox(width: 8)],
            Expanded(
              child: Text(
                box.maxWidth < 185 ? 'Shop'.t : 'Stardust Shop'.t,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: pageText(t, box.maxWidth < 185 ? 17 : 21, weight: 'bold', color: t.color('app-ink')),
              ),
            ),
          ],
        ),
      ),
      actions: [
        shortcut(_Filter.saved, heartIcon, 'Saved'.t),
        shortcut(_Filter.yours, LucideMore.package, 'Owned'.t),
        const SizedBox(width: 5),
        GlacierPressable(
          key: const ValueKey('shop-stardust'),
          semanticLabel: '$balance ${'Stardust'.t}',
          onPressed: () => showSouls(context),
          builder: (context, state) => Container(
            height: 36,
            constraints: BoxConstraints(maxWidth: wideBar ? 154 : 97),
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: BoxDecoration(color: t.isDark ? const Color(0xff392f20) : const Color(0xffffefcc), borderRadius: BorderRadius.circular(24)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Leaving(id: Places.purse, child: SoulFlame(size: 18, twinkleOn: me.souls)),
                const SizedBox(width: 5),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: RollText(
                      balance,
                      value: me.souls,
                      style: pageText(t, 14, weight: 'bold', color: t.isDark ? const Color(0xffffdf91) : const Color(0xff734611)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
      body: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 760 && box.maxHeight >= 540;
          final pad = wide ? 22.0 : 12.0;
          final bottom = MediaQuery.paddingOf(context).bottom + 16;
          final banner = featured == null
              ? null
              : _Spotlight(
                  set: featured,
                  index: _slide % sets.length,
                  count: sets.length,
                  undo: _set == featured,
                  height: wide ? (box.maxHeight * .25).clamp(136.0, 210.0) : 146,
                  onStep: (step) => setState(() => _slide = (_slide + step) % sets.length),
                  onTry: () => _trySet(featured, sold),
                );
          final fitting = _FittingRoom(
            scene: scene,
            items: selection,
            chat: _chat,
            compact: !wide,
            busy: _busy,
            onMode: (value) => setState(() => _chat = value),
            onRemove: _try,
            onShuffle: () => _shuffle(sold),
            onReview: () => _run(() => _review(selection)),
          );
          final tabs = _ShopFilters(
            filter: _filter,
            sorted: _sorted,
            collection: _set,
            onBrowse: _browse,
            onSort: () {
              setState(() => _sorted = !_sorted);
              _top();
            },
          );
          final gridKey = kind != null ? _kinds.firstWhere((k) => k.$1 == kind).$2 : 'shop-${_filter.name}';
          final grid = SliverGrid.builder(
            key: ValueKey(gridKey),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: wide ? (box.maxWidth < 890 ? 2 : 3) : (box.maxWidth >= 565 ? 3 : 2),
              mainAxisExtent: (wide ? 192.0 : 170.0) + math.max(0.0, MediaQuery.textScalerOf(context).scale(13) - 13) * 3,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
            ),
            itemCount: items.length,
            itemBuilder: (context, i) {
              final c = items[i];
              return _ShopCard(
                key: ValueKey(c.shopId),
                piece: c,
                saved: saved.contains(c.shopId),
                selected: _look[c.kind] == c,
                busy: _busy,
                onTry: () => _try(c),
                onSave: () => setState(() {
                  if (!saved.remove(c.shopId)) saved.add(c.shopId);
                  app.keep(_savedKey, saved.join(','));
                }),
                onOpen: () => _run(() => _open(this.context, c)),
                onQuick: () => _quick(c),
              );
            },
          );
          Widget catalog() => CustomScrollView(
            key: const ValueKey('shop-page'),
            controller: wide ? _gridScroll : _pageScroll,
            slivers: [
              if (!wide)
                SliverToBoxAdapter(
                  child: Column(
                    children: [
                      if (banner != null) ...[banner, const SizedBox(height: 12)],
                      fitting,
                      const SizedBox(height: 8),
                      tabs,
                      const SizedBox(height: 12),
                    ],
                  ),
                ),
              if (items.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _filter == _Filter.saved
                          ? 'Save items with the heart to find them here.'.t
                          : _filter == _Filter.yours
                          ? 'Nothing here is yours yet. What you buy shows up here.'.t
                          : 'New pieces are on their way. Check back soon.'.t,
                      key: ValueKey(_filter == _Filter.yours ? 'shop-yours-none' : 'shop-soon'),
                      textAlign: TextAlign.center,
                      style: pageText(t, 14, color: t.color('app-ink-2')),
                    ),
                  ),
                )
              else
                grid,
              SliverToBoxAdapter(child: SizedBox(height: bottom + (!wide && selection.isNotEmpty ? 58 : 0))),
            ],
          );
          if (!wide) {
            return Padding(
              padding: EdgeInsets.fromLTRB(pad, pad, pad, 0),
              child: Stack(
                children: [
                  catalog(),
                  if (selection.isNotEmpty)
                    PositionedDirectional(
                      bottom: bottom,
                      start: 0,
                      end: 0,
                      child: ListenableBuilder(
                        listenable: _pageScroll,
                        builder: (context, _) {
                          if (!_pageScroll.hasClients || _pageScroll.offset < 290) return const SizedBox.shrink();
                          return _BackToLook(items: selection, onTap: _top);
                        },
                      ),
                    ),
                ],
              ),
            );
          }
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1250),
              child: Padding(
                padding: EdgeInsets.fromLTRB(pad, pad, pad, 0),
                child: Column(
                  children: [
                    if (banner != null) ...[banner, const SizedBox(height: 18)],
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              children: [
                                tabs,
                                const SizedBox(height: 12),
                                Expanded(child: catalog()),
                              ],
                            ),
                          ),
                          const SizedBox(width: 20),
                          SizedBox(
                            width: (box.maxWidth * .34).clamp(300.0, 386.0),
                            child: SingleChildScrollView(
                              primary: false,
                              padding: EdgeInsets.only(bottom: bottom),
                              child: fitting,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ShopButton extends StatelessWidget {
  const _ShopButton({super.key, required this.icon, required this.label, required this.onTap, this.compact = false, this.active = false, this.overArt = false});
  final LucideIcon icon;
  final String label;
  final VoidCallback onTap;
  final bool compact, active, overArt;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlacierPressable(
      semanticLabel: label,
      onPressed: onTap,
      builder: (context, state) {
        final hot = state.pressed;
        final ink = overArt ? (active ? const Color(0xffff809f) : const Color(0xffffffff)) : t.color(active || hot ? 'app-ink' : 'app-ink-2');
        return Container(
          constraints: BoxConstraints(minWidth: 40, minHeight: 40, maxWidth: compact ? 40 : 145),
          padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            color: overArt ? Color(hot ? 0xa9101024 : 0x66101024) : (active || hot ? t.color('app-paper-3') : null),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AppIcon(icon, size: 18, color: ink, wash: false),
              if (!compact) ...[
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: pageText(t, 13, weight: 'semibold', color: ink),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _Spotlight extends StatelessWidget {
  const _Spotlight({
    required this.set,
    required this.count,
    required this.index,
    required this.height,
    required this.onStep,
    required this.onTry,
    required this.undo,
  });
  final _Collection set;
  final int count, index;
  final double height;
  final bool undo;
  final ValueChanged<int> onStep;
  final VoidCallback onTry;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    const white = Color(0xffffffff);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return SizedBox(
      key: const ValueKey('shop-featured'),
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: LayoutBuilder(
          builder: (context, box) {
            final small = box.maxWidth < 560;
            return Stack(
              fit: StackFit.expand,
              children: [
                Image.asset(
                  'assets/art/shop-${set.scene}.webp',
                  fit: BoxFit.cover,
                  // Keep the lake and flower beds in view on wide banners.
                  alignment: set.scene == CosmeticCatalog.crystalValley ? const Alignment(.57, .82) : const Alignment(.57, -.12),
                  matchTextDirection: true,
                  excludeFromSemantics: true,
                ),
                const DecoratedBox(
                  decoration: GradientBox(
                    gradient: LinearGradient(
                      begin: AlignmentDirectional.centerStart,
                      end: AlignmentDirectional.centerEnd,
                      colors: [Color(0xb5100d30), Color(0x00100d30)],
                      stops: [0, .78],
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsetsDirectional.only(start: small ? 17 : 34, end: small ? 103 : 172),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Flexible(
                        child: Text(
                          'Featured collection'.t.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: pageText(t, small ? 10 : 11, weight: 'bold', color: white).copyWith(letterSpacing: 1.15),
                        ),
                      ),
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          set.label,
                          style: pageText(t, small ? 31 : 43, weight: 'bold', height: 1.12, color: white).copyWith(letterSpacing: -1.2),
                        ),
                      ),
                      const SizedBox(height: 12),
                      GlacierPressable(
                        key: const ValueKey('shop-try-set'),
                        onPressed: onTry,
                        semanticLabel: undo ? 'Undo set'.t : 'Try the set'.t,
                        builder: (context, state) => Container(
                          height: 38,
                          padding: const EdgeInsets.symmetric(horizontal: 15),
                          decoration: BoxDecoration(color: white, borderRadius: BorderRadius.circular(24)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  undo ? 'Undo set'.t : 'Try the set'.t,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: pageText(t, 13, weight: 'bold', color: const Color(0xff181627)),
                                ),
                              ),
                              const SizedBox(width: 6),
                              AppIcon(undo ? Lucide.undo2 : (rtl ? Lucide.arrowLeft : Lucide.arrowRight), size: 16, color: const Color(0xff181627)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (count > 1)
                  PositionedDirectional(
                    end: 12,
                    bottom: 12,
                    child: Row(
                      children: [
                        if (!small) ...[
                          for (int i = 0; i < count; i++)
                            Container(
                              width: i == index ? 18 : 6,
                              height: 6,
                              margin: const EdgeInsets.symmetric(horizontal: 2),
                              decoration: BoxDecoration(
                                color: white.withValues(alpha: i == index ? 1 : .55),
                                borderRadius: BorderRadius.circular(5),
                              ),
                            ),
                          const SizedBox(width: 12),
                        ],
                        _ShopButton(
                          key: const ValueKey('shop-previous'),
                          icon: rtl ? Lucide.chevronRight : Lucide.chevronLeft,
                          label: 'Previous collection'.t,
                          onTap: () => onStep(-1),
                          overArt: true,
                          compact: true,
                        ),
                        const SizedBox(width: 5),
                        _ShopButton(
                          key: const ValueKey('shop-next'),
                          icon: rtl ? Lucide.chevronLeft : Lucide.chevronRight,
                          label: 'Next collection'.t,
                          onTap: () => onStep(1),
                          overArt: true,
                          compact: true,
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ShopFilters extends StatelessWidget {
  const _ShopFilters({required this.filter, required this.sorted, required this.collection, required this.onBrowse, required this.onSort});
  final _Filter filter;
  final bool sorted;
  final _Collection? collection;
  final ValueChanged<_Filter> onBrowse;
  final VoidCallback onSort;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget tab(_Filter f, String label) {
      final active = f == filter;
      return GlacierPressable(
        key: ValueKey('shop-filter-${f.name}'),
        onPressed: () => onBrowse(f),
        semanticLabel: label,
        builder: (context, state) => Container(
          height: 43,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(width: 2, color: active ? t.color('app-ink') : const Color(0x00000000))),
          ),
          child: Text(
            label,
            style: pageText(t, 13, weight: active ? 'bold' : 'semibold', color: t.color(active ? 'app-ink' : 'app-ink-2')),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) => Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              key: ValueKey(collection?.label ?? 'shop-tabs'),
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if (collection case final set?) ...[
                    _ShopButton(
                      icon: Directionality.of(context) == TextDirection.rtl ? Lucide.arrowRight : Lucide.arrowLeft,
                      label: 'All items'.t,
                      onTap: () => onBrowse(_Filter.all),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      set.label,
                      style: pageText(t, 14, weight: 'bold', color: t.color('app-ink')),
                    ),
                  ] else ...[
                    for (final (f, label) in [
                      (_Filter.all, 'All'.t),
                      (_Filter.decorations, 'Picture borders'.t),
                      (_Filter.nameplates, 'Nameplates'.t),
                      (_Filter.names, 'Name effects'.t),
                      (_Filter.effects, 'Profile effects'.t),
                      (_Filter.frames, 'Profile frames'.t),
                    ])
                      Padding(padding: const EdgeInsetsDirectional.only(end: 18), child: tab(f, label)),
                  ],
                ],
              ),
            ),
          ),
          _ShopButton(
            key: const ValueKey('shop-sort'),
            icon: sorted ? Lucide.arrowUp : Lucide.listFilter,
            label: sorted ? 'Lowest price'.t : 'Featured'.t,
            compact: box.maxWidth < 530,
            active: sorted,
            onTap: onSort,
          ),
        ],
      ),
    );
  }
}

class _ShopCard extends StatelessWidget {
  const _ShopCard({
    super.key,
    required this.piece,
    required this.saved,
    required this.selected,
    required this.busy,
    required this.onTry,
    required this.onSave,
    required this.onOpen,
    required this.onQuick,
  });
  final Cosmetic piece;
  final bool saved, selected, busy;
  final VoidCallback onTry, onSave, onOpen, onQuick;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = piece;
    final id = _keyOf(c);
    final s = _stateOf(c);
    final price = !s.mine ? c.price : (s.worn && s.next != null ? c.priceOfLevel(s.level) : null);
    final back = Color.lerp(c.second ?? c.accent, const Color(0xff171529), .77)!;
    final rim = t.color('app-accent');
    return Settled(
      id: Places.piece(c.shopId),
      waiting: false,
      done: s.mine,
      color: stardustLight,
      radius: 16,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: t.color('app-paper-2'),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: selected ? rim : t.color('app-rule'), width: selected ? 2 : 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GlacierPressable(
                    key: ValueKey('shop-try-$id'),
                    semanticLabel: '${selected ? 'Remove'.t : 'Try on'.t} ${c.label}, ${c.kind.label.t}',
                    onPressed: onTry,
                    builder: (context, state) => DecoratedBox(
                      decoration: GradientBox(
                        gradient: RadialGradient(
                          center: const Alignment(-.15, -.15),
                          radius: .88,
                          colors: [Color.lerp(back, c.accent, .42)!, back],
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
                        child: IgnorePointer(child: _Look(piece: c)),
                      ),
                    ),
                  ),
                  // What is paid for it comes down on it.
                  Center(child: Leaving(id: Places.piece(c.shopId), child: const SizedBox.square(dimension: 40))),
                  if (selected)
                    PositionedDirectional(
                      top: 8,
                      start: 8,
                      child: IgnorePointer(
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: rim,
                            border: Border.all(color: const Color(0xbaffffff)),
                          ),
                          child: AppIcon(Lucide.check, size: 14, color: _onAccent(rim)),
                        ),
                      ),
                    ),
                  PositionedDirectional(
                    top: 2,
                    end: 2,
                    child: _ShopButton(
                      key: ValueKey('shop-save-$id'),
                      onTap: onSave,
                      icon: heartIcon,
                      compact: true,
                      overArt: true,
                      active: saved,
                      label: '${saved ? 'Remove from saved'.t : 'Save'.t} ${c.label}',
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 7, 6),
              child: Column(
                children: [
                  GlacierPressable(
                    key: ValueKey('shop-item-$id'),
                    onPressed: busy ? null : onOpen,
                    semanticLabel: '${c.label}, ${c.kind.label.t}',
                    builder: (context, state) => Row(
                      children: [
                        Expanded(
                          child: Text(
                            c.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: pageText(t, 14, weight: 'bold', color: t.color('app-ink')),
                          ),
                        ),
                        AppIcon(Lucide.info, size: 15, color: t.color('app-ink-3')),
                      ],
                    ),
                  ),
                  Row(
                    children: [
                      if (s.mine && c.levels.isNotEmpty)
                        Flexible(
                          child: FittedBox(
                            key: ValueKey('shop-level-$id'),
                            fit: BoxFit.scaleDown,
                            child: Text('Level {n}'.tf({'n': '${s.level}'}), style: pageText(t, 11, color: t.color('app-ink-2'))),
                          ),
                        )
                      else
                        Flexible(
                          child: Text(
                            c.kind.label.t,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: pageText(t, 11, color: t.color('app-ink-2')),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      if (price != null)
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: _Price(price, textKey: ValueKey('shop-price-$id')),
                          ),
                        )
                      else
                        const Spacer(),
                      if (s.label.isNotEmpty)
                        Flexible(
                          child: Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: GlacierPressable(
                              key: ValueKey('shop-action-$id'),
                              onPressed: busy || (s.worn && s.next == null) ? null : onQuick,
                              semanticLabel: '${s.label} ${c.label} ${price == null ? '' : soulsCount(price)}',
                              builder: (context, state) => Container(
                                constraints: const BoxConstraints(minHeight: 29),
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                                decoration: BoxDecoration(color: t.color('app-paper-3'), borderRadius: BorderRadius.circular(12)),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    s.label,
                                    style: pageText(t, 12, weight: 'semibold', color: t.color('app-ink')),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
