import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'motion.dart';

// What moving costs. A thing on its way is a finished picture that is carried along: while it moves it has a layer of
// its own, so nothing in it is painted again and nothing round it is either. At rest the layer is gone.

/// A render object with a layer of its own for as long as it is [lifted].
mixin Layered on RenderObject {
  bool _lifted = false;
  bool get lifted => _lifted;
  set lifted(bool to) {
    if (to == _lifted) return;
    _lifted = to;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  bool get isRepaintBoundary => _lifted;
}

/// One that is carried on its way: each frame asks [carry] where its picture is drawn, and moves that alone. Call
/// [carried] when that has changed.
mixin Carried on Layered, RenderObjectWithChildMixin<RenderBox> {
  @override
  set lifted(bool to) {
    if (!to) _faint.layer = null;
    super.lifted = to;
  }

  final _faint = LayerHandle<OpacityLayer>();

  /// How it is moved from its place, and how much of it there is: null for one that is whole all the way. Whoever goes
  /// from the one to the other on its way asks to be painted again. Asked for once a frame, after layout.
  (Matrix4, double?) carry();

  void carried() => lifted ? markNeedsCompositedLayerUpdate() : markNeedsPaint();

  static int _alpha(double light) => (light.clamp(0.0, 1.0) * 255).round();

  @override
  OffsetLayer updateCompositedLayer({required covariant TransformLayer? oldLayer}) {
    final (at, light) = carry();
    if (light != null) _faint.layer?.alpha = _alpha(light);
    return (oldLayer ?? TransformLayer())..transform = at;
  }

  /// Paints the picture that is carried: for [paint], while it is [lifted].
  void paintCarried(PaintingContext context, Offset offset) {
    final inner = child;
    if (inner == null) return;
    final light = carry().$2;
    if (light == null) {
      _faint.layer = null;
      return context.paintChild(inner, offset);
    }
    _faint.layer = context.pushOpacity(offset, _alpha(light), (context, offset) => context.paintChild(inner, offset), oldLayer: _faint.layer);
  }

  @override
  void dispose() {
    _faint.layer = null;
    super.dispose();
  }
}

/// [child] in a layer of its own while [clock] runs, or while [on]: what is drawn over it, beneath it or round it on
/// the way does not paint it again, and it does not paint them.
class Apart extends SingleChildRenderObjectWidget {
  const Apart({super.key, this.clock, this.on = false, required super.child});
  final Animation<double>? clock;
  final bool on;

  @override
  RenderApart createRenderObject(BuildContext context) => RenderApart(clock, on);

  @override
  void updateRenderObject(BuildContext context, RenderApart renderObject) => renderObject.show(clock, on);
}

class RenderApart extends RenderProxyBox with Layered, _WhileItRuns {
  RenderApart(Animation<double>? clock, bool on) {
    show(clock, on);
  }
}

/// [Layered] for as long as a clock runs, or for as long as it is told.
mixin _WhileItRuns on Layered {
  Animation<double>? _clock;
  bool _on = false;

  void show(Animation<double>? clock, bool on) {
    if (!identical(clock, _clock)) {
      if (attached) _clock?.removeStatusListener(_look);
      _clock = clock;
      if (attached) _clock?.addStatusListener(_look);
    }
    _on = on;
    _look();
  }

  void _look([AnimationStatus? _]) => lifted = _on || (_clock?.status.isAnimating ?? false);

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _clock?.addStatusListener(_look);
    _look();
  }

  @override
  void detach() {
    _clock?.removeStatusListener(_look);
    super.detach();
  }
}

/// A [CustomPaint] that is [Apart] from what is round it: for a painter that runs, on something that is drawn often
/// enough at rest to be spared a render object.
class ApartPaint extends CustomPaint {
  const ApartPaint({super.key, this.on = false, this.clock, super.painter, super.foregroundPainter, super.size, super.child});
  final bool on;
  final Animation<double>? clock;

  @override
  RenderCustomPaint createRenderObject(BuildContext context) =>
      _RenderApartPaint(clock, on, painter: painter, foregroundPainter: foregroundPainter, preferredSize: size, isComplex: isComplex, willChange: willChange);

  @override
  void updateRenderObject(BuildContext context, RenderCustomPaint renderObject) {
    super.updateRenderObject(context, renderObject);
    (renderObject as _RenderApartPaint).show(clock, on);
  }
}

class _RenderApartPaint extends RenderCustomPaint with Layered, _WhileItRuns {
  _RenderApartPaint(Animation<double>? clock, bool on, {super.painter, super.foregroundPainter, super.preferredSize, super.isComplex, super.willChange}) {
    show(clock, on);
  }
}

/// How a thing is held at one moment of its way: how far from its place, how it is turned, how wide and tall, and how
/// much of it there is (null for one that is whole all the way).
class Pose {
  const Pose({this.by = Offset.zero, this.turn = 0, this.wide = 1, this.tall = 1, this.light});
  final Offset by;
  final double turn, wide, tall;
  final double? light;

  static const still = Pose();

  /// As a matrix, round [about].
  Matrix4 at(Offset about) {
    if (turn == 0 && wide == 1 && tall == 1) return Matrix4.translationValues(by.dx, by.dy, 0);
    return Matrix4.translationValues(about.dx + by.dx, about.dy + by.dy, 0)
      ..rotateZ(turn)
      ..scaleByDouble(wide, tall, 1, 1)
      ..translateByDouble(-about.dx, -about.dy, 0, 1);
  }
}

/// [child] held as [way] says for each moment of [clock], round [origin]. Its picture is made once and carried: nothing
/// is built, laid out or painted on the way. Once the clock is at its end, and without one, it is only its child.
/// [touch] is whether it is touched where it is seen; without it, where it belongs.
class Posed extends SingleChildRenderObjectWidget {
  const Posed({super.key, required this.clock, required this.way, this.origin = Alignment.center, this.touch = true, required super.child});
  final Animation<double>? clock;
  final Pose Function(double t) way;
  final AlignmentGeometry origin;
  final bool touch;

  @override
  RenderPosed createRenderObject(BuildContext context) => RenderPosed(clock, way, origin.resolve(Directionality.maybeOf(context)), touch);

  @override
  void updateRenderObject(BuildContext context, RenderPosed renderObject) => renderObject.show(clock, way, origin.resolve(Directionality.maybeOf(context)), touch);
}

class RenderPosed extends RenderProxyBox with Layered, Carried {
  RenderPosed(this._clock, this._way, this._origin, this._touch) {
    lifted = !_still;
  }
  Animation<double>? _clock;
  Pose Function(double t) _way;
  Alignment _origin;
  bool _touch;
  double? _last;

  bool get _still => (_clock?.value ?? 1) >= 1;

  /// How it is held now.
  Pose get pose => _still ? Pose.still : _way(_clock!.value);
  Matrix4 get _at => pose.at(_origin.alongSize(size));

  void show(Animation<double>? clock, Pose Function(double t) way, Alignment origin, bool touch) {
    if (!identical(clock, _clock)) {
      if (attached) _clock?.removeListener(_tick);
      _clock = clock;
      if (attached) _clock?.addListener(_tick);
    }
    _way = way;
    _origin = origin;
    _touch = touch;
    _last = null;
    _tick();
  }

  void _tick() {
    final now = _clock?.value ?? 1;
    // Waiting its turn, it is held as it was.
    if (now == _last) return;
    _last = now;
    lifted = !_still;
    if (lifted) carried();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _clock?.addListener(_tick);
    _tick();
  }

  @override
  void detach() {
    _clock?.removeListener(_tick);
    super.detach();
  }

  @override
  (Matrix4, double?) carry() {
    final now = pose;
    return (now.at(_origin.alongSize(size)), now.light);
  }

  @override
  void paint(PaintingContext context, Offset offset) => lifted ? paintCarried(context, offset) : super.paint(context, offset);

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    if (!_still) transform.multiply(_at);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => _still ? super.hitTest(result, position: position) : hitTestChildren(result, position: position);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => _still || !_touch
      ? super.hitTestChildren(result, position: position)
      : result.addWithPaintTransform(transform: _at, position: position, hitTest: (result, at) => super.hitTestChildren(result, position: at));
}

/// A clock that stops when there is nothing more to see. [Pace.arrive] is within a thousandth of its end after four
/// fifths of its time: the rest would be frames that show the same picture.
extension Landing on AnimationController {
  /// To its end, as fast as [time] for the whole of it. From [at] on it has landed. Set to [from] as it sets out and not
  /// before: a value given to a clock stops it and tells its listeners so, and one that carries something would put it
  /// down.
  void land(Duration time, {double? from, double at = Pace.landed}) =>
      animateWith(_Landing(from ?? value, time.inMicroseconds / Duration.microsecondsPerSecond, at));
}

class _Landing extends Simulation {
  _Landing(this.from, this.whole, this.at);
  final double from, whole, at;

  @override
  double x(double time) {
    final now = from + (1 - from) * time / whole;
    return now >= at ? 1 : now;
  }

  @override
  double dx(double time) => (1 - from) / whole;

  @override
  bool isDone(double time) => x(time) >= 1;
}
