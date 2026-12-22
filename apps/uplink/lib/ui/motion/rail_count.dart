import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import 'motion.dart';

/// How many are unread, on the corner of a face in the rail: it grows out of the corner when there is something, turns
/// to each new count, and goes back in when it is read.
class RailCount extends StatelessWidget {
  const RailCount({super.key, required this.of, required this.count, required this.color, required this.ink, this.side = 22, this.pad = 6});
  final Key of;
  final int count;
  final Color color, ink;
  final double side, pad;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ExcludeSemantics(
      child: Unfold(
        room: false,
        from: Alignment.center,
        rise: 0,
        scale: .4,
        ms: Pace.large,
        child: count <= 0
            ? null
            : Container(
                key: of,
                constraints: BoxConstraints(minWidth: side, minHeight: side),
                padding: EdgeInsets.symmetric(horizontal: pad),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(side / 2), border: Border.all(color: t.color('glacier-bg'), width: 2)),
                child: RollText(count > 99 ? '99+' : '$count', value: count, align: TextAlign.center, style: t.textAt(12, weight: 'bold', height: 1.15, color: ink)),
              ),
      ),
    );
  }
}
