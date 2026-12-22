import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'motion.dart';

/// One thing drawn as far as [clock] has brought it: faded, a little short of its place and a little small, and with
/// [room] taking only that much of its own height (or width). The clock moves layout and paint alone, so nothing is
/// built again on the way, and at rest it is exactly its child: the same constraints, the same size, no layers.
class Fold extends SingleChildRenderObjectWidget {
  const Fold({
    super.key,
    required this.clock,
    this.going = false,
    this.from = Alignment.bottomCenter,
    this.room = false,
    this.axis = Axis.vertical,
    this.rise = 0,
    this.scale = 1,
    this.curve = Pace.arrive,
    this.fade = true,
    required super.child,
  });

  /// 1 where it stands, 0 where it is not there.
  final Animation<double> clock;

  /// It is on its way out: [clock] runs back, and it can no longer be pressed or read out.
  final bool going;
  final AlignmentGeometry from;
  final bool room;
  final Axis axis;
  final double rise, scale;
  final Curve curve;

  /// Off, it only moves.
  final bool fade;

  @override
  RenderFold createRenderObject(BuildContext context) => RenderFold(clock, going, from.resolve(Directionality.maybeOf(context) ?? TextDirection.ltr), room, axis, rise, scale, curve, fade);

  @override
  void updateRenderObject(BuildContext context, RenderFold renderObject) =>
      renderObject.show(clock, going, from.resolve(Directionality.maybeOf(context) ?? TextDirection.ltr), room, axis, rise, scale, curve, fade);
}

class RenderFold extends RenderBox with RenderObjectWithChildMixin<RenderBox>, Layered, Carried {
  RenderFold(this._clock, this._going, this._from, this._room, this._axis, this._rise, this._scale, this._curve, this._fade) : _moved = _going || _clock.value < 1 {
    lifted = _moved && !_room;
  }
  Animation<double> _clock;
  bool _going;
  Alignment _from;
  bool _room;
  Axis _axis;
  double _rise, _scale;
  Curve _curve;
  bool _fade;

  /// Whether it is on its way just now. One that only moves is carried; one whose room opens is laid out as it goes, so
  /// it is drawn again each time, through layers, with what is in it [Apart].
  bool _moved;

  void show(Animation<double> clock, bool going, Alignment from, bool room, Axis axis, double rise, double scale, Curve curve, bool fade) {
    if (!identical(clock, _clock)) {
      if (attached) _clock.removeListener(_tick);
      _clock = clock;
      if (attached) _clock.addListener(_tick);
      _tick();
    }
    if (going != _going) {
      _going = going;
      markNeedsSemanticsUpdate();
      _tick();
    }
    if (room != _room || axis != _axis) {
      _room = room;
      _axis = axis;
      lifted = _moved && !_room;
      markNeedsLayout();
    }
    if (from != _from || rise != _rise || scale != _scale || curve != _curve || fade != _fade) {
      _from = from;
      _rise = rise;
      _scale = scale;
      _curve = curve;
      _fade = fade;
      _tick();
    }
  }

  bool get _still => !_going && _clock.value >= 1;

  /// How much of it is there. Leaving runs the clock back, so its curve is turned round to start gently and go.
  double get shown => _still ? 1 : (_going ? 1 - Pace.leave.transform((1 - _clock.value).clamp(0.0, 1.0)) : _curve.transform(_clock.value.clamp(0.0, 1.0)));

  void _tick() {
    if (_moved == _still) {
      _moved = !_still;
      lifted = _moved && !_room;
      markNeedsCompositingBitsUpdate();
    }
    _room ? markNeedsLayout() : carried();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _clock.addListener(_tick);
    if (_moved == _still) _tick();
  }

  @override
  void detach() {
    _clock.removeListener(_tick);
    _layers.layer = null;
    _clip.layer = null;
    super.detach();
  }

  @override
  void dispose() {
    _layers.layer = null;
    _clip.layer = null;
    super.dispose();
  }

  // Layout: its child's, and with room as much of that as is there.

  double _part(Axis axis) => _room && axis == _axis ? shown.clamp(0.0, 1.0) : 1;
  Size _of(Size child) => Size(child.width * _part(Axis.horizontal), child.height * _part(Axis.vertical));

  @override
  double computeMinIntrinsicWidth(double height) => (child?.getMinIntrinsicWidth(height) ?? 0) * _part(Axis.horizontal);
  @override
  double computeMaxIntrinsicWidth(double height) => (child?.getMaxIntrinsicWidth(height) ?? 0) * _part(Axis.horizontal);
  @override
  double computeMinIntrinsicHeight(double width) => (child?.getMinIntrinsicHeight(width) ?? 0) * _part(Axis.vertical);
  @override
  double computeMaxIntrinsicHeight(double width) => (child?.getMaxIntrinsicHeight(width) ?? 0) * _part(Axis.vertical);

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final inner = child;
    return inner == null ? constraints.smallest : constraints.constrain(_of(inner.getDryLayout(constraints)));
  }

  @override
  double? computeDryBaseline(covariant BoxConstraints constraints, TextBaseline baseline) {
    final inner = child;
    final at = inner?.getDryBaseline(constraints, baseline);
    if (inner == null || at == null) return null;
    final whole = inner.getDryLayout(constraints);
    return at + _place(constraints.constrain(_of(whole)), whole).dy;
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) {
    final inner = child;
    final at = inner?.getDistanceToActualBaseline(baseline);
    return inner == null || at == null ? null : at + _place(size, inner.size).dy;
  }

  @override
  void performLayout() {
    final inner = child;
    if (inner == null) {
      size = constraints.smallest;
      return;
    }
    inner.layout(constraints, parentUsesSize: true);
    size = constraints.constrain(_of(inner.size));
  }

  /// Where the child stands in what room there is: pinned to the far edge, so it comes from behind the one it opens from.
  Offset _place(Size size, Size child) {
    if (!_room) return Offset.zero;
    return _axis == Axis.vertical ? Offset(0, (size.height - child.height) * (1 - _from.y) / 2) : Offset((size.width - child.width) * (1 - _from.x) / 2, 0);
  }

  Matrix4 _way(Size child) {
    final p = shown;
    final at = _place(size, child) + Offset(_from.x, _from.y) * (_rise * (1 - p));
    final small = _scale + (1 - _scale) * p;
    final about = _from.alongSize(child);
    return Matrix4.translationValues(at.dx + about.dx, at.dy + about.dy, 0)
      ..scaleByDouble(small, small, 1, 1)
      ..translateByDouble(-about.dx, -about.dy, 0, 1);
  }

  // Paint.

  final _layers = LayerHandle<OpacityLayer>();
  final _clip = LayerHandle<ClipRectLayer>();

  @override
  bool get alwaysNeedsCompositing => child != null && _moved && _fade;

  @override
  (Matrix4, double?) carry() => (child == null ? Matrix4.identity() : _way(child!.size), _fade ? shown : null);

  @override
  void paint(PaintingContext context, Offset offset) {
    final inner = child;
    if (inner == null) return;
    if (_still) {
      _layers.layer = null;
      _clip.layer = null;
      return context.paintChild(inner, offset);
    }
    if (lifted) return paintCarried(context, offset);
    final light = _fade ? (shown.clamp(0.0, 1.0) * 255).round() : 255;
    if (light == 0) return;
    void faded(PaintingContext context, Offset offset) {
      if (!_fade) {
        _layers.layer = null;
        context.pushTransform(needsCompositing, offset, _way(inner.size), (context, offset) => context.paintChild(inner, offset));
        return;
      }
      _layers.layer = context.pushOpacity(offset, light, (context, offset) => context.pushTransform(needsCompositing, offset, _way(inner.size), (context, offset) => context.paintChild(inner, offset)), oldLayer: _layers.layer);
    }

    _clip.layer = context.pushClipRect(needsCompositing, offset, Offset.zero & size, faded, oldLayer: _clip.layer);
  }

  @override
  void applyPaintTransform(covariant RenderObject child, Matrix4 transform) {
    if (!_still) transform.multiply(_way((child as RenderBox).size));
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => !_going && super.hitTest(result, position: position);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final inner = child;
    if (inner == null) return false;
    if (_still) return inner.hitTest(result, position: position);
    return result.addWithPaintTransform(transform: _way(inner.size), position: position, hitTest: (result, at) => inner.hitTest(result, position: at));
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (!_going) super.visitChildrenForSemantics(visitor);
  }
}
