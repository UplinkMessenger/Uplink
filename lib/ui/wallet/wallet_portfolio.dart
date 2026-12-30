import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../kit/wallet_hues.dart';
import '../../l10n/words.dart';
import '../../wallet/chains.dart';
import 'wallet_timeline.dart';
import 'coin_icon.dart';
import 'wallet_history_chart.dart';
import 'wallet_icons.dart';

/// The chart and the change summaries share one set of samples. A net change
/// in a block interval is never presented as a confirmed transfer.
class WalletPortfolio extends StatefulWidget {
  const WalletPortfolio({
    super.key,
    required this.address,
    required this.asset,
    required this.hidden,
    required this.hide,
    required this.refresh,
    required this.balance,
    required this.assets,
    required this.timeline,
    required this.send,
    required this.receive,
    required this.withdraw,
    required this.activity,
    required this.below,
    this.submitted,
    this.banner,
  });

  final String? address;
  final WalletAsset asset;
  final bool hidden;
  final VoidCallback hide, refresh, send, receive, withdraw, activity;
  final Widget balance;
  final WalletTimeline timeline;
  final Widget Function(WalletSeries? history) assets;
  final Widget? submitted, banner;
  final List<Widget> below;

  static double radius(Tokens t) => t.lenOf('1.35rem');
  static double rowRadius(Tokens t) =>
      (radius(t) - t.space(2)).clamp(0.0, double.infinity);
  @override
  State<WalletPortfolio> createState() => _WalletPortfolioState();
}

class _WalletPortfolioState extends State<WalletPortfolio> {
  int get _period => widget.timeline.period;

  void _refresh() {
    widget.refresh();
  }

  Widget _panel(Tokens t, Widget child, {Key? key, double inset = 20}) =>
      Container(
        key: key,
        padding: child is PaneSection
            ? EdgeInsets.fromLTRB(
                t.space(2),
                child.title == null ? t.space(2) - 2 : t.space(4),
                t.space(2),
                t.space(2) - 2,
              )
            : EdgeInsets.all(inset),
        decoration: BoxDecoration(
          color: t.color('app-paper-2'),
          borderRadius: BorderRadius.circular(WalletPortfolio.radius(t)),
        ),
        child: child,
      );

  Widget _button(
    Tokens t,
    String name,
    String label,
    LucideIcon icon,
    VoidCallback press, {
    bool primary = false,
    required bool narrow,
  }) {
    final ink = t.color(primary ? 'app-on-accent' : 'app-ink');
    final parts = [
      AppIcon(icon, size: narrow ? 18 : 20, color: ink, wash: false),
      SizedBox(width: narrow ? 0 : 7, height: narrow ? 5 : 0),
      Flexible(
        flex: narrow ? 0 : 1,
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: pageText(t, narrow ? 13 : 14, weight: 'semibold', color: ink),
        ),
      ),
    ];
    final radius = narrow ? 15.0 : 26.0;
    return Expanded(
      child: GlacierPressable(
        key: ValueKey('wallet-home-action-$name'),
        onPressed: press,
        semanticLabel: label,
        builder: (context, state) => GlacierFocusRing(
          visible: state.focused,
          radius: radius,
          child: Container(
            alignment: Alignment.center,
            constraints: BoxConstraints(minHeight: narrow ? 64 : 48),
            padding: EdgeInsets.symmetric(
              horizontal: narrow ? 4 : 10,
              vertical: 9,
            ),
            decoration: BoxDecoration(
              color: t
                  .color(primary ? 'app-accent' : 'app-paper-3')
                  .withValues(alpha: state.pressed ? .74 : 1),
              borderRadius: BorderRadius.circular(radius),
            ),
            child: narrow
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: parts,
                  )
                : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: parts,
                  ),
          ),
        ),
      ),
    );
  }

  Widget _mini(
    Tokens t,
    String id,
    String label,
    LucideIcon icon,
    VoidCallback press,
  ) => GlacierPressable(
    key: ValueKey(id),
    semanticLabel: label,
    onPressed: press,
    builder: (context, state) => GlacierFocusRing(
      visible: state.focused,
      radius: 14,
      child: SizedBox.square(
        dimension: 36,
        child: Center(
          child: AppIcon(
            icon,
            size: 18,
            color: t.color(state.pressed ? 'app-ink' : 'app-ink-2'),
            wash: false,
          ),
        ),
      ),
    ),
  );

  Widget _heading(Tokens t, String title, {Widget? action}) => Row(
    children: [
      Expanded(
        child: Text(title, style: pageText(t, 19, weight: 'semibold')),
      ),
      ?action,
    ],
  );

  Widget _hero(
    Tokens t,
    WalletSeries? history,
    DateTime at,
    bool loading,
    double width,
  ) {
    final usd = history?.usd;
    final data = usd ?? history?.mon;
    final narrow = width < 480;
    final network = usd == null ? 'Monad Mainnet'.t : 'Portfolio value'.t;
    final range = SizedBox(
      width: narrow ? 168 : 198,
      child: GlacierSegmentedControl(
        fullWidth: true,
        ariaLabel: 'Balance history'.t,
        value: '$_period',
        options: const [
          GlacierSegmentedOption(value: '3600', label: Text('1H')),
          GlacierSegmentedOption(value: '86400', label: Text('1D')),
          GlacierSegmentedOption(value: '604800', label: Text('1W')),
          GlacierSegmentedOption(value: '2592000', label: Text('1M')),
        ],
        onValueChange: (value) =>
            setState(() => widget.timeline.period = int.parse(value)),
      ),
    );
    return _panel(
      t,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              NetworkIcon(widget.asset.chain, size: 22),
              SizedBox(width: t.space(2)),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        network,
                        style: pageText(
                          t,
                          14,
                          weight: 'medium',
                          color: t.color('app-ink-2'),
                        ),
                      ),
                    ),
                    _mini(
                      t,
                      'wallet-overview-eye',
                      widget.hidden ? 'Show balance'.t : 'Hide balance'.t,
                      widget.hidden ? Lucide.eyeOff : Lucide.eye,
                      widget.hide,
                    ),
                  ],
                ),
              ),
              if (!widget.hidden && width >= 444) range,
            ],
          ),
          if (!widget.hidden && width < 444)
            Align(alignment: AlignmentDirectional.centerEnd, child: range),
          SizedBox(
            height: narrow ? 62 : 82,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: widget.hidden
                    ? Text(
                        '•••• ${widget.asset.symbol}',
                        style: pageText(t, 36, weight: 'bold'),
                      )
                    : usd == null
                    ? widget.balance
                    : Text(
                        walletDollars(usd.last),
                        textDirection: TextDirection.ltr,
                        style: pageText(t, narrow ? 38 : 53, weight: 'bold'),
                      ),
              ),
            ),
          ),
          if (!widget.hidden)
            WalletHistoryChart(
              key: ValueKey((widget.address, widget.asset.id, _period)),
              points: data,
              seconds: _period,
              at: at,
              loading: loading,
              usd: usd != null,
              times: history == null
                  ? null
                  : List.generate(history.rows.length, history.time),
            ),
          if (!widget.hidden && usd != null) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppIcon(Lucide.info, size: 15, color: t.color('app-ink-2')),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    'Estimated USD · MON and USDC at Pyth prices, USDm at face value. Excludes Stardust.'.t,
                    style: pageText(
                      t,
                      12,
                      height: 1.45,
                      color: t.color('app-ink-2'),
                    ),
                  ),
                ),
              ],
            ),
          ],
          SizedBox(height: t.space(5)),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: narrow ? 7 : 12,
              children: [
                _button(
                  t,
                  'deposit',
                  'Receive'.t,
                  WalletIcons.arrowDownLeft,
                  widget.receive,
                  narrow: narrow,
                ),
                _button(
                  t,
                  'send',
                  'Send'.t,
                  WalletIcons.arrowUpRight,
                  widget.send,
                  primary: true,
                  narrow: narrow,
                ),
                _button(
                  t,
                  'withdraw',
                  'Withdraw'.t,
                  Lucide.arrowUpToLine,
                  widget.withdraw,
                  narrow: narrow,
                ),
              ],
            ),
          ),
        ],
      ),
      key: const ValueKey('wallet-home-holdings'),
      inset: narrow ? 16 : 24,
    );
  }

  Widget _activity(Tokens t, List<BigInt>? data, DateTime at) {
    final changes = <int>[
      if (data != null)
        for (var i = data.length - 1; i > 0; i--)
          if (data[i] != data[i - 1]) i,
    ];
    return _panel(
      t,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _heading(
            t,
            'Activity'.t,
            action: GlacierPressable(
              key: const ValueKey('wallet-home-action-activity'),
              onPressed: widget.activity,
              semanticLabel: 'Show all'.t,
              builder: (context, state) => GlacierFocusRing(
                visible: state.focused,
                radius: 12,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 8,
                    horizontal: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Show all'.t,
                        style: pageText(
                          t,
                          13,
                          weight: 'medium',
                          color: t.color('app-accent'),
                        ),
                      ),
                      AppIcon(
                        Lucide.chevronRight,
                        size: 15,
                        color: t.color('app-accent'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (!widget.hidden && widget.submitted != null) widget.submitted!,
          if (!widget.hidden && data != null && changes.isNotEmpty) ...[
            Text(
              'Balance history'.t,
              style: pageText(t, 13, color: t.color('app-ink-2')),
            ),
            for (final i in changes.take(3))
              _change(t, data[i] - data[i - 1], at, i),
          ] else if (!widget.hidden) ...[
            SizedBox(height: t.space(2)),
            RowAction(
              onPress: widget.activity,
              child: Row(
                children: [
                  const AppIcon(WalletIcons.history, size: 22),
                  SizedBox(width: t.space(3)),
                  Expanded(
                    child: Text(
                      'View on {explorer}'.tf({
                        'explorer': widget.asset.chain.explorerName,
                      }),
                      style: pageText(t, 14, color: t.color('app-ink-2')),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _change(Tokens t, BigInt delta, DateTime at, int index) {
    final color = delta.isNegative ? t.color('app-ink-2') : WalletHues.deposit;
    return Padding(
      padding: const EdgeInsets.only(top: 17),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: .12),
            ),
            child: AppIcon(
              delta.isNegative
                  ? WalletIcons.arrowUpRight
                  : WalletIcons.arrowDownLeft,
              size: 18,
              color: color,
              wash: false,
            ),
          ),
          SizedBox(width: t.space(3)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  walletChange(delta),
                  style: pageText(t, 15, weight: 'semibold'),
                  textDirection: TextDirection.ltr,
                ),
                Text(
                  '${walletTime(at, _period, index - 1)} – ${walletTime(at, _period, index)}',
                  textDirection: TextDirection.ltr,
                  style: pageText(
                    t,
                    12,
                    height: 1.5,
                    color: t.color('app-ink-2'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final address = widget.address;
    final reading = widget.hidden ? null : widget.timeline.at(address);
    return HistoryView(
      reading,
      builder: (series, loading, stale) {
        final at = series?.end ?? DateTime.now();
        return LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 785;
            final right = (box.maxWidth * .32).clamp(292.0, 370.0);
            final left = box.maxWidth - (wide ? right + 24 : 0);
            final primary = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _hero(t, series, at, loading, left),
                if (series != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(6, 7, 6, 0),
                    child: Text(
                      walletReadingLabel(series,loading,stale),
                      style: pageText(t, 12, color: t.color('app-ink-2')),
                    ),
                  ),
                if (!wide && widget.banner != null) widget.banner!,
                SizedBox(height: t.space(5)),
                _heading(
                  t,
                  'Assets'.t,
                  action: _mini(
                    t,
                    'wallet-overview-refresh',
                    'Refresh balance'.t,
                    Lucide.refreshCw,
                    _refresh,
                  ),
                ),
                SizedBox(height: t.space(2)),
                _panel(t, widget.assets(series)),
                SizedBox(height: t.space(5)),
                _activity(t, series?.mon, at),
              ],
            );
            final side = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: t.space(5),
              children: [
                if (wide && widget.banner != null) widget.banner!,
                for (final child in widget.below)
                  child is PaneSection ? _panel(t, child) : child,
              ],
            );
            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: primary),
                  const SizedBox(width: 24),
                  SizedBox(width: right, child: side),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: t.space(5),
              children: [primary, side],
            );
          },
        );
      },
    );
  }
}
