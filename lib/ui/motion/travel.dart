import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import 'lifted.dart';
import 'light.dart';
import 'pace.dart';
import 'passage.dart';
import 'trace.dart';

/// **Travel.** One mark among many: put a [TravelScope] round a list and a [TravelMark] round each thing that can be
/// chosen in it. When the choice changes, the mark's ground moves from the old one to the new. Its leading edge goes
/// first and the other follows, so it draws out on the way and closes up as it lands.
///
/// At rest the chosen thing paints its own ground and nothing ticks. While it travels the scope paints it, beneath
/// everything in the list, wherever scrolling has put the two ends. The list is a finished picture meanwhile: only the
/// ground is painted on the way.
class TravelScope extends StatefulWidget {
  const TravelScope({super.key, required this.child, this.ms = Pace.large, this.axis = Axis.vertical, this.over = false});
  final Widget child;

  /// Drawn over the list on its way instead of beneath it: a mark that is only an edge, in a list with grounds of its own.
  final bool over;
  final int ms;
  final Axis axis;

  @override
  State<TravelScope> createState() => _TravelScopeState();
}

class _TravelScopeState extends State<TravelScope> with SingleTickerProviderStateMixin {
  late final _trip = _Trip(this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _trip.length = Pace.time(context, widget.ms);
  }

  @override
  void dispose() {
    _trip.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _TripScope(
    trip: _trip,
    child: _Beneath(trip: _trip, axis: widget.axis, over: widget.over, child: Apart(child: widget.child)),
  );
}

class _TripScope extends InheritedWidget {
  const _TripScope({required this.trip, required super.child});
  final _Trip trip;

  @override
  bool updateShouldNotify(_TripScope old) => trip != old.trip;
}

/// Where the mark is, and where it is going.
class _Trip extends ChangeNotifier {
  _Trip(this.vsync);
  final TickerProvider vsync;
  Duration length = Duration.zero;
  AnimationController? _clock;
  _RenderTravelMark? holder;
  _RenderBeneath? ground;
  /// Where it set out from. Null while it travels: there was nowhere, and it comes on where it stands.
  Rect? _from;

  /// Where the mark was when its holder let go, until the end of that frame.
  Rect? _left;

  /// Where the holder was last seen standing, for one that is taken out of the list with everything round it.
  Rect? _last;
  void saw(_RenderTravelMark mark) {
    if (identical(mark, holder)) _last = _whereIs(mark);
  }

  bool get moving => _clock?.isAnimating ?? false;
  double get t => _clock?.value ?? 1;

  Rect? _whereIs(_RenderTravelMark? mark) {
    final under = ground;
    if (mark == null || under == null || !mark.attached || !under.attached || !mark.hasSize) return null;
    // A row that is just being taken out is told so when it is already loose: it no longer stands anywhere.
    RenderObject? at = mark;
    while (at != null && !identical(at, under)) {
      // Nor does one that a list has just moved, until it is laid out again.
      if (at.parentData case SliverMultiBoxAdaptorParentData(layoutOffset: null)) return null;
      at = at.parent;
    }
    if (at == null) return null;
    // Through any scale it is drawn at (a circle's rows are fitted a little larger).
    return MatrixUtils.transformRect(mark.getTransformTo(under), mark.box(Offset.zero & mark.size));
  }

  /// The mark as it is drawn now, on its way or not.
  Rect? get drawn {
    final to = _whereIs(holder);
    if (to == null || !moving) return to;
    if (_from == null) return to.inflate(5 * (1 - Pace.arrive.transform(t)));
    return _between(_from!, to, t);
  }

  double get light => moving && _from == null ? Pace.arrive.transform(t) : 1;

  /// [chosen] just now, where false is a mark that scrolled back in.
  void take(_RenderTravelMark mark, {required bool chosen}) {
    if (identical(holder, mark)) return;
    final from = drawn ?? _left;
    _left = null;
    final before = holder;
    holder = mark;
    before?.markNeedsPaint();
    if ((from == null && !chosen) || length == Duration.zero) {
      _clock?.value = 1;
      return;
    }
    _from = from;
    (_clock ??= AnimationController(vsync: vsync)
          ..addListener(notifyListeners)
          ..addStatusListener((s) {
            if (s == AnimationStatus.completed) holder?.markNeedsPaint();
          }))
        .land(length, from: 0, at: from == null ? Pace.landed : Pace.landing(Pace.follow, _far(from, _whereIs(mark))));
    notifyListeners();
    mark.markNeedsPaint();
  }

  /// How far one of its edges has to go.
  static double _far(Rect a, Rect? b) => b == null
      ? 1000
      : [a.left - b.left, a.top - b.top, a.right - b.right, a.bottom - b.bottom].map((d) => d.abs()).reduce(math.max);

  void let(_RenderTravelMark mark) {
    if (!identical(holder, mark)) return;
    _left = drawn ?? _last;
    _last = null;
    holder = null;
    // Nothing else was chosen in this frame: the mark is simply gone.
    SchedulerBinding.instance.addPostFrameCallback((_) => _left = null);
  }

  Rect _between(Rect a, Rect b, double t) {
    final lead = Pace.arrive.transform(t), tail = Pace.follow.transform(t);
    final vertical = ground?.axis == Axis.vertical;
    double at(double from, double to, bool first) => from + (to - from) * (first ? lead : tail);
    if (vertical) {
      final down = b.top >= a.top;
      var top = at(a.top, b.top, !down), bottom = at(a.bottom, b.bottom, down);
      // A long way is not one long bar: it draws out by no more than its own height again.
      final most = math.max(a.height, b.height) * 1.9;
      if (bottom - top > most) down ? top = bottom - most : bottom = top + most;
      return Rect.fromLTRB(at(a.left, b.left, true), top, at(a.right, b.right, true), bottom);
    }
    final right = b.left >= a.left;
    var start = at(a.left, b.left, !right), end = at(a.right, b.right, right);
    final most = math.max(a.width, b.width) * 1.9;
    if (end - start > most) right ? start = end - most : end = start + most;
    return Rect.fromLTRB(start, at(a.top, b.top, true), end, at(a.bottom, b.bottom, true));
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }
}

class _Beneath extends SingleChildRenderObjectWidget {
  const _Beneath({required this.trip, required this.axis, required this.over, required super.child});
  final bool over;
  final _Trip trip;
  final Axis axis;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderBeneath(trip, axis, over);

  @override
  void updateRenderObject(BuildContext context, _RenderBeneath renderObject) => renderObject
    ..axis = axis
    ..over = over;
}

class _RenderBeneath extends RenderProxyBox with Layered {
  _RenderBeneath(this._trip, this.axis, this.over) {
    _trip.ground = this;
  }

  Axis axis;
  bool over;
  final _Trip _trip;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _trip.addListener(_moved);
  }

  @override
  void detach() {
    _trip.removeListener(_moved);
    super.detach();
  }

  void _moved() {
    lifted = _trip.moving;
    (child as RenderApart?)?.lifted = _trip.moving;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (over) super.paint(context, offset);
    final holder = _trip.holder;
    if (_trip.moving && holder != null) {
      if (_trip.drawn case final at?) {
        final canvas = context.canvas;
        canvas.save();
        canvas.clipRect(offset & size);
        holder.drawGround(canvas, at.shift(offset), _trip.light);
        canvas.restore();
      }
    }
    if (!over) super.paint(context, offset);
  }
}

/// One of the things a [TravelScope]'s mark can be on. [color] and [radius] are the mark's ground; [inset] takes it in
/// from the child's own box. Without a scope above it the ground is painted in place.
class TravelMark extends SingleChildRenderObjectWidget implements HoverShaped {
  const TravelMark({super.key, required this.on, required this.color, this.radius = 0, this.inset = EdgeInsets.zero, this.border, this.line = 1, required super.child});
  final bool on;
  final Color color;
  final double radius;
  final EdgeInsets inset;
  final Color? border;

  /// How wide [border] is.
  final double line;

  /// The pointer's ground is this one's shape, on this one where it is here.
  @override
  double get hoverRadius => radius;
  @override
  EdgeInsets get hoverInset => inset;
  @override
  Color? get hoverGround => on && color.a > .35 ? color : null;

  static _Trip? _of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_TripScope>()?.trip;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTravelMark(_of(context), on, color, radius, inset, border, line);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) => (renderObject as _RenderTravelMark).show(_of(context), on, color, radius, inset, border, line);
}

class _RenderTravelMark extends RenderProxyBox {
  _RenderTravelMark(this._trip, this._on, this._color, this._radius, this._inset, this._border, this._line);
  _Trip? _trip;
  bool _on;
  Color _color;
  double _radius;
  EdgeInsets _inset;
  Color? _border;
  double _line;

  Rect box(Rect all) => _inset.deflateRect(all);

  void show(_Trip? trip, bool on, Color color, double radius, EdgeInsets inset, Color? border, double line) {
    if (!identical(trip, _trip)) {
      _trip?.let(this);
      _trip = trip;
      _on = false;
    }
    if (on != _on) {
      _on = on;
      if (attached) on ? _trip?.take(this, chosen: true) : _trip?.let(this);
      markNeedsPaint();
    }
    if (color == _color && radius == _radius && inset == _inset && border == _border && line == _line) return;
    _color = color;
    _radius = radius;
    _inset = inset;
    _border = border;
    _line = line;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    // A row moved whole into another list comes with the scope it left, which may be gone. [show] gives it its new one.
    if (_on && (_trip?.ground?.attached ?? false)) _trip!.take(this, chosen: false);
  }

  @override
  void detach() {
    _trip?.let(this);
    super.detach();
  }

  void drawGround(Canvas canvas, Rect at, [double light = 1]) {
    final shape = RRect.fromRectAndRadius(at, Radius.circular(math.min(_radius, at.shortestSide / 2)));
    if (_color.a > 0) canvas.drawRRect(shape, Paint()..color = _color.withValues(alpha: _color.a * light));
    if (_border case final edge?) {
      canvas.drawRRect(
        shape.deflate(_line / 2),
        Paint()
          ..color = edge.withValues(alpha: edge.a * light)
          ..style = PaintingStyle.stroke
          ..strokeWidth = _line,
      );
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final travelling = _trip != null && _trip!.moving && identical(_trip!.holder, this);
    if (_on && !travelling) {
      drawGround(context.canvas, box(offset & size));
      _trip?.saw(this);
    }
    super.paint(context, offset);
  }
}

/// **Travel**, over everything: [child] leaves where [from] stands, as the page it is on goes, and comes down where
/// [to] stands on the page under it (both [Leaving]), drawing a line of light behind it. What is sent is seen to
/// arrive, and what it comes down in ([Settled], [Lands]) waits for it. Where [to] is nowhere to be seen a moment later
/// it goes out where it is. The light is [color], or a circle's [hue].
void sendOver(BuildContext context, {required Object from, required Object to, Color? color, String? hue, required Widget child}) {
  final over = Overlay.maybeOf(context, rootOverlay: true), start = Places.standing(from);
  if (over == null || start == null || Pace.still(context)) return;
  Places.expect(to);
  late final OverlayEntry entry;
  final flight = _Flight(
    from: start,
    to: to,
    color: color,
    onOver: () => entry
      ..remove()
      ..dispose(),
    child: child,
  );
  entry = OverlayEntry(
    builder: (context) => Positioned.fill(
      child: IgnorePointer(
        child: ExcludeSemantics(child: hue == null ? flight : GlacierScope(attrs: {'hue': hue}, child: flight)),
      ),
    ),
  );
  over.insert(entry);
}

class _Flight extends StatefulWidget {
  const _Flight({required this.from, required this.to, required this.color, required this.onOver, required this.child});
  final Rect from;
  final Object to;
  final Color? color;

  /// It has come down, and the last of its light is gone.
  final VoidCallback onOver;
  final Widget child;

  /// On its way, and how long it is waited for at the other end: milliseconds.
  static const ms = 1150, patience = 700;

  /// The part of that it is in the air for: the rest is the light it lands with.
  static const air = .7;

  @override
  State<_Flight> createState() => _FlightState();
}

class _FlightState extends State<_Flight> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this, duration: const Duration(milliseconds: _Flight.ms));
  Rect? _to;
  Timer? _patience;
  bool _down = false, _lost = false;

  @override
  void initState() {
    super.initState();
    _clock.addListener(() {
      if (_clock.value >= _Flight.air) _land();
    });
    _clock.addStatusListener((s) {
      if (s == AnimationStatus.completed) widget.onOver();
    });
    _patience = Timer(const Duration(milliseconds: _Flight.patience), () {
      if (_to == null) setState(() => _lost = true);
    });
    _look();
  }

  void _land() {
    if (_down) return;
    _down = true;
    Places.here(widget.to);
  }

  void _look() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || _lost) return;
    final to = Places.standing(widget.to);
    // Not in the chat yet, or further up it than can be seen.
    if (to == null || !(Offset.zero & MediaQuery.sizeOf(context)).overlaps(to)) {
      WidgetsBinding.instance.scheduleFrame();
      return _look();
    }
    _patience?.cancel();
    setState(() => _to = to);
    unawaited(_clock.forward());
  });

  @override
  void dispose() {
    // Told once the frame it goes in is over: the card is not built again in the middle of it.
    if (!_down) WidgetsBinding.instance.addPostFrameCallback((_) => _land());
    _patience?.cancel();
    _clock.dispose();
    super.dispose();
  }

  static const _goes = Cubic(.5, 0, .3, 1);

  /// Where it is once [p] of the way is behind it: out in a bow, upward where it goes across the window and over the
  /// open middle where it goes up or down it, never past [view]'s edges, and into place.
  static Offset _at(Rect from, Rect to, double p, Size view) {
    final a = from.center, b = to.center, way = b - a, far = way.distance;
    if (far < 1) return b;
    final aside = Offset(-way.dy, way.dx) / far;
    final open = a.dx + b.dx > view.width ? -1 : 1;
    final side = aside.dx * open * way.dy.abs() - aside.dy * way.dx.abs() < 0 ? -1.0 : 1.0;
    final bow = (a + b) / 2 + aside * side * math.min(240.0, far * .6);
    final top = Offset(bow.dx.clamp(24.0, math.max(24.0, view.width - 24)), bow.dy.clamp(24.0, math.max(24.0, view.height - 24)));
    return a * ((1 - p) * (1 - p)) + top * (2 * p * (1 - p)) + b * (p * p);
  }

  @override
  Widget build(BuildContext context) {
    final from = widget.from, view = MediaQuery.sizeOf(context);
    final color = widget.color ?? context.tokens.colorOf('var(--hue, var(--app-ink))');
    final flight = AnimatedBuilder(
      animation: _clock,
      child: widget.child,
      builder: (context, child) {
        // The chat may move up under it: it comes down where its place is by then.
        final to = _to == null ? null : _to = Places.standing(widget.to) ?? _to;
        final p = to == null ? 0.0 : _goes.transform(math.min(1, _clock.value / _Flight.air));
        final at = to == null ? from.center : _at(from, to, p, view);
        final small = from.shortestSide, side = to == null ? small : small + (to.shortestSide - small) * p + 26 * math.sin(math.pi * p);
        return CustomPaint(
          painter: to == null ? null : _Wake(from, to, p, _clock.value, color),
          child: Stack(children: [
            // Down: the card's own is there.
            if (p < 1) Positioned.fromRect(rect: Rect.fromCenter(center: at, width: side, height: side), child: FittedBox(child: child)),
          ]),
        );
      },
    );
    return AnimatedOpacity(opacity: _lost ? 0 : 1, duration: const Duration(milliseconds: Pace.medium), onEnd: widget.onOver, child: flight);
  }
}

/// The line it leaves behind, which follows it in; and the ring it lands with.
class _Wake extends CustomPainter {
  _Wake(this.from, this.to, this.p, this.t, this.color);
  final Rect from, to;
  final double p, t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final tail = _FlightState._goes.transform((t / _Flight.air - .26).clamp(0.0, 1.0));
    const bits = 32;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < bits; i++) {
      final a = tail + (p - tail) * i / bits, b = tail + (p - tail) * (i + 1) / bits, near = (i + 1) / bits;
      pen
        ..strokeWidth = .6 + 2.4 * near
        ..color = color.withValues(alpha: color.a * near * near * .85);
      canvas.drawLine(_FlightState._at(from, to, a, size), _FlightState._at(from, to, b, size), pen);
    }
    final landed = (t - _Flight.air) / (1 - _Flight.air);
    if (landed <= 0) return;
    canvas.drawCircle(
      to.center,
      to.shortestSide * (.5 + 1.3 * Pace.arrive.transform(landed)),
      pen
        ..strokeWidth = 1.6 * (1 - landed) + .3
        ..color = color.withValues(alpha: color.a * .8 * (1 - landed)),
    );
  }

  @override
  bool shouldRepaint(_Wake old) => old.t != t || old.to != to;
}

/// Where something comes down that is on its way over everything ([sendOver] to [id]): its own picture of it is kept back
/// until it has.
class Lands extends StatelessWidget {
  const Lands({super.key, required this.id, required this.child});
  final Object id;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: Places.coming,
    child: Leaving(id: id, child: child),
    builder: (context, coming, child) => Opacity(opacity: coming.contains(id) ? 0 : 1, child: child),
  );
}

/// **Trace** and light, for what is waited for and then is so: a payment. Light runs along its edge while it is
/// [waiting], for as long as anyone would watch; once it is [done] the light closes round it and passes over it. One
/// that was done before it was seen is simply there.
class Settled extends StatefulWidget {
  const Settled({super.key, this.id, required this.waiting, required this.done, required this.color, required this.radius, required this.child});

  /// What it is known by where something may be on its way to it ([sendOver]): not settled before that is here.
  final Object? id;
  final bool waiting, done;
  final Color color;
  final double radius;
  final Widget child;

  /// How long the light runs at the most.
  static const patience = Duration(seconds: 20);

  @override
  State<Settled> createState() => _SettledState();
}

class _SettledState extends State<Settled> {
  Timer? _patience;
  bool _tired = false;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void didUpdateWidget(Settled old) {
    super.didUpdateWidget(old);
    if (widget.waiting != old.waiting) _wait();
  }

  void _wait() {
    _patience?.cancel();
    _patience = null;
    _tired = false;
    if (widget.waiting) {
      _patience = Timer(Settled.patience, () => setState(() => _tired = true));
    }
  }

  @override
  void dispose() {
    _patience?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: Places.coming,
    child: widget.child,
    builder: (context, coming, child) {
      final wait = coming.contains(widget.id), done = widget.done && !wait;
      return LightPass(
        value: done ? true : null,
        color: widget.color,
        radius: widget.radius,
        child: TraceBorder(
          state: done ? Trace.done : wait || widget.waiting && !_tired ? Trace.busy : Trace.none,
          color: widget.color,
          radius: widget.radius,
          child: child!,
        ),
      );
    },
  );
}
