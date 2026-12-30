import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import '../../kit/settings_kit.dart';
import '../../kit/wallet_hues.dart';
import '../../l10n/words.dart';
import '../../wallet/chains.dart';
import 'wallet_timeline.dart';

/// Read-only chart. Never used as a spending limit.
class WalletHistoryChart extends StatefulWidget {
  const WalletHistoryChart({
    super.key,
    required this.points,
    required this.seconds,
    required this.at,
    required this.loading,
    this.usd = false,
    this.times,
  });
  final bool usd;
  final List<DateTime>? times;
  final List<BigInt>? points;
  final int seconds;
  final DateTime at;
  final bool loading;
  @override
  State<WalletHistoryChart> createState() => _WalletHistoryChartState();
}

class _WalletHistoryChartState extends State<WalletHistoryChart> {
  int? _focus;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final points = widget.points;
    final index = _focus ?? 8;
    final change = points == null ? null : points[index] - points.first;
    final delta = change == null
        ? ''
        : widget.usd
        ? '${change > BigInt.zero ? "+" : ""}${walletDollars(change)}   ${walletPercent(points!.sublist(0, index + 1))}'
        : walletChange(change);
    final value = points == null
        ? ''
        : widget.usd
        ? walletDollars(points[index])
        : '${coinsWords(points[index])} MON';
    String when(int i) => walletTime(
      widget.times?[i] ?? widget.at,
      widget.seconds,
      widget.times == null ? i : 8,
    );
    final ink = t.color('app-ink-2');
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 24,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _focus == null ? delta : '${when(index)}   $value',
                style: pageText(
                  t,
                  14,
                  weight: 'medium',
                  color:
                      _focus == null && change != null && change > BigInt.zero
                      ? WalletHues.deposit
                      : ink,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          SizedBox(
            height: MediaQuery.sizeOf(context).width < 700 ? 116 : 166,
            child: points == null
                ? Center(
                    child: Text(
                      widget.loading ? 'Loading…'.t : 'Unavailable'.t,
                      style: pageText(t, 13, color: ink),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, box) {
                      void select(Offset pos) {
                        final chosen = (pos.dx / box.maxWidth * 8)
                            .round()
                            .clamp(0, 8);
                        if (_focus != chosen) setState(() => _focus = chosen);
                      }

                      void reset() {
                        if (_focus != null) setState(() => _focus = null);
                      }

                      return Semantics(
                        label: '$value · $delta',
                        child: MouseRegion(
                          onHover: (e) => select(e.localPosition),
                          onExit: (_) => reset(),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapDown: (d) => select(d.localPosition),
                            onTapUp: (_) => reset(),
                            onHorizontalDragUpdate: (d) =>
                                select(d.localPosition),
                            onHorizontalDragEnd: (_) => reset(),
                            onHorizontalDragCancel: reset,
                            child: _PlotReveal(
                              points: points,
                              index: index,
                              ink: WalletHues.send,
                              line: t.color('app-rule'),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),

          SizedBox(
            height: 22,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (points != null)
                  for (final i
                      in (MediaQuery.sizeOf(context).width < 460
                          ? [0, 4, 8]
                          : [0, 2, 4, 6, 8]))
                    Text(when(i), style: pageText(t, 11, color: ink)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String walletChange(BigInt change) =>
    '${change.isNegative
        ? '−'
        : change == BigInt.zero
        ? ''
        : '+'}${coinsAbout(change.abs(), most: 6)} MON';

String walletTime(DateTime at, int seconds, int i) {
  final sample = at.subtract(Duration(seconds: seconds * (8 - i) ~/ 8));
  if (seconds > 86400) return '${sample.month}/${sample.day}';
  return '${sample.hour.toString().padLeft(2, '0')}:${sample.minute.toString().padLeft(2, '0')}';
}

class _BalancePlot extends CustomPainter {
  _BalancePlot(this.data, this.index, this.ink, this.line, this.mini);
  final bool mini;
  final List<BigInt> data;
  final int index;
  final Color ink, line;
  @override
  void paint(Canvas canvas, Size size) {
    final low = data.reduce((a, b) => a < b ? a : b);
    final high = data.reduce((a, b) => a > b ? a : b);
    final span = high - low;
    final inset = mini ? 3.0 : 12.0;
    final step = (size.width - 12) / (data.length - 1);
    Offset point(int i) => Offset(
      6 + step * i,
      span == BigInt.zero
          ? size.height / 2
          : size.height -
                inset -
                (size.height - inset * 2) *
                    ((data[i] - low).toDouble() / span.toDouble()),
    );
    if (mini) {
      final stroke = Path()..moveTo(point(0).dx, point(0).dy);
      for (int i = 1; i < data.length; i++) {
        stroke.lineTo(point(i).dx, point(i).dy);
      }
      canvas.drawPath(
        stroke,
        Paint()
          ..color = ink
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 1.7,
      );
      return;
    }
    final rule = Paint()
      ..color = line
      ..strokeWidth = 1;
    for (final y in [12.0, size.height / 2, size.height - 12]) {
      canvas.drawLine(Offset(6, y), Offset(size.width - 6, y), rule);
    }
    final stroke = Path()..moveTo(point(0).dx, point(0).dy);
    for (int i = 1; i < data.length; i++) {
      stroke.lineTo(point(i).dx, point(i).dy);
    }
    final area = Path.from(stroke)
      ..lineTo(size.width - 6, size.height)
      ..lineTo(6, size.height)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [ink.withValues(alpha: .18), ink.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      stroke,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = ink
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    final at = point(index);
    if (index != data.length - 1) {
      canvas.drawLine(Offset(at.dx, 0), Offset(at.dx, size.height), rule);
    }
    canvas.drawCircle(at, 7, Paint()..color = ink.withValues(alpha: .2));
    canvas.drawCircle(at, 4, Paint()..color = ink);
  }

  @override
  bool shouldRepaint(_BalancePlot old) =>
      old.data != data ||
      old.index != index ||
      old.ink != ink ||
      old.line != line ||
      old.mini != mini;
}

class _PlotReveal extends StatelessWidget {
  const _PlotReveal({
    required this.points,
    required this.ink,
    required this.line,
    required this.index,
    this.mini = false,
  });
  final List<BigInt> points;
  final Color ink, line;
  final int index;
  final bool mini;
  @override
  Widget build(BuildContext context) {
    final chart = RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: _BalancePlot(points, index, ink, line, mini),
      ),
    );
    if (MediaQuery.disableAnimationsOf(context)) return chart;
    // Paint the entire cached path on frame one. Only the glow settles in.
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: .91, end: 1.0),
      duration: Duration(milliseconds: mini ? 180 : 260),
      curve: Curves.easeOutCubic,
      child: chart,
      builder: (_, value, child) => Opacity(opacity: value, child: child),
    );
  }
}

class WalletSpark extends StatelessWidget {
  const WalletSpark(this.points, {super.key, required this.asset});
  final List<BigInt> points;
  final WalletAsset asset;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = asset == WalletAsset.stardust
        ? WalletHues.wallet
        : asset == WalletAsset.mon
        ? WalletHues.activity
        : asset == WalletAsset.usdmMonad
        ? WalletHues.deposit
        : WalletHues.send;
    return Semantics(
      label: '${asset.symbol} ${walletPercent(points)}',
      child: SizedBox(
        height: 28,
        child: _PlotReveal(
          points: points,
          index: points.length - 1,
          ink: ink,
          line: t.color('app-rule'),
          mini: true,
        ),
      ),
    );
  }
}
