part of 'tldr_dashboard.dart';

/// Marks preview locally. Only the footer navigates, plays or joins.
class _Mark {
  const _Mark(this.area, this.title, this.detail, this.open, {this.action = Lucide.arrowRight, this.label});
  final Rect area;
  final String title, detail;
  final VoidCallback open;
  final LucideIcon action;
  final String? label;
}

class _PlotPage {
  const _PlotPage(this.title, this.marks, this.paint, {this.initial = 0});
  final String title;
  final List<_Mark> marks;
  final void Function(_Plot, int) paint;
  final int initial;
}

Rect _column(int i, int count, {double left = 0, double top = 0}) =>
    Rect.fromLTWH(left + i * (1 - left) / count, top, (1 - left) / count, 1 - top);
Rect _row(int i, int count, {double left = 0}) => Rect.fromLTWH(left, i / count, 1 - left, 1 / count);

/// The plots of [pages], made and drawn again only where [of], the widget's options, the language or the day of the
/// dates in them is another: a dashboard is built for each letter of the reply typed in it, and at each step of a
/// window's edge. What they are drawn with otherwise (the theme, the text's size) [_Plots] follows by itself. The pages'
/// marks go by the context [pages] is given.
class _Pictures extends StatefulWidget {
  const _Pictures(this.of, this.pages, this.empty);
  final List<Object?> of;
  final List<_PlotPage> Function(BuildContext context) pages;
  final String empty;
  @override
  State<_Pictures> createState() => _PicturesState();
}

class _PicturesState extends State<_Pictures> {
  List<Object?>? _of;
  late Widget _plots;

  @override
  Widget build(BuildContext context) {
    final slot = _WidgetStyle.of(context), now = DateTime.now();
    final of = [...widget.of, slot.id, slot.options, Words.instance.language, now.year, now.month, now.day];
    if (!listEquals(of, _of)) {
      _plots = _Plots(widget.pages(context), widget.empty);
      _of = of;
    }
    return _plots;
  }
}

class _Plots extends StatefulWidget {
  const _Plots(this.pages, this.empty);
  final List<_PlotPage> pages;
  final String empty;
  @override
  State<_Plots> createState() => _PlotsState();
}

class _PlotsState extends State<_Plots> {
  int page = 0;
  int? selected;
  @override
  void didUpdateWidget(_Plots oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (page >= widget.pages.length || page >= oldWidget.pages.length || oldWidget.pages[page].title != widget.pages[page].title) {
      page = 0;
      selected = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final slot = _WidgetStyle.of(context);
    final id = slot.id;
    final pages = widget.pages;
    if (pages.isEmpty) {
      return _Panel(
        id: id,
        child: _Quiet(icon: id.icon, words: widget.empty),
      );
    }
    final data = pages[page];
    final index = (selected ?? data.initial).clamp(0, data.marks.length - 1);
    final mark = data.marks[index];
    final ink = slot.options.ink(t);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    void move(int by) => setState(() {
      page = (page + by) % pages.length;
      selected = null;
    });
    Widget label(String text, Color color, {bool bold = false}) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: pageText(t, t.fontSize('xs'), weight: bold ? 'semibold' : 'regular', color: color),
    );
    return _Panel(
      id: id,
      trailing: pages.length == 1
          ? null
          : (_) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconTap(
                  key: ValueKey('tldr-${id.name}-prev'),
                  icon: rtl ? Lucide.chevronRight : Lucide.chevronLeft,
                  box: 32,
                  size: 16,
                  label: 'Previous'.t,
                  onPressed: () => move(-1),
                ),
                IconTap(
                  key: ValueKey('tldr-${id.name}-next'),
                  icon: rtl ? Lucide.chevronLeft : Lucide.chevronRight,
                  box: 32,
                  size: 16,
                  label: 'Next'.t,
                  onPressed: () => move(1),
                ),
              ],
            ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 8 + slot.options.spacing * .6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 23,
              child: Row(
                children: [
                  Expanded(child: label(data.title, t.color('app-ink-2'), bold: true)),
                  if (pages.length > 1) label(' ${page + 1} / ${pages.length}', t.color('app-ink-3')),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, c) {
                  final size = c.biggest;
                  return CustomPaint(
                    painter: _DrawPlot(data, index, t, ink, Directionality.of(context), MediaQuery.textScalerOf(context)),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        for (final (i, m) in data.marks.indexed)
                          Positioned.fromRect(
                            rect: Rect.fromLTWH(
                              m.area.left * size.width,
                              m.area.top * size.height,
                              m.area.width * size.width,
                              m.area.height * size.height,
                            ),
                            child: GlacierPressable(
                              key: ValueKey('tldr-${id.name}-mark-$i'),
                              semanticLabel: '${m.title}. ${m.detail}',
                              toggled: index == i,
                              onPressed: () => setState(() => selected = i),
                              builder: (_, state) => DecoratedBox(
                                decoration: BoxDecoration(
                                  color: ink.withValues(
                                    alpha: state.pressed
                                        ? .16
                                        : state.hovered
                                        ? .07
                                        : 0,
                                  ),
                                  borderRadius: BorderRadius.circular(8),
                                  border: state.focused ? Border.all(color: ink, width: 2) : null,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
            SizedBox(
              height: 55,
              child: GlacierPressable(
                key: ValueKey('tldr-${id.name}-open'),
                semanticLabel: '${mark.label ?? 'Open thread'.t}. ${mark.title}. ${mark.detail}',
                onPressed: mark.open,
                builder: (_, state) => Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(9),
                    color: ink.withValues(alpha: state.focused || state.hovered || state.pressed ? .16 : .055),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Flexible(child: label(mark.title, ink, bold: true)),
                            Flexible(child: label(mark.detail, t.color('app-ink'))),
                          ],
                        ),
                      ),
                      if (mark.label != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 57),
                            child: label(mark.label!, ink, bold: true),
                          ),
                        ),
                      AppIcon(rtl && mark.action == Lucide.arrowRight ? Lucide.arrowLeft : mark.action, size: 16, color: ink, wash: false),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawPlot extends CustomPainter {
  const _DrawPlot(this.page, this.index, this.tokens, this.accent, this.direction, this.scale);
  final _PlotPage page;
  final int index;
  final Tokens tokens;
  final Color accent;
  final TextDirection direction;
  final TextScaler scale;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    page.paint(_Plot(canvas, size, tokens, accent, direction, scale), index);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DrawPlot old) =>
      old.page != page ||
      old.index != index ||
      old.tokens != tokens ||
      old.accent != accent ||
      old.direction != direction ||
      old.scale != scale;
}

/// Plot and hit regions share fractional coordinates. Keep text and dots
/// in logical pixels, even when the editor stretches a tile.
class _Plot {
  _Plot(this.canvas, this.size, this.t, this.accent, this.direction, this.scale);
  final Canvas canvas;
  final Size size;
  final Tokens t;
  final Color accent;
  final TextDirection direction;
  final TextScaler scale;
  double get w => size.width;
  double get h => size.height;
  Color get ink => t.color('app-ink');
  Color get muted => t.color('app-ink-2');
  Color get rule => ink.withValues(alpha: .15);
  Color color(int i) => _accent(t, TldrKind.values[i % 3]);
  Offset at(double x, double y) => Offset(w * x, h * y);
  void dot(double x, double y, double radius, Color c) => canvas.drawCircle(at(x, y), radius, Paint()..color = c);
  void focus(double x, double y, Color c, {double r = 5}) {
    dot(x, y, r + 5, c.withValues(alpha: .23));
    dot(x, y, r, c);
    dot(x, y, r * .41, t.color('app-paper-2'));
  }

  void line(double x, double y, double end, double bottom, Color c, [double width = 1]) => canvas.drawLine(
    at(x, y),
    at(end, bottom),
    Paint()
      ..color = c
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round,
  );
  void curve(double x, double y, double end, double bottom, Color c, [double width = 1.5]) {
    final mid = w * (x + end) / 2;
    canvas.drawPath(
      Path()
        ..moveTo(w * x, h * y)
        ..cubicTo(mid, h * y, mid, h * bottom, w * end, h * bottom),
      Paint()
        ..style = PaintingStyle.stroke
        ..color = c
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round,
    );
  }

  void rect(Rect area, Color c, [double radius = 7]) {
    final r = Rect.fromLTWH(w * area.left, h * area.top, w * area.width, h * area.height);
    canvas.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(radius)), Paint()..color = c);
  }

  void text(String s, double x, double y, double width, Color c, {bool bold = false, double font = 11}) {
    final tp = TextPainter(
      text: TextSpan(
        text: s,
        style: pageText(t, font, weight: bold ? 'semibold' : 'regular', color: c),
      ),
      textDirection: direction,
      textScaler: scale.clamp(maxScaleFactor: 1.35),
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: w * width);
    tp.paint(canvas, at(x, y) - Offset(tp.width / 2, tp.height / 2));
    tp.dispose();
  }
}
