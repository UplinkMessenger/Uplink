import 'package:flutter/widgets.dart';

import '../../art/app_icon.dart';
import 'motion.dart';

/// The mark at the end of a heading that folds: down while its rows show, turned to the reading direction while they
/// are put away.
class FoldMark extends StatelessWidget {
  const FoldMark({super.key, required this.folded, required this.size, required this.color});
  final bool folded;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => AnimatedRotation(
        turns: folded ? (Directionality.of(context) == TextDirection.rtl ? .25 : -.25) : 0,
        duration: Pace.time(context),
        curve: Pace.arrive,
        child: AppIcon(Lucide.chevronDown, size: size, color: color),
      );
}
