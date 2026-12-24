import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../appearance/backgrounds.dart' show lookCorner;
import '../../kit/gradient_fill.dart';
import '../../l10n/words.dart';
import '../dialup/bevel.dart' show isBevelChrome;
import '../motion/motion.dart';

/// The shapes under it share one light, which crosses the whole window at once and not each shape by itself. What is
/// being waited for ([label]) is read aloud in their place. Still under "Remove animations".
class Skeleton extends StatefulWidget {
  const Skeleton({super.key, required this.child, this.label = 'Loading', this.still = false});
  final Widget child;

  /// What is being waited for; null where what is round it says so.
  final String? label;

  /// At rest, as under "Remove animations": what it stands for is not on its way.
  final bool still;

  /// How long the light takes to cross, and to come again.
  static const every = Duration(milliseconds: 1500);

  /// The light's place for the shapes under [context], 0 to 1 again and again; null outside a [Skeleton], where a
  /// shape rests.
  static Animation<double>? clockOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_SkeletonClock>()?.clock;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  AnimationController? _sweep;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _run();
  }

  @override
  void didUpdateWidget(Skeleton old) {
    super.didUpdateWidget(old);
    if (old.still != widget.still) _run();
  }

  void _run() {
    if (Skeleton.clockOf(context) != null) {
      _sweep?.stop();
      return;
    }
    final sweep = _sweep ??= AnimationController(vsync: this, duration: Skeleton.every);
    if (widget.still || MediaQuery.disableAnimationsOf(context) || context.tokens.reducedMotion) {
      sweep
        ..stop()
        ..value = 0;
    } else if (!sweep.isAnimating) {
      sweep.repeat();
    }
  }

  @override
  void dispose() {
    _sweep?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // A page can contain components that also have a loading state. One
    // announcement, clock and repaint boundary cover the entire group.
    if (Skeleton.clockOf(context) != null) return widget.child;
    return Semantics(
        label: widget.label?.t,
        liveRegion: true,
        container: true,
        // Painted by itself: the light moving does not have the page round it painted again at every frame.
        child: ExcludeSemantics(child: RepaintBoundary(child: _SkeletonClock(clock: _sweep!, child: widget.child))),
      );
  }
}

class _SkeletonClock extends InheritedWidget {
  const _SkeletonClock({required this.clock, required super.child});
  final Animation<double> clock;

  @override
  bool updateShouldNotify(_SkeletonClock old) => old.clock != clock;
}

/// One grey shape: a line of words ([height] high, as wide as it is given or as [width] says), a face ([circle]), a
/// picture. Its corners are the look's own, square where the look is.
class Bone extends LeafRenderObjectWidget {
  const Bone({super.key, this.width, this.height = 12, this.radius, this.circle = false});

  /// A face [size] across.
  const Bone.face(double size, {super.key})
      : width = size,
        height = size,
        radius = null,
        circle = true;

  /// As wide as this; null takes all the width there is.
  final double? width;
  final double height;

  /// Its corners; null rounds a line fully and leaves a tall shape at the look's own corner.
  final double? radius;
  final bool circle;

  /// The grey a shape rests in, and the grey of the light: ink over whatever it stands on, so a shape reads on the
  /// page, on a card and on a chat's own background alike. The light is brighter than the shape on a dark page and
  /// paler on a light one, so it is light passing on both.
  static (Color, Color) colours(Tokens t) {
    // The page's ink, or the grey a look names where its ink is a colour (`--app-skeleton`: Runestone's yellow made
    // every shape olive).
    final ink = t.colorOf('var(--app-skeleton, var(--app-ink))');
    final dark = t.color('app-paper').computeLuminance() < 0.4;
    return (ink.withValues(alpha: dark ? 0.10 : 0.09), ink.withValues(alpha: dark ? 0.19 : 0.035));
  }

  double _corner(Tokens t) {
    if (isBevelChrome(t)) return 0;
    if (circle) return height / 2;
    final asked = radius;
    if (asked != null) return lookCorner(t, '${asked / 16}rem');
    return height <= 20 ? height / 2 : lookCorner(t, '0.75rem');
  }

  @override
  RenderObject createRenderObject(BuildContext context) {
    final t = context.tokens;
    final (rest, light) = colours(t);
    return _RenderBone(width: width, height: height, corner: _corner(t), rest: rest, light: light, clock: Skeleton.clockOf(context), window: MediaQuery.sizeOf(context));
  }

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) {
    final t = context.tokens;
    final (rest, light) = colours(t);
    (renderObject as _RenderBone)
      ..width = width
      ..height = height
      ..corner = _corner(t)
      ..rest = rest
      ..light = light
      ..clock = Skeleton.clockOf(context)
      ..window = MediaQuery.sizeOf(context);
  }
}

class _RenderBone extends RenderBox {
  _RenderBone({required double? width, required double height, required double corner, required Color rest, required Color light, required Animation<double>? clock, required Size window})
      : _width = width,
        _height = height,
        _corner = corner,
        _rest = rest,
        _light = light,
        _clock = clock,
        _window = window;

  double? _width;
  set width(double? v) {
    if (v == _width) return;
    _width = v;
    markNeedsLayout();
  }

  double _height;
  set height(double v) {
    if (v == _height) return;
    _height = v;
    markNeedsLayout();
  }

  double _corner;
  set corner(double v) {
    if (v == _corner) return;
    _corner = v;
    markNeedsPaint();
  }

  Color _rest, _light;
  set rest(Color v) {
    if (v == _rest) return;
    _rest = v;
    markNeedsPaint();
  }

  set light(Color v) {
    if (v == _light) return;
    _light = v;
    markNeedsPaint();
  }

  /// The window: what the light crosses.
  Size _window;
  set window(Size v) {
    if (v == _window) return;
    _window = v;
    markNeedsPaint();
  }

  Animation<double>? _clock;
  set clock(Animation<double>? v) {
    if (identical(v, _clock)) return;
    if (attached) _clock?.removeListener(markNeedsPaint);
    _clock = v;
    if (attached) _clock?.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _clock?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _clock?.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool get sizedByParent => false;

  Size _sizeFor(BoxConstraints c) {
    final width = _width ?? (c.hasBoundedWidth ? c.maxWidth : 120.0);
    return c.constrain(Size(width, _height.isInfinite && !c.hasBoundedHeight ? width * .75 : _height));
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => _sizeFor(constraints);

  @override
  void performLayout() => size = _sizeFor(constraints);

  @override
  double computeMinIntrinsicWidth(double height) => _width ?? 0;
  @override
  double computeMaxIntrinsicWidth(double height) => _width ?? 0;
  @override
  double computeMinIntrinsicHeight(double width) => _height;
  @override
  double computeMaxIntrinsicHeight(double width) => _height;

  @override
  void paint(PaintingContext context, Offset offset) {
    final shape = RRect.fromRectAndRadius(offset & size, Radius.circular(_corner));
    context.canvas.pourRRect(shape, boneLight(at: _clock?.value ?? 0, window: _window, rest: _rest, light: _light, shift: offset - localToGlobal(Offset.zero)));
  }
}

/// What a shape in bones is filled with while the light is [at] its way across the [window], 0 to 1. [shift]: from the
/// window's measure to that of the layer painted in.
Paint boneLight({required double at, required Size window, required Color rest, required Color light, required Offset shift}) {
  final paint = Paint()..color = rest;
  // The light is one band across the whole window, leaning like a slash, so every shape is lit as it passes: where
  // a shape is in the window decides when. At rest (no clock, or "Remove animations") there is no band.
  if (at <= 0 || window.isEmpty) return paint;
  final band = (window.width * 0.45).clamp(160.0, 460.0);
  // Where the band's middle crosses the window's top edge: from clear of the left to clear of the right at the
  // window's foot, where the lean has it arrive last.
  final x = -band + at * (window.width + band * 2 + window.height * _lean);
  final from = Offset(x - band / 2, 0);
  final to = from + const Offset(1, _lean) * (band / (1 + _lean * _lean));
  // Opaque under the shader: a paint's own alpha is multiplied into what its shader draws, and the greys are
  // already as faint as they should be.
  return paint
    ..color = const Color(0xFF000000)
    ..shader = ui.Gradient.linear(from + shift, to + shift, [rest, light, rest], const [0, 0.5, 1]);
}

/// How far the band leans: this much to the left for each point down the window.
const _lean = 0.35;

/// A picture's place while the picture is fetched: all of the room it is given, in bone.
class SkeletonPicture extends StatelessWidget {
  const SkeletonPicture({super.key, this.label = 'Loading the picture', this.radius = 0, this.still = false});
  final String label;
  final double radius;

  /// Its place kept at rest: a picture that can't be had ([Skeleton.still]).
  final bool still;

  /// For an image in a bounded slot. Covers the wait before the first byte
  /// and while decoding, without listening to each download progress event.
  static Widget frame(BuildContext context, Widget child, int? frame, bool sync) =>
      PictureIn(here: frame != null, sync: sync, waiting: const SkeletonPicture(), under: Bone.colours(context.tokens).$1, child: child);

  /// A local thumbnail already has all its bytes. Hold its place during
  /// decode without adding a ticker per tile (or animating under a blur).
  static Widget localFrame(BuildContext context, Widget child, int? frame, bool sync) =>
      PictureIn(here: frame != null, sync: sync, waiting: const Bone(height: double.infinity, radius: 0), under: Bone.colours(context.tokens).$1, child: child);

  /// For an image whose own dimensions would otherwise disappear while
  /// its first frame is decoded (e.g. an avatar in a Row).
  static ImageFrameBuilder sized(double width, double height, {double radius = 0}) =>
      (context, child, frame, sync) => PictureIn(here: frame != null, sync: sync, under: Bone.colours(context.tokens).$1, radius: radius,
          waiting: SizedBox(width: width, height: height, child: SkeletonPicture(radius: radius)), child: child);

  @override
  Widget build(BuildContext context) => Skeleton(label: label, still: still, child: Bone(height: double.infinity, radius: radius));
}
