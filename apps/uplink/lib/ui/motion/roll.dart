import 'package:flutter/widgets.dart';

import 'motion.dart';

/// The figures of one turn, each laid out once. Only what is fading is laid out again: its ink is part of it.
class _Figures {
  final _laid = <(String, TextStyle?), TextPainter>{};

  TextPainter of(String said, TextStyle? style, TextPainter Function() lay) => _laid[(said, style)] ??= lay();

  void clear() {
    for (final p in _laid.values) {
      p.dispose();
    }
    _laid.clear();
  }
}

/// **Roll.** A number that turns to its next value: only the digits that changed move, up for more and down for less.
/// At rest it is a plain [Text], and it is read out as the whole new number from the first frame.
class RollText extends StatefulWidget {
  const RollText(this.text, {super.key, required this.style, this.value, this.ms = Pace.large, this.align = TextAlign.start});
  final String text;
  final TextStyle style;

  /// What [text] says as a number, for which way it turns. Null reads it from the text.
  final num? value;
  final int ms;
  final TextAlign align;

  @override
  State<RollText> createState() => _RollTextState();
}

class _RollTextState extends State<RollText> with SingleTickerProviderStateMixin {
  AnimationController? _clock;
  final _figures = _Figures();
  String _from = '';
  bool _more = true;

  static num _read(String s) => num.tryParse(s.replaceAll(RegExp(r'[^0-9.\-]'), '')) ?? 0;

  @override
  void didUpdateWidget(RollText old) {
    super.didUpdateWidget(old);
    if (widget.text == old.text) return;
    final time = Pace.time(context, widget.ms);
    if (time == Duration.zero) {
      _clock?.value = 1;
      return;
    }
    _figures.clear();
    _from = old.text;
    _more = (widget.value ?? _read(widget.text)) >= (old.value ?? _read(old.text));
    (_clock ??= AnimationController(vsync: this)
          ..addStatusListener((s) {
            if (s != AnimationStatus.completed || !mounted) return;
            _figures.clear();
            setState(() {});
          }))
        .land(time, from: 0, at: .86);
  }

  @override
  void dispose() {
    _clock?.dispose();
    _figures.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Text(widget.text, style: widget.style, textAlign: widget.align, maxLines: 1, softWrap: false);
    final clock = _clock;
    if (clock == null || !clock.isAnimating) return text;
    return ApartPaint(
      on: true,
      foregroundPainter: _Reel(clock, _figures, _from, widget.text, DefaultTextStyle.of(context).style.merge(widget.style), _more, Directionality.of(context), MediaQuery.textScalerOf(context), widget.align),
      child: Opacity(opacity: 0, alwaysIncludeSemantics: true, child: text),
    );
  }
}

class _Reel extends CustomPainter {
  _Reel(this.clock, this.figures, this.from, this.to, this.style, this.more, this.direction, this.scaler, this.align) : super(repaint: clock);
  final AnimationController clock;
  final _Figures figures;
  final String from, to;
  final TextStyle style;
  final bool more;
  final TextDirection direction;
  final TextScaler scaler;
  final TextAlign align;

  TextPainter _lay(String s, [double alpha = 1]) => TextPainter(
    text: TextSpan(text: s, style: alpha == 1 ? style : style.copyWith(color: (style.color ?? const Color(0xffffffff)).withValues(alpha: (style.color?.a ?? 1) * alpha))),
    textDirection: direction,
    textScaler: scaler,
    maxLines: 1,
  )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final whole = figures.of(to, null, () => _lay(to));
    final start = switch (align) {
      TextAlign.center => (size.width - whole.width) / 2,
      TextAlign.right || TextAlign.end => size.width - whole.width,
      _ => 0.0,
    };
    final top = (size.height - whole.height) / 2;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(start - 1, top + whole.height * .08, whole.width + 2, whole.height * .84));
    var turning = 0;
    // Counted from the right, so 99 to 100 turns the ones over the ones.
    for (var i = to.length - 1; i >= 0; i--) {
      final char = to[i];
      final j = from.length - (to.length - i);
      final was = j >= 0 ? from[j] : '';
      final x = start + whole.getOffsetForCaret(TextPosition(offset: i), Rect.zero).dx;
      if (char == was) {
        figures.of(char, style, () => _lay(char)).paint(canvas, Offset(x, top));
        continue;
      }
      // The ones first, the tens a beat later.
      final wait = (turning++ * .09).clamp(0.0, .27);
      final p = Pace.arrive.transform(((clock.value - wait) / (1 - wait)).clamp(0.0, 1.0));
      final way = (more ? 1 : -1) * whole.height * .72;
      final next = _lay(char, p.clamp(0.0, 1.0));
      next.paint(canvas, Offset(x, top + way * (1 - p)));
      next.dispose();
      if (was.isNotEmpty && p < 1) {
        final last = _lay(was, (1 - p * 1.6).clamp(0.0, 1.0));
        last.paint(canvas, Offset(x, top - way * p));
        last.dispose();
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Reel old) => old.to != to || old.from != from || old.style != style;
}

/// [RollText] for a figure said in parts, each in its own style: a sum, its decimals quieter, its coin after it.
class RollFigure extends StatefulWidget {
  const RollFigure({super.key, required this.parts, required this.value, this.ms = Pace.large});
  final List<(String, TextStyle)> parts;

  /// What the parts say as a number, for which way it turns.
  final num value;
  final int ms;

  @override
  State<RollFigure> createState() => _RollFigureState();
}

class _RollFigureState extends State<RollFigure> with SingleTickerProviderStateMixin {
  AnimationController? _clock;
  final _figures = _Figures();
  String _from = '';
  bool _more = true;

  static String _said(RollFigure w) => [for (final p in w.parts) p.$1].join();

  @override
  void didUpdateWidget(RollFigure old) {
    super.didUpdateWidget(old);
    final was = _said(old);
    if (_said(widget) == was) return;
    final time = Pace.time(context, widget.ms);
    if (time == Duration.zero) {
      _clock?.value = 1;
      return;
    }
    _figures.clear();
    _from = was;
    _more = widget.value >= old.value;
    (_clock ??= AnimationController(vsync: this)
          ..addStatusListener((s) {
            if (s != AnimationStatus.completed || !mounted) return;
            _figures.clear();
            setState(() {});
          }))
        .land(time, from: 0, at: .86);
  }

  @override
  void dispose() {
    _clock?.dispose();
    _figures.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final span = TextSpan(children: [for (final p in widget.parts) TextSpan(text: p.$1, style: p.$2)]);
    final text = Text.rich(span, maxLines: 1, softWrap: false, overflow: TextOverflow.fade);
    final clock = _clock;
    if (clock == null || !clock.isAnimating) return text;
    final style = DefaultTextStyle.of(context).style;
    return ApartPaint(
      on: true,
      foregroundPainter: _FigureReel(clock, _figures, _from, [for (final p in widget.parts) (p.$1, style.merge(p.$2))], _more, Directionality.of(context), MediaQuery.textScalerOf(context)),
      child: Opacity(opacity: 0, alwaysIncludeSemantics: true, child: text),
    );
  }
}

class _FigureReel extends CustomPainter {
  _FigureReel(this.clock, this.figures, this.from, this.parts, this.more, this.direction, this.scaler) : super(repaint: clock);
  final Animation<double> clock;
  final _Figures figures;
  final String from;
  final List<(String, TextStyle)> parts;
  final bool more;
  final TextDirection direction;
  final TextScaler scaler;

  @override
  void paint(Canvas canvas, Size size) {
    final to = [for (final p in parts) p.$1].join();
    TextStyle styleAt(int i) {
      var part = 0;
      while (part < parts.length - 1 && i >= parts[part].$1.length) {
        i -= parts[part++].$1.length;
      }
      return parts[part].$2;
    }

    TextPainter lay(String s, TextStyle style, [double alpha = 1]) => TextPainter(
      text: TextSpan(text: s, style: style.copyWith(color: (style.color ?? const Color(0xffffffff)).withValues(alpha: (style.color?.a ?? 1) * alpha))),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final whole = figures.of(to, null, () => TextPainter(
      text: TextSpan(children: [for (final p in parts) TextSpan(text: p.$1, style: p.$2)]),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    )..layout(maxWidth: size.width));
    final foot = whole.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    // Compared by where they stand from the point, so 9.50 to 10.50 turns no decimals.
    final dot = to.contains('.') ? to.indexOf('.') : to.length, wasDot = from.contains('.') ? from.indexOf('.') : from.length;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(-1, whole.height * .06, size.width + 2, whole.height * .88));
    var turning = 0;
    for (var i = to.length - 1; i >= 0; i--) {
      final char = to[i], j = i - dot + wasDot;
      final was = j >= 0 && j < from.length ? from[j] : '';
      final x = whole.getOffsetForCaret(TextPosition(offset: i), Rect.zero).dx;
      final style = styleAt(i);
      void put(TextPainter p, double dy) => p.paint(canvas, Offset(x, foot - p.computeDistanceToActualBaseline(TextBaseline.alphabetic) + dy));
      void fading(String s, double alpha, double dy) {
        final p = lay(s, style, alpha);
        put(p, dy);
        p.dispose();
      }

      if (char == was) {
        put(figures.of(char, style, () => lay(char, style)), 0);
        continue;
      }
      final wait = (turning++ * .07).clamp(0.0, .3);
      final p = Pace.arrive.transform(((clock.value - wait) / (1 - wait)).clamp(0.0, 1.0));
      final way = (more ? 1 : -1) * whole.height * .72;
      fading(char, p.clamp(0.0, 1.0), way * (1 - p));
      if (was.isNotEmpty && p < 1) fading(was, (1 - p * 1.6).clamp(0.0, 1.0), -way * p);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FigureReel old) => old.from != from || old.parts != parts || old.clock != clock;
}
