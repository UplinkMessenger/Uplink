import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../app_seen.dart';
import '../me/cosmetics.dart';

/// Art that plays by itself, moving only while the app is in front, as the pieces on the shared clock do
/// (lib/ui/ion_name.dart): behind another window it holds the picture it had. An image looks at the ticker mode alone.
class MovesInFront extends StatelessWidget {
  const MovesInFront({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    AppSeen.follow();
    return ValueListenableBuilder<bool>(
      valueListenable: AppSeen.front,
      builder: (context, front, child) => TickerMode(enabled: front, child: child!),
      child: child,
    );
  }
}

/// Draw the animation at its native pixel scale before fitting the result.
/// That keeps the end caps intact at any size and lets Flutter share the
/// animated image stream across the store, message rows and profiles.
class _SlicedArt extends StatelessWidget {
  const _SlicedArt(this.piece, this.slice, this.size);

  final Cosmetic piece;
  final Rect slice;
  final Size size;

  @override
  Widget build(BuildContext context) {
    final art = CosmeticArt.instance;
    return ListenableBuilder(
      listenable: art,
      builder: (context, _) {
        final file = art.artOf(
          piece,
          moving: !MediaQuery.disableAnimationsOf(context),
        );
        if (file == null) return const SizedBox.shrink();
        return RepaintBoundary(
          child: FittedBox(
            fit: BoxFit.fill,
            child: MovesInFront(
              child: Image.asset(
                file,
                key: ValueKey('${piece.kind.wire}-art-${piece.id}'),
                width: size.width,
                height: size.height,
                fit: BoxFit.fill,
                centerSlice: slice,
                gaplessPlayback: true,
                excludeFromSemantics: true,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// In the 552 × 696 artwork the centre lines of the rails enclose a
/// 453 × 650 card. Only plain rails between the charm and flowers stretch.
class CrystalValleyFrame extends StatelessWidget {
  const CrystalValleyFrame({
    super.key,
    required this.piece,
    required this.child,
    this.profileGround,
  });

  final Cosmetic piece;
  final Widget child;
  final Color? profileGround;

  static const _card = Rect.fromLTRB(29, 24, 482, 674);
  static const _slice = Rect.fromLTRB(100, 206, 400, 480);

  static EdgeInsets reach(double width) {
    final k = width / _card.width;
    return EdgeInsets.fromLTRB(
      _card.left * k,
      _card.top * k,
      (552 - _card.right) * k,
      (696 - _card.bottom) * k,
    );
  }

  Widget _framed(Widget body) => Stack(
    clipBehavior: Clip.none,
    children: [
      body,
      Positioned.fill(
        child: IgnorePointer(
          child: LayoutBuilder(
            key: const ValueKey('frame-crystal-valley'),
            builder: (context, box) {
              if (box.biggest.isEmpty) return const SizedBox.shrink();
              final k = box.maxWidth / _card.width;
              final height = math.max(
                696 - _slice.height + 1,
                box.maxHeight / k + 696 - _card.height,
              );
              final y = box.maxHeight / (height - 696 + _card.height);
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: -_card.left * k,
                    top: -_card.top * y,
                    width: 552 * k,
                    height: height * y,
                    child: _SlicedArt(piece, _slice, Size(552, height)),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final ground = profileGround;
    if (ground == null) return _framed(child);
    // A real profile has interactive rows all the way to the bottom.
    // Reserve their space even when the body scrolls. Shop tiles instead
    // supply their own clearance through CardFrame.reachOf.
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth * _card.width / 552;
        return Padding(
          padding: reach(width),
          child: _framed(
            DecoratedBox(
              decoration: BoxDecoration(
                color: ground,
                borderRadius: BorderRadius.circular(width * .09),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x55000000),
                    blurRadius: 24,
                    offset: Offset(0, 10),
                  ),
                ],
              ),
              child: Padding(
                padding: EdgeInsets.only(bottom: width * .26),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The name remains live, including mixed case, emoji and role colours.
/// Only the dark centre of the 460 × 115 plate grows for longer names.
class CrystalValleyPlate extends StatelessWidget {
  const CrystalValleyPlate(this.name, this.style, this.textColor, {super.key});

  final String name;
  final TextStyle style;
  final Color? textColor;

  @override
  Widget build(BuildContext context) {
    final font = style.fontSize ?? 14;
    final height = font * 2.7;
    final ink = textColor ?? const Color(0xffffffff);
    final edge = ink.computeLuminance() < .18
        ? const Color(0xffffffff)
        : const Color(0xff7257db);
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Stack(
        children: [
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, box) => _SlicedArt(
                CosmeticCatalog.valleyPlate,
                const Rect.fromLTRB(128, 16, 332, 99),
                Size(box.maxWidth * 115 / height, 115),
              ),
            ),
          ),
          Container(
            height: height,
            constraints: BoxConstraints(minWidth: height * 4),
            padding: EdgeInsets.symmetric(horizontal: height * 1.12),
            child: Center(
              widthFactor: 1,
              child: Text(
                name,
                maxLines: 1,
                softWrap: false,
                style: style.copyWith(
                  color: ink,
                  fontWeight: FontWeight.w800,
                  fontSize: font * 1.08,
                  fontStyle: FontStyle.italic,
                  height: 1,
                  shadows: [
                    Shadow(color: edge, blurRadius: font * .25),
                    Shadow(color: edge, blurRadius: font * .08),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
