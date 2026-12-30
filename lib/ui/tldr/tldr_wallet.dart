part of 'tldr_dashboard.dart';

/// Only the layout stores these two tiles. No amounts, addresses or wallet
/// requests enter a recap, its summaries or the phone's launcher snapshots.
class _WalletWidget extends StatefulWidget {
  const _WalletWidget({required this.kind, required this.editing});
  final TldrWidget kind;
  final bool editing;

  @override
  State<_WalletWidget> createState() => _WalletWidgetState();
}

class _WalletWidgetState extends State<_WalletWidget>
    with WidgetsBindingObserver {
  final _wallet = Wallet.instance;
  final _lock = AppLock.instance;
  Future<List<BigInt?>>? _read;
  String? _address;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _wallet.addListener(_changed);
    _lock.addListener(_changed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _wallet.removeListener(_changed);
    _lock.removeListener(_changed);
    super.dispose();
  }

  @override
  void didUpdateWidget(_WalletWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.editing || oldWidget.kind != widget.kind) _clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _read != null) setState(_clear);
  }

  void _clear() {
    _address = null;
    _read = null;
  }

  void _changed() {
    if (!mounted) return;
    if (_lock.locked || _address != _wallet.addressOn(WalletChain.monad)) {
      _clear();
    }
    setState(() {});
  }

  void _open(WalletPlace place) {
    if (_lock.locked || widget.editing || StoreBuild.on || Sms.remote) return;
    setState(_clear);
    final shell = AppShell.maybeOf(context);
    if (shell != null) {
      shell.openWallet(place: place);
    } else {
      unawaited(push<void>(context, (_) => WalletEntry(place: place)));
    }
  }

  void _reveal() {
    if (_lock.locked || widget.editing) return;
    final address = _wallet.addressOn(WalletChain.monad);
    if (address == null || !_wallet.ready) {
      _open(WalletPlace.overview);
      return;
    }
    setState(() {
      _address = address;
      _read = Future.wait([
        for (final coin in _assets)
          _wallet.balance(coin.chain, asset: coin.native ? null : coin),
      ]);
    });
  }

  static final _assets = [...WalletAsset.portfolio, WalletAsset.stardust];

  Widget _row(
    Tokens t,
    String key,
    LucideIcon icon,
    String name,
    WalletPlace place, {
    String? value,
  }) {
    final ink = t.color('app-ink-2');
    return GlacierPressable(
      key: ValueKey('tldr-wallet-$key'),
      semanticLabel: value == null ? name : '$name $value',
      onPressed: () => _open(place),
      builder: (context, state) => GlacierFocusRing(
        visible: state.focused,
        radius: t.radius('md'),
        child: Container(
          constraints: const BoxConstraints(minHeight: 42),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(t.radius('md')),
            color: state.pressed ? t.color('app-paper-3') : null,
          ),
          child: Row(
            children: [
              AppIcon(icon, size: 17, color: ink, wash: false),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: pageText(t, t.fontSize('sm'), weight: 'medium'),
                ),
              ),
              if (value != null)
                Flexible(
                  child: Text(
                    value,
                    textDirection: TextDirection.ltr,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: pageText(t, t.fontSize('sm'), weight: 'semibold'),
                  ),
                )
              else
                AppIcon(Lucide.chevronRight, size: 15, color: ink, wash: false),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final balances = widget.kind == TldrWidget.walletBalances;
    final visible =
        !widget.editing &&
        !_lock.locked &&
        _read != null &&
        _address == _wallet.addressOn(WalletChain.monad);
    final ready = _wallet.ready && _wallet.addressOn(WalletChain.monad) != null;
    return _Panel(
      id: widget.kind,
      trailing: balances && ready
          ? (_) => IconTap(
              key: const ValueKey('tldr-wallet-eye'),
              icon: visible ? Lucide.eyeOff : Lucide.eye,
              label: visible ? 'Hide balance'.t : 'Show balance'.t,
              onPressed: visible ? () => setState(_clear) : _reveal,
              box: 36,
              size: 17,
            )
          : null,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: !balances
            ? Column(
                children: [
                  _row(
                    t,
                    'open',
                    LucideMore.wallet,
                    'Portfolio'.t,
                    WalletPlace.overview,
                  ),
                  _row(
                    t,
                    'send',
                    Lucide.arrowUpToLine,
                    'Send'.t,
                    WalletPlace.send,
                  ),
                  _row(
                    t,
                    'receive',
                    Lucide.arrowDownToLine,
                    'Receive'.t,
                    WalletPlace.deposit,
                  ),
                  _row(
                    t,
                    'stardust',
                    Lucide.sparkles,
                    'Stardust'.t,
                    WalletPlace.stardust,
                  ),
                ],
              )
            : !ready && !widget.editing
            ? _row(
                t,
                'choose',
                LucideMore.wallet,
                'Open Wallet'.t,
                WalletPlace.overview,
              )
            : FutureBuilder<List<BigInt?>>(
                key: ObjectKey(visible ? _read : null),
                future: visible ? _read : null,
                builder: (context, snapshot) => Column(
                  children: [
                    for (final (i, coin) in _assets.indexed)
                      _row(
                        t,
                        coin.id,
                        coin == WalletAsset.stardust
                            ? Lucide.sparkles
                            : LucideMore.wallet,
                        coin.symbol,
                        coin == WalletAsset.stardust
                            ? WalletPlace.stardust
                            : WalletPlace.balances,
                        value: !visible
                            ? '••••'
                            : snapshot.connectionState != ConnectionState.done
                            ? '…'
                            : snapshot.data?[i] == null
                            ? '—'
                            : groupedCoins(
                                snapshot.data![i]!,
                                places: coin.places,
                              ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}
