import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// The two-star Jewel artwork is shared by balances, the shop, wallets and invites.
class StardustIcon extends StatelessWidget {
  const StardustIcon({super.key, this.size = 18, this.drift, this.away, this.glint});

  static const image = AssetImage('assets/art/stardust.webp');
  final double size;

  /// The two stars rise and sink against each other, as on a balance, once every third of it.
  final Animation<double>? drift;

  /// Where the small star is while it is not in its place; and light going through the large one. Only with [drift].
  final SmallStar? away;
  final Animation<double>? glint;

  @override
  Widget build(BuildContext context) {
    final art = Image(image: image, width: size, height: size, excludeFromSemantics: true);
    final motion = drift;
    if (motion == null) return art;
    final light = glint;
    return SizedBox.square(
      dimension: size,
      child: Flow(
        clipBehavior: Clip.none,
        delegate: _Float(motion, away),
        children: [
          for (final part in _JewelPart.values)
            CustomPaint(
              foregroundPainter: part == _JewelPart.crystal && light != null ? _Glint(light) : null,
              child: ClipPath(clipper: _Mask(part), clipBehavior: Clip.hardEdge, child: art),
            ),
        ],
      ),
    );
  }
}

/// How far the small star is from its place, in widths of the jewel; how large and how lit it is there.
typedef StarPose = ({Offset by, double size, double light});

/// The small star on a way of its own ([StardustIcon.away]), its bead behind it.
abstract class SmallStar {
  const SmallStar();

  static const home = (by: Offset.zero, size: 1.0, light: 1.0);

  /// The middle of the small star, of its bead and of the large star, and how wide the small one is: in widths of the
  /// jewel.
  static const star = Offset(.809, .209), bead = Offset(.639, .091), large = Offset(.42, .548);
  static const width = .32;

  Listenable get moves;
  StarPose at({required bool bead});
}

/// In the order they are drawn: what goes from the one star to the other goes behind the large one.
enum _JewelPart {
  star(SmallStar.star),
  bead(SmallStar.bead),
  crystal(SmallStar.large);

  const _JewelPart(this.middle);
  final Offset middle;

  /// In widths of the jewel. The small star has the longer arm of the balance, and its bead comes after it.
  Offset offset(double phase) {
    final t = phase * 6 * math.pi;
    return switch (this) {
      crystal => Offset(.004 * math.cos(t), .013 * math.sin(t)),
      star => Offset(.007 * math.cos(t + .5), -.03 * math.sin(t - .25)),
      bead => Offset(.012 * math.cos(t), -.036 * math.sin(t - .8)),
    };
  }
}

// Split the one transparent asset along the gaps between its three shapes.
class _Mask extends CustomClipper<Path> {
  const _Mask(this.part);
  final _JewelPart part;

  @override
  Path getClip(Size size) {
    final s = size.width;
    final pair = Rect.fromLTRB(.59 * s, 0, s, .4 * s);
    final bead = Rect.fromLTRB(.59 * s, 0, .71 * s, .15 * s);
    final path = Path()..fillType = PathFillType.evenOdd;
    if (part == _JewelPart.crystal) path.addRect(Offset.zero & size);
    if (part != _JewelPart.bead) path.addRect(pair);
    if (part != _JewelPart.crystal) path.addRect(bead);
    return path;
  }

  @override
  bool shouldReclip(_Mask old) => old.part != part;
}

class _Float extends FlowDelegate {
  _Float(this.drift, this.away) : super(repaint: Listenable.merge([drift, away?.moves]));
  final Animation<double> drift;
  final SmallStar? away;

  @override
  void paintChildren(FlowPaintingContext context) {
    final w = context.size.width;
    for (final part in _JewelPart.values) {
      final pose = part == _JewelPart.crystal ? null : away?.at(bead: part == _JewelPart.bead);
      final (:by, :size, :light) = pose ?? SmallStar.home;
      if (light <= 0) continue;
      final at = (by + part.offset(drift.value) + part.middle * (1 - size)) * w;
      context.paintChild(part.index, transform: Matrix4.translationValues(at.dx, at.dy, 0)..scaleByDouble(size, size, 1, 1), opacity: math.min(1, light));
    }
  }

  @override
  bool shouldRepaint(_Float old) => old.drift != drift || old.away != away;
}

/// A band of light through the large star, from its upper left to its lower right, inside its gold edge.
class _Glint extends CustomPainter {
  _Glint(this.way) : super(repaint: way);
  final Animation<double> way;

  // Its eight corners, points and waists, in widths of the jewel.
  static const _corners = [
    Offset(.42, .15), Offset(.535, .435), Offset(.8, .548), Offset(.535, .66), //
    Offset(.42, .95), Offset(.305, .66), Offset(.04, .548), Offset(.305, .435),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final t = way.value;
    if (t <= 0 || t >= 1) return;
    final w = size.width, middle = Offset.lerp(const Offset(.02, .1) * w, const Offset(.86, 1) * w, Curves.easeInOut.transform(t))!;
    final band = Rect.fromCircle(center: middle, radius: .15 * w);
    canvas
      ..save()
      ..clipPath(Path()..addPolygon([for (final c in _corners) c * w], true))
      ..drawRect(
        Offset.zero & size,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [const Color(0x00fff6de), Color.fromRGBO(255, 246, 222, .34 * math.sin(math.pi * t)), const Color(0x00fff6de)],
          ).createShader(band),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_Glint old) => old.way != way;
}
