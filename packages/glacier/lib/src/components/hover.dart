import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../tokens/overrides.dart';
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

  /// Where the ground of [one] is on the screen, and how much of it there is: null where none of it is on its own.
  @visibleForTesting
  static ({Rect rect, double light})? shown(Element one) {
    final state = (one as StatefulElement).state as _HoverGroundState, box = state._box, found = box?._found;
    if (box == null || found == null || state._shown <= 0) return null;
    return (rect: box.onScreen(state._at(found.$1).outerRect), light: state._shown);
  }

  @override
  State<HoverGround> createState() => _HoverGroundState();
}

/// What a [HoverGround] round this one is told, where the box does not say it: its corners, [radius], the box taken in by
/// [inset] (or out, where it is negative), and the [ground] it is painted in. [HoverShape.none] is for something that
/// answers a pointer in a way of its own: a row that is chosen by being pointed at.
class HoverShape extends StatelessWidget implements HoverShaped {
  const HoverShape({super.key, required double this.radius, this.inset = EdgeInsets.zero, this.ground, required this.child});
  const HoverShape.none({super.key, required this.child}) : radius = null, inset = EdgeInsets.zero, ground = null;
  final double? radius;
  final EdgeInsets inset;
  final Color? ground;
  final Widget child;

  @override
  double? get hoverRadius => radius;
  @override
  EdgeInsets get hoverInset => inset;
  @override
  Color? get hoverGround => ground;

  @override
  Widget build(BuildContext context) => child;
}

/// A widget that says what shape a [HoverGround] round it has: see [HoverShape].
abstract mixin class HoverShaped {
  /// Null for none at all.
  double? get hoverRadius;
  EdgeInsets get hoverInset => EdgeInsets.zero;
  Color? get hoverGround => null;
}

class _HoverGroundState extends State<HoverGround> with TickerProviderStateMixin {
  static const _in = 240, _hold = 80, _out = 170, _go = 300;
  static const Curve _lead = Cubic(.16, 1, .3, 1), _follow = Cubic(.5, .05, .15, 1), _hurry = Cubic(.3, .3, .15, 1);

  /// How long so many milliseconds are here: none where stillness is asked for ([LiquidMotion.off], which the app says
  /// for its own reasons too), or behind a page.
  Duration _time(int ms) => _still || !TickerMode.valuesOf(context).enabled ? Duration.zero : Duration(milliseconds: ms);

  bool get _still =>
      GlacierTheme.maybeOf(context)?.reducedMotion != false || MediaQuery.maybeDisableAnimationsOf(context) == true || GlacierOverrides.maybeOf(context)?.liquid == LiquidMotion.off;

  /// Who had it last: the one it is carried from.
  static _HoverGroundState? _last;

  /// How much of it there is, and how far it has come from the one before.
  AnimationController? _light, _way;
  RRect? _from;

  /// The one it is on its way from, while a part of it is still over that one's own ground.
  _HoverGroundState? _source;

  /// The one it was given to, for as long as this one still draws the part over its own ground.
  _HoverGroundState? _to;

  /// What it lies on: the nearest ground behind it that is one, for a wash that is seen there. Null for the page.
  Color? _page;
  Color? _under() {
    Color? found;
    context.visitAncestorElements((at) {
      final color = switch (at.widget) {
        HoverShaped(:final hoverGround?) => hoverGround,
        ColoredBox(:final color) => color,
        DecoratedBox(decoration: BoxDecoration(:final gradient?)) => gradient.colors.first,
        DecoratedBox(decoration: BoxDecoration(:final color?)) => color,
        DecoratedBox(decoration: ShapeDecoration(:final color?)) => color,
        _ => null,
      };
      if (color == null || color.a < .6) return true;
      found = color;
      return false;
    });
    return found;
  }

  /// Its place on the page, while it has one.
  _RenderHover? _box;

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
    final last = _last, mine = box.look();
    if (mine == null) return;
    _last = this;
    _page = _under();
    _drop();
    final light = _light ??= AnimationController(vsync: this)
      ..addListener(_draw)
      ..addStatusListener(_settle);
    final time = _time(_go);
    if (time == Duration.zero) {
      _from = null;
      light.value = 1;
      return _draw();
    }
    light
      ..duration = _time(_in)
      ..reverseDuration = _time(_hold + _out);
    final there = last == null || identical(last, this) || last._shown < .15 ? null : last._box;
    final was = there?.look();
    if (last != null && there != null && was != null && _beside(there.onScreen(was.$1.outerRect), box.onScreen(mine.$1.outerRect))) {
      _from = _brought(last._at(was.$1), there, box);
      (_way ??= AnimationController(vsync: this)
            ..addListener(_draw)
            ..addStatusListener(_settle))
          .duration = time;
      // Whole before the way begins: the end of its coming up would let go of the one before.
      light.value = 1;
      _way!.forward(from: 0);
      last._give(this, own: was.$2 != null);
    } else {
      _from = null;
      last?._yield();
      light.forward();
    }
    _draw();
  }

  void _leave() {
    final light = _light;
    if (light == null || _to != null || light.value == 0) return;
    if (_time(_out) == Duration.zero) {
      light.value = 0;
      return _settle(AnimationStatus.dismissed);
    }
    light.reverse();
  }

  /// Another has come up where the pointer is: this one waits for nothing more, and goes sooner.
  void _yield() {
    final light = _light;
    if (light == null || widget.on || light.value == 0) return;
    light
      ..reverseDuration = _time((_hold + _out) ~/ 2)
      ..value = math.min(light.value, _out / (_hold + _out))
      ..reverse();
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

  /// Side by side or one above the other, and of a kind: near enough for one ground to go from the one to the other. A
  /// quick hand misses some rows of a list, so between two that are just alike it goes over a few.
  static bool _beside(Rect a, Rect b) {
    bool alike(double a, double b, double by) => math.max(a, b) <= math.min(a, b) * by;
    double shared(double a0, double a1, double b0, double b1) => (math.min(a1, b1) - math.max(a0, b0)) / math.max(1, math.min(a1 - a0, b1 - b0));
    bool near(double gap, double a, double b, double wideA, double wideB, double shared) =>
        gap > -6 && shared > .6 && alike(wideA, wideB, 1.6) && (gap <= 16 || (gap <= math.min(130, math.min(a, b) * 1.6) && alike(a, b, 1.3) && alike(wideA, wideB, 1.15) && shared > .9));
    final x = math.max(a.left, b.left) - math.min(a.right, b.right), y = math.max(a.top, b.top) - math.min(a.bottom, b.bottom);
    return near(x, a.width, b.width, a.height, b.height, shared(a.top, a.bottom, b.top, b.bottom)) || near(y, a.height, b.height, a.width, b.width, shared(a.left, a.right, b.left, b.right));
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
    // The back edge comes after; on a longer way sooner, so it is never drawn out over half a list.
    final gone = from.center - shape.center, far = gone.dx.abs() > shape.width * 1.5 || gone.dy.abs() > shape.height * 1.5;
    final lead = _lead.transform(way.value), follow = (far ? _hurry : _follow).transform(way.value);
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
      _Hover(state: this, ink: GlacierTheme.maybeOf(context)?.color('glacier-text') ?? const Color(0xFFFFFFFF), direction: Directionality.maybeOf(context) ?? TextDirection.ltr, child: widget.child);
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
    look();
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
  void attach(PipelineOwner owner) {
    super.attach(owner);
    state._box = this;
  }

  @override
  void detach() {
    super.detach();
    _layer.layer = null;
    if (identical(state._box, this)) state._box = null;
  }

  @override
  void dispose() {
    _layer.layer = null;
    super.dispose();
  }

  /// The wash over [ground], or over what it lies on where there is none: light on the dark and dark on the light, and
  /// more of it on a solid button, which stands out against its page already.
  Color _tone(Color? ground) {
    final dark = _ink.computeLuminance() > .5, on = ground ?? state._page;
    final light = on == null ? !dark : on.computeLuminance() > .4;
    if (light == dark) return light ? const Color(0x17000000) : const Color(0x17FFFFFF);
    return light ? const Color(0x09000000) : const Color(0x0DFFFFFF);
  }

  Rect _wash(Canvas canvas) {
    final found = _found;
    if (found == null) return Rect.zero;
    final (shape, ground) = found;
    void draw(Path path, Color color, double light) => canvas.drawPath(path, Paint()..color = color.withValues(alpha: color.a * light));
    // What is left of it here, on its way to another: that one draws the rest.
    if (state._to case final to?) {
      final there = to._box, theirs = there?._found;
      if (there == null || theirs == null) return Rect.zero;
      final now = _HoverGroundState._brought(to._at(theirs.$1), there, this);
      draw(Path.combine(PathOperation.intersect, Path()..addRRect(shape), Path()..addRRect(now)), _tone(ground), to._shown);
      return shape.outerRect;
    }
    final light = state._shown, at = state._at(shape), source = state._source?._box, left = source?._found;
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

  /// The shape of what is under it, in its own box, and that one's ground where it has one. As it was last looked for:
  /// when the pointer came, and whenever what is under it is painted again.
  (RRect, Color?)? _found;
  (RRect, Color?)? look() => _found = _find();

  /// The first thing down the tree that has a shape and is most of it: a button's pill, the round inside an icon's
  /// larger target. Null for something that asked for none. Without any, it is the box itself, and round a bare word, or
  /// beside a line whose words reach its sides, a little more.
  (RRect, Color?)? _find() {
    var least = size.width * size.height * .3, none = false;
    RRect? shape;
    Color? ground;
    void look(Element at) {
      if (none || (shape != null && ground != null)) return;
      final box = at.renderObject;
      // Nothing in a small part of it is the shape of the whole.
      if (box is RenderBox && (!box.hasSize || box.size.width * box.size.height < least)) return;
      if (box is RenderBox) {
        final (RRect?, Color?) it = switch (at.widget) {
          HoverShaped(:final hoverRadius?, :final hoverInset, :final hoverGround) => (_corners(hoverInset.deflateRect(Offset.zero & box.size), hoverRadius), hoverGround),
          DecoratedBox(:final decoration, :final position) => _decorated(decoration, position == DecorationPosition.background, box.size),
          ClipRRect(:final borderRadius) => (borderRadius.resolve(direction).toRRect(Offset.zero & box.size).scaleRadii(), null),
          ClipOval() => (_round(box.size), null),
          ColoredBox(:final color) when color.a > .35 => (RRect.fromRectAndRadius(Offset.zero & box.size, Radius.zero), color),
          // A picture is taken for dark.
          RawImage() || Texture() => (null, const Color(0xFF000000)),
          _ => (null, null),
        };
        if (at.widget case HoverShaped(hoverRadius: null) when shape == null) {
          none = true;
          return;
        }
        if (it.$1 case final r? when shape == null) {
          final to = MatrixUtils.transformRect(box.getTransformTo(this), r.outerRect);
          shape = RRect.fromRectAndCorners(to, topLeft: r.tlRadius, topRight: r.trRadius, bottomLeft: r.blRadius, bottomRight: r.brRadius);
          least = to.width * to.height * .6;
        }
        if (shape != null) ground ??= it.$2;
      }
      // What a portal shows is not in here.
      var first = true;
      at.visitChildren((child) {
        if (first || at.widget is! OverlayPortal) look(child);
        first = false;
      });
    }

    (state.context as Element).visitChildren(look);
    if (none) return null;
    if (shape != null) return (shape!, ground);
    final word = size.height <= 28, wide = word || (size.height <= 56 && _full()) ? 6.0 : 0.0, high = word ? 3.0 : 0.0;
    return (RRect.fromRectAndRadius(Rect.fromLTRB(-wide, -high, size.width + wide, size.height + high), Radius.circular(word ? 7 : 8)), ground);
  }

  /// Whether words in it reach one of its sides, with no room of its own there.
  bool _full() {
    var full = false;
    void look(RenderObject at) {
      if (full) return;
      if (at is RenderParagraph && at.hasSize) {
        final words = MatrixUtils.transformRect(at.getTransformTo(this), Offset.zero & at.size);
        full = words.left < 3 || words.right > size.width - 3;
      }
      at.visitChildren(look);
    }

    visitChildren(look);
    return full;
  }

  static RRect _corners(Rect box, double radius) => RRect.fromRectAndRadius(box, Radius.circular(math.min(radius, box.shortestSide / 2)));
  static RRect _round(Size size) {
    final side = size.shortestSide;
    return _corners(Rect.fromCenter(center: size.center(Offset.zero), width: side, height: side), side);
  }

  (RRect?, Color?) _decorated(Decoration decoration, bool under, Size size) {
    final box = Offset.zero & size;
    Color? solid(Color? c) => under && c != null && c.a > .35 ? c : null;
    switch (decoration) {
      case final BoxDecoration d:
        if (d.color == null && d.border == null && d.borderRadius == null && d.gradient == null && d.image == null && d.boxShadow == null && d.shape == BoxShape.rectangle) return (null, null);
        final ground = d.image != null ? const Color(0xFF000000) : solid(d.gradient?.colors.first ?? d.color);
        return (d.shape == BoxShape.circle ? _round(size) : (d.borderRadius ?? BorderRadius.zero).resolve(direction).toRRect(box).scaleRadii(), ground);
      case final ShapeDecoration d:
        final corners = switch (d.shape) {
          RoundedRectangleBorder(:final borderRadius) => borderRadius,
          RoundedSuperellipseBorder(:final borderRadius) => borderRadius,
          _ => null,
        };
        return (corners == null ? _corners(box, box.shortestSide) : corners.resolve(direction).toRRect(box).scaleRadii(), solid(d.gradient?.colors.first ?? d.color));
      default:
        return (null, null);
    }
  }
}
