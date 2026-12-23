part of 'orbit_scene.dart';

/// How the launch scene goes once it has opened out to the window ([at], 0 to 1): from its middle outwards, and each
/// piece as such a thing would. The beam parts and is reeled in to its towers, the stars go out one by one, the moon
/// and the planet pass into shadow, the rocks tumble off, mist climbs over the islands as they sink, the clouds thin
/// from their shadows until only their lit edges are left, and the sky opens on the app. None of them crosses another.
class _Leaving {
  const _Leaving(this.at);
  final double at;

  double _in(double from, double to, [Curve curve = Curves.easeInOut]) => Interval(from, to, curve: curve).transform(at);

  double get beam => _in(0, .46, Curves.easeInOutCubic);
  double get stars => _in(.02, .62, Curves.linear);
  double get sky => _in(.06, .88, Curves.easeInOutSine);
  double get rocks => _in(.04, .56, Curves.easeInCubic);
  double get moon => _in(.12, .62);
  double get planet => _in(.16, .68);
  double get west => _in(.14, .70);
  double get east => _in(.22, .78);
  double get bank => _in(.24, .98, Curves.easeInOutSine);
  double get clouds => _in(.30, 1, Curves.easeInOutSine);
}

/// Takes [child] away through a mask: none of it is gone at 0 and all of it at 1. At both ends it costs nothing.
class LaunchVeil extends SingleChildRenderObjectWidget {
  const LaunchVeil({super.key, required this.gone, required this.mask, super.child});

  /// From [from] to [to], as light passing through it or mist climbing over it. [soft] is how much of the way the
  /// edge takes up.
  LaunchVeil.sweep({super.key, required this.gone, required Alignment from, required Alignment to, double soft = .5, super.child})
    : mask = ((rect, gone) {
        final a = from.withinRect(rect), way = to.withinRect(rect) - a;
        final edge = a + way * (gone * (1 + soft) - soft);
        return ui.Gradient.linear(edge, edge + way * soft, _mask, _soft);
      });

  final double gone;
  final Shader Function(Rect rect, double gone) mask;

  static const _mask = [Color(0x00000000), Color(0x59000000), Color(0xd9000000), Color(0xff000000)];
  static const _soft = [0.0, .35, .7, 1.0];

  /// The sky thins from its middle outwards, wider than it is high, as the window has just opened. Its edge is wider than
  /// the window itself: a hole with the app in it would be a picture of its own.
  static Shader _opening(Rect rect, double gone) {
    const corner = 1.6, soft = 2.6, steps = 8;
    final near = gone * (corner + soft) - soft;
    final middle = Offset(rect.left + rect.width / 2, rect.top + rect.height * .42);
    double left(double out) => Curves.easeInOut.transform(((out - near) / soft).clamp(0.0, 1.0));
    return ui.Gradient.radial(
      Offset.zero, corner,
      [for (var i = 0; i <= steps; i++) Color.fromRGBO(0, 0, 0, left(corner * i / steps))],
      [for (var i = 0; i <= steps; i++) i / steps],
      TileMode.clamp,
      (Matrix4.translationValues(middle.dx, middle.dy, 0)..scaleByDouble(rect.width / 2, rect.height / 2, 1, 1)).storage,
    );
  }

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderVeil(gone, mask);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) => (renderObject as _RenderVeil).show(gone, mask);
}

class _RenderVeil extends RenderProxyBox {
  _RenderVeil(this._gone, this._mask);
  double _gone;
  Shader Function(Rect rect, double gone) _mask;

  bool get _partly => _gone > 0 && _gone < 1;

  void show(double gone, Shader Function(Rect rect, double gone) mask) {
    if (gone == _gone) return;
    final was = _partly;
    _gone = gone;
    _mask = mask;
    if (was != _partly) markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => child != null && _partly;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_gone >= 1) return;
    if (!_partly) {
      layer = null;
      return super.paint(context, offset);
    }
    // A tower's light and the logo's turn reach a little outside their own boxes.
    final whole = (offset & size).inflate(24);
    final veil = (layer as ShaderMaskLayer?) ?? ShaderMaskLayer();
    layer = veil
      ..shader = _mask(Offset(offset.dx - whole.left, offset.dy - whole.top) & size, _gone)
      ..maskRect = whole
      ..blendMode = BlendMode.dstIn;
    context.pushLayer(veil, super.paint, offset);
  }
}

/// The night's stars. As they go, each has its moment, those in the middle first, and is a little brighter just before.
class _Stars extends CustomPainter {
  const _Stars(this.gone);
  final double gone;

  static final _stars = () {
    final random = math.Random(41);
    return List.generate(450, (i) {
      final x = random.nextDouble(), y = random.nextDouble(), light = .2 + .8 * random.nextDouble();
      final out = Offset(x - .5, y - .42).distance / .77;
      return (x: x, y: y, light: light, radius: i % 19 == 0 ? 1.15 : .55, turn: .62 * out + .2 * ((i * 37) % 100) / 100);
    }, growable: false);
  }();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || gone >= 1) return;
    final paint = Paint();
    for (final star in _stars) {
      final t = gone <= 0 ? 0.0 : ((gone - star.turn) / .18).clamp(0.0, 1.0);
      if (t >= 1) continue;
      final flare = math.sin(math.pi * math.min(1, t * 1.6));
      canvas.drawCircle(Offset(star.x * size.width, star.y * size.height), star.radius * (1 + .7 * flare),
        paint..color = const Color(0xffcbdfff).withValues(alpha: math.min(1, star.light * (1 + .5 * flare)) * (1 - t)));
    }
  }

  @override
  bool shouldRepaint(_Stars old) => gone != old.gone;
}

/// Where a shadow passes over a tile, in parts of the tile: a round one, from beside what is painted there to over it.
typedef _Shadow = ({Offset from, Offset to, double small, double large});

/// The moon's own dark side, closing; and one that comes over the planet from the same quarter.
const _Shadow _moonShadow = (from: Offset(.72, .35), to: Offset(.54, .52), small: .34, large: .60);
const _Shadow _planetShadow = (from: Offset(1.36, -.40), to: Offset(.42, .60), small: .62, large: 1.0);
