import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';

/// The filled counterpart to the kit's outline verification seal. The two
/// theme tokens are a pair, including when someone changes the app accent.
class PremiumMark extends StatelessWidget {
  const PremiumMark({super.key, this.size = 18, this.color});
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            CustomPaint(
              size: Size.square(size),
              painter: DrawnIconPainter(
                viewBox: 256,
                strokes: const [],
                washed: const [],
                strokeWidth: 0,
                fills: [LucideMore.badgeCheck.body!],
                color: color ?? t.color('app-accent'),
              ),
            ),
            CustomPaint(
              size: Size.square(size),
              painter: DrawnIconPainter(
                strokes: const ['M7.2,12.1 L10.5,15.4 L16.9,8.9'],
                washed: const [],
                strokeWidth: 2.45,
                color: t.color(color == null ? 'app-on-accent' : 'app-paper'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
