import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// The two-star Jewel artwork is shared by balances, the shop, wallets and invites.
class StardustIcon extends StatelessWidget {
  const StardustIcon({super.key, this.size = 18, this.drift});

  static const image = AssetImage('assets/art/stardust.webp');
  final double size;
  final Animation<double>? drift;

  @override
  Widget build(BuildContext context) {
    final art = Image(image: image, width: size, height: size, excludeFromSemantics: true);
    final motion = drift;
    if (motion == null) return art;
    return SizedBox.square(
      dimension: size,
      child: Flow(
        clipBehavior: Clip.none,
        delegate: _Float(motion),
        children: [for (final part in _JewelPart.values) ClipPath(clipper: _Mask(part), clipBehavior: Clip.hardEdge, child: art)],
      ),
    );
  }
}

/// Small orbits expressed as fractions of the icon size.
enum _JewelPart {
  crystal,
  star,
  bead;

  Offset offset(double phase) {
    final t = phase * 2 * math.pi;
    return switch (this) {
      crystal => Offset(.011 * math.sin(4 * t), .019 * math.sin(6 * t)),
      star => Offset(.022 * math.sin(6 * t + 1.1), .032 * math.sin(8 * t + 2.3)),
      bead => Offset(.029 * math.sin(7 * t + 2.6), .038 * math.sin(9 * t - 1.1)),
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
  _Float(this.drift) : super(repaint: drift);
  final Animation<double> drift;

  @override
  void paintChildren(FlowPaintingContext context) {
    for (final part in _JewelPart.values) {
      final d = part.offset(drift.value) * context.size.width;
      context.paintChild(part.index, transform: Matrix4.translationValues(d.dx, d.dy, 0));
    }
  }

  @override
  bool shouldRepaint(_Float old) => old.drift != drift;
}
