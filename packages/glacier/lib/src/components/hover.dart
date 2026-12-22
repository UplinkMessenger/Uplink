import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../tokens/theme.dart';

/// The one answer to a pointer over anything that can be pressed: a ground the pointer carries. It comes up under the
/// first thing pointed at, and from there slides to its neighbour, front edge first, taking that one's shape. Away
/// from a neighbour it goes out where it was and comes up where the pointer is.
///
/// [GlacierPressable] has it already. Put it round anything else that answers a pointer and say when it is [on]; it
/// finds the shape and the ground of what it is round by itself ([HoverShape] says otherwise).
///
/// Nothing is built or laid out for it, and what it is over is not painted again: it is a layer of its own for as long
/// as it shows, and nothing runs once it has arrived. A finger never hovers, so a phone never has it.
class HoverGround extends StatefulWidget {
  const HoverGround({super.key, required this.on, required this.child});
  final bool on;
  final Widget child;

  /// How long so many milliseconds are here: none where stillness is asked for. The app says so in its own way.
  static Duration Function(BuildContext context, int ms) time = _time;
  static Duration _time(BuildContext context, int ms) =>
      GlacierTheme.of(context).reducedMotion || MediaQuery.maybeDisableAnimationsOf(context) == true || !TickerMode.valuesOf(context).enabled
          ? Duration.zero
          : Duration(milliseconds: ms);

  @override
  State<HoverGround> createState() => _HoverGroundState();
}

/// The shape [HoverGround] takes under it, where the box itself does not say: [radius] round the child's box taken in
/// by [inset] (or out, where it is negative). [HoverShape.none] is for something that answers in a way of its own.
class HoverShape extends SingleChildRenderObjectWidget {
  const HoverShape({super.key, required double this.radius, this.inset = EdgeInsets.zero, this.ground, required super.child});
  const HoverShape.none({super.key, required super.child}) : radius = null, inset = EdgeInsets.zero, ground = null;
  final double? radius;
  final EdgeInsets inset;

  /// What it lies on, where that is not the page and cannot be told: a picture, something painted.
  final Color? ground;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHoverShape(radius, inset, ground);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) => (renderObject as _RenderHoverShape)
    ..radius = radius
    ..inset = inset
    ..hoverGround = ground;
}

/// A render object that knows what shape a [HoverGround] over it has.
abstract interface class HoverShaped {
  /// In its own box; null for none at all.
  RRect? get hoverShape;
  Color? get hoverGround;
}

class _RenderHoverShape extends RenderProxyBox implements HoverShaped {
  _RenderHoverShape(this.radius, this.inset, this.hoverGround);
  double? radius;
  EdgeInsets inset;
  @override
  Color? hoverGround;

  @override
  RRect? get hoverShape {
    final r = radius;
    if (r == null) return null;
    final box = inset.deflateRect(Offset.zero & size);
    return RRect.fromRectAndRadius(box, Radius.circular(math.min(r, box.shortestSide / 2)));
  }
}

class _HoverGroundState extends State<HoverGround> with TickerProviderStateMixin {
  static const _in = 240, _hold = 80, _out = 170, _go = 300;
  static const Curve _lead = Cubic(.16, 1, .3, 1), _follow = Cubic(.5, .05, .15, 1);

  /// Who had it last: the one it is carried from.
  static _HoverGroundState? _last;

  /// How much of it there is, and how far it has come from the one before.
  AnimationController? _light, _way;
  RRect? _from;

  /// The one it is on its way from, while a part of it is still over that one's own ground.
  _HoverGroundState? _source;

  /// The one it was given to, for as long as this one still draws the part over its own ground.
  _HoverGroundState? _to;

  _RenderHover? get _box => mounted ? context.findRenderObject() as _RenderHover? : null;

  double get _shown {
    final c = _light;
    if (c == null) return 0;
    if (c.status == AnimationStatus.reverse) return Curves.easeOut.transform((c.value * (_hold + _out) / _out).clamp(0.0, 1.0));
    return _lead.transform(c.value);
  }

  bool get _moving => _from != null && (_way?.isAnimating ?? false);

  @override
  void initState() {
    super.initState();
    if (widget.on) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.on) _enter();
      });
    }
  }

  @override
  void didUpdateWidget(HoverGround old) {
    super.didUpdateWidget(old);
    if (widget.on != old.on) widget.on ? _enter() : _leave();
  }

  void _enter() {
    final box = _box;
    if (box == null || !box.hasSize) return;
    final last = _last, mine = box.find();
    _last = this;
    _drop();
    if (mine == null) {
      _light?.value = 0;
      return;
    }
    final light = _light ??= AnimationController(vsync: this)
      ..addListener(_draw)
      ..addStatusListener(_settle);
    final time = HoverGround.time(context, _go);
    if (time == Duration.zero) {
      _from = null;
      light.value = 1;
      return _draw();
    }
    light
      ..duration = HoverGround.time(context, _in)
      ..reverseDuration = HoverGround.time(context, _hold + _out);
    final there = last == null || identical(last, this) || last._shown < .15 ? null : last._box;
    final was = there == null ? null : there.find();
    if (last != null && there != null && was != null && _beside(there.onScreen(was.$1.outerRect), box.onScreen(mine.$1.outerRect))) {
      _from = _brought(last._at(was.$1), there, box);
      (_way ??= AnimationController(vsync: this)
            ..addListener(_draw)
            ..addStatusListener(_settle))
          .duration = time;
      last._give(this, own: was.$2 != null);
      light.value = 1;
      _way!.forward(from: 0);
    } else {
      _from = null;
      light.forward();
    }
    _draw();
  }

  void _leave() {
    final light = _light;
    if (light == null || _to != null || light.value == 0) return;
    if (HoverGround.time(context, _out) == Duration.zero) {
      light.value = 0;
      return _settle(AnimationStatus.dismissed);
    }
    light.reverse();
  }

  /// It goes to [to] from here. The part of it over [own] ground of this one is drawn here until it has gone.
  void _give(_HoverGroundState to, {required bool own}) {
    _drop();
    _way?.stop();
    _from = null;
    _light?.value = 0;
    if (!own) return _draw();
    _to = to;
    to._source = this;
  }

  void _drop() {
    final source = _source;
    _source = null;
    if (source != null && identical(source._to, this)) {
      source._to = null;
      source._draw();
    }
    final to = _to;
    _to = null;
    if (to != null && identical(to._source, this)) to._source = null;
  }

  void _settle(AnimationStatus s) {
    if (s.isAnimating) return;
    if (!(_way?.isAnimating ?? false)) _drop();
    if (_light?.status == AnimationStatus.dismissed && identical(_last, this)) _last = null;
    _draw();
  }

  void _draw() {
    _box?.show(_to != null || _shown > 0);
    if (_source != null) _source!._box?.show(true);
  }

  @override
  void dispose() {
    if (identical(_last, this)) _last = null;
    _drop();
    _light?.dispose();
    _way?.dispose();
    super.dispose();
  }

  /// Side by side or one above the other, and of a kind: near enough for one ground to go from the one to the other.
  static bool _beside(Rect a, Rect b) {
    const near = 16.0, over = -6.0;
    bool alike(double a, double b) => math.max(a, b) <= math.min(a, b) * 1.6;
    double shared(double a0, double a1, double b0, double b1) => (math.min(a1, b1) - math.max(a0, b0)) / math.max(1, math.min(a1 - a0, b1 - b0));
    final x = math.max(a.left, b.left) - math.min(a.right, b.right), y = math.max(a.top, b.top) - math.min(a.bottom, b.bottom);
    if (x > over && x <= near) return alike(a.height, b.height) && shared(a.top, a.bottom, b.top, b.bottom) > .6;
    if (y > over && y <= near) return alike(a.width, b.width) && shared(a.left, a.right, b.left, b.right) > .6;
    return false;
  }

  static RRect _brought(RRect r, _RenderHover from, _RenderHover to) {
    final at = Rect.fromPoints(to.globalToLocal(from.localToGlobal(r.outerRect.topLeft)), to.globalToLocal(from.localToGlobal(r.outerRect.bottomRight)));
    return RRect.fromRectAndCorners(at, topLeft: r.tlRadius, topRight: r.trRadius, bottomLeft: r.blRadius, bottomRight: r.brRadius);
  }

  /// Where it is drawn now, on its way to [shape].
  RRect _at(RRect shape) {
    final from = _from, way = _way;
    if (from == null || way == null || !way.isAnimating) {
      final short = (1 - _shown) * math.min(4.0, shape.shortestSide * .08);
      return _light?.status == AnimationStatus.reverse || short <= 0 ? shape : shape.deflate(short);
    }
    final lead = _lead.transform(way.value), follow = _follow.transform(way.value);
    double edge(double a, double b, bool first) => ui.lerpDouble(a, b, first ? lead : follow)!;
    Radius corner(Radius a, Radius b) => Radius.lerp(a, b, lead)!;
    return RRect.fromLTRBAndCorners(
      edge(from.left, shape.left, shape.left < from.left),
      edge(from.top, shape.top, shape.top < from.top),
      edge(from.right, shape.right, shape.right > from.right),
      edge(from.bottom, shape.bottom, shape.bottom > from.bottom),
      topLeft: corner(from.tlRadius, shape.tlRadius),
      topRight: corner(from.trRadius, shape.trRadius),
      bottomLeft: corner(from.blRadius, shape.blRadius),
      bottomRight: corner(from.brRadius, shape.brRadius),
    );
  }

  @override
  Widget build(BuildContext context) =>
      _Hover(state: this, ink: GlacierTheme.of(context).color('glacier-text'), direction: Directionality.maybeOf(context) ?? TextDirection.ltr, child: widget.child);
}

class _Hover extends SingleChildRenderObjectWidget {
  const _Hover({required this.state, required this.ink, required this.direction, required super.child});
  final _HoverGroundState state;
  final Color ink;
  final TextDirection direction;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHover(state, ink, direction);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) => (renderObject as _RenderHover)
    ..ink = ink
    ..direction = direction;
}

class _RenderHover extends RenderProxyBox {
  _RenderHover(this.state, this._ink, this.direction);
  final _HoverGroundState state;
  TextDirection direction;
  Color _ink;
  set ink(Color to) {
    if (to == _ink) return;
    _ink = to;
    if (_shows) markNeedsPaint();
  }

  bool _shows = false;
  final _layer = LayerHandle<OffsetLayer>();

  @override
  bool get alwaysNeedsCompositing => _shows;

  /// Draws it again; [on] is whether there is any of it.
  void show(bool on) {
    if (on != _shows) {
      _shows = on;
      markNeedsCompositingBitsUpdate();
      markNeedsPaint();
    } else if (on && (_layer.layer?.attached ?? false)) {
      _picture(_layer.layer!);
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    if (!_shows) {
      _layer.layer = null;
      return;
    }
    final layer = _layer.layer ??= OffsetLayer();
    layer.offset = offset;
    _picture(layer);
    context.addLayer(layer);
  }

  void _picture(OffsetLayer layer) {
    layer.removeAllChildren();
    final recorder = ui.PictureRecorder();
    final reach = _wash(Canvas(recorder));
    layer.append(PictureLayer(reach.inflate(1))..picture = recorder.endRecording());
  }

  Rect onScreen(Rect r) => MatrixUtils.transformRect(getTransformTo(null), r);

  @override
  void detach() {
    super.detach();
    _layer.layer = null;
  }

  @override
  void dispose() {
    _layer.layer = null;
    super.dispose();
  }

  /// The wash over [ground], or over the page where there is none: always toward the other end, so it is seen on a
  /// white button as on the dark.
  Color _tone(Color? ground) {
    if (ground == null) return _ink.withValues(alpha: _ink.computeLuminance() > .5 ? .1 : .07);
    return ground.computeLuminance() > .4 ? const Color(0xFF000000).withValues(alpha: .13) : const Color(0xFFFFFFFF).withValues(alpha: .11);
  }

  Rect _wash(Canvas canvas) {
    final found = find();
    if (found == null) return Rect.zero;
    final (shape, ground) = found;
    void draw(Path path, Color color, double light) => canvas.drawPath(path, Paint()..color = color.withValues(alpha: color.a * light));
    // What is left of it here, on its way to another: that one draws the rest.
    if (state._to case final to?) {
      final there = to._box, theirs = there?.find();
      if (there == null || theirs == null) return Rect.zero;
      final now = _HoverGroundState._brought(to._at(theirs.$1), there, this);
      draw(Path.combine(PathOperation.intersect, Path()..addRRect(shape), Path()..addRRect(now)), _tone(ground), to._shown);
      return shape.outerRect;
    }
    final light = state._shown, at = state._at(shape), source = state._source?._box, left = source?.find();
    if (!state._moving || (ground == null && left == null)) {
      final color = _tone(ground);
      canvas.drawRRect(at, Paint()..color = color.withValues(alpha: color.a * light));
      return at.outerRect;
    }
    final all = Path()..addRRect(at), mine = Path()..addRRect(shape);
    var rest = Path.combine(PathOperation.difference, all, mine);
    if (source != null && left != null) rest = Path.combine(PathOperation.difference, rest, Path()..addRRect(_HoverGroundState._brought(left.$1, source, this)));
    draw(Path.combine(PathOperation.intersect, all, mine), _tone(ground), light);
    draw(rest, _tone(null), light);
    return at.outerRect;
  }

  /// The shape of what is under it, in its own box, and that one's ground where it has one. The first thing down the
  /// tree that has a shape and is most of it: a button's pill, the round inside an icon's larger target. Null for
  /// something that asked for none. Without any, it is the box itself; round a bare word, a little more.
  (RRect, Color?)? find() {
    final whole = size.width * size.height;
    (RRect, Color?)? got;
    var none = false, left = 80;
    void look(RenderObject at) {
      if (got != null || none || left-- <= 0) return;
      if (at is RenderBox && at.hasSize) {
        final (RRect, Color?)? it = switch (at) {
          HoverShaped() => switch ((at as HoverShaped).hoverShape) {
            null => null,
            final shape => (shape, (at as HoverShaped).hoverGround),
          },
          RenderDecoratedBox() => _decorated(at),
          RenderClipRRect() => (at.borderRadius.resolve(direction).toRRect(Offset.zero & at.size), null),
          RenderClipOval() => (RRect.fromRectAndRadius(Offset.zero & at.size, Radius.circular(at.size.shortestSide / 2)), null),
          _ => null,
        };
        if (at is HoverShaped && it == null) {
          none = true;
          return;
        }
        if (it != null && (at is HoverShaped || at.size.width * at.size.height >= whole * .4)) {
          final to = MatrixUtils.transformRect(at.getTransformTo(this), it.$1.outerRect), r = it.$1;
          got = (RRect.fromRectAndCorners(to, topLeft: r.tlRadius, topRight: r.trRadius, bottomLeft: r.blRadius, bottomRight: r.brRadius), it.$2);
          return;
        }
      }
      at.visitChildren(look);
    }

    if (child case final inner?) look(inner);
    if (none) return null;
    if (got != null) return got;
    final box = Offset.zero & size, word = size.height <= 28;
    return (RRect.fromRectAndRadius(word ? Rect.fromLTRB(-6, -3, size.width + 6, size.height + 3) : box, Radius.circular(word ? 7 : 8)), null);
  }

  (RRect, Color?)? _decorated(RenderDecoratedBox at) {
    final box = Offset.zero & at.size, under = at.position == DecorationPosition.background;
    Color? solid(Color? c) => under && c != null && c.a > .35 ? c : null;
    switch (at.decoration) {
      case final BoxDecoration d:
        if (d.color == null && d.border == null && d.borderRadius == null && d.gradient == null && d.image == null && d.boxShadow == null && d.shape == BoxShape.rectangle) return null;
        final ground = solid(d.gradient?.colors.first ?? d.color) ?? (d.image != null ? const Color(0xFF000000) : null);
        if (d.shape == BoxShape.circle) {
          final side = at.size.shortestSide;
          return (RRect.fromRectAndRadius(Rect.fromCenter(center: box.center, width: side, height: side), Radius.circular(side / 2)), ground);
        }
        return ((d.borderRadius ?? BorderRadius.zero).resolve(direction).toRRect(box).scaleRadii(), ground);
      case final ShapeDecoration d:
        final shape = d.shape, ground = solid(d.gradient?.colors.first ?? d.color);
        final radius = shape is RoundedRectangleBorder ? shape.borderRadius.resolve(direction) : shape is RoundedSuperellipseBorder ? shape.borderRadius.resolve(direction) : null;
        return (radius == null ? RRect.fromRectAndRadius(box, Radius.circular(box.shortestSide / 2)) : radius.toRRect(box).scaleRadii(), ground);
      default:
        return null;
    }
  }
}
