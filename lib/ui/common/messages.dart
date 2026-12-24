import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../motion/motion.dart';

/// Where the messages not yet read begin, in a group chat: a thin red line across, and a small red "New"
/// at its end. It marks where they began as the chat was opened, and stays there while it is open.
class NewMessagesDivider extends StatefulWidget {
  const NewMessagesDivider({super.key, this.mark});

  /// Which place it marks. The line is drawn out of the tag the first time that place is seen, and simply there after.
  final String? mark;

  static const red = Color(0xFFDD3A30);

  /// The place it was last drawn for.
  static String? _drawn;

  /// A film draws it again.
  @visibleForTesting
  static void forget() => _drawn = null;

  @override
  State<NewMessagesDivider> createState() => _NewMessagesDividerState();
}

class _NewMessagesDividerState extends State<NewMessagesDivider> with SingleTickerProviderStateMixin {
  AnimationController? _clock;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final mark = widget.mark;
    if (mark == null || mark == NewMessagesDivider._drawn) return;
    NewMessagesDivider._drawn = mark;
    final time = Pace.time(context, 600);
    if (time > Duration.zero) (_clock ??= AnimationController(vsync: this)).land(time, from: 0, at: .9);
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    const red = NewMessagesDivider.red;
    return Semantics(
      label: 'New messages',
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: t.space(2)),
        // Wavy like a ghost's hem, running on behind the tag. The wave is
        // measured from the tag, not from the far edge: it comes to the line's middle exactly at the tag's edge and
        // runs level under it, whatever the width.
        child: Row(children: [
          Expanded(child: SizedBox(height: t.lenOf('1rem'), child: ApartPaint(clock: _clock, painter: GhostHem(color: red, stroke: 2, tail: t.space(2), drawn: _clock)))),
          Posed(
            clock: _clock,
            way: (v) => Pose(by: Offset(6 * (1 - Pace.arrive.transform((v * 1.8).clamp(0.0, 1.0))), 0), light: Curves.easeOut.transform((v * 3).clamp(0.0, 1.0))),
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: 1),
              decoration: BoxDecoration(color: red, borderRadius: BorderRadius.circular(t.radius('sm'))),
              child: ExcludeSemantics(child: Text('New', style: pageText(t, t.fontSize('xs'), weight: 'bold', color: const Color(0xFFFFFFFF), height: 1.3))),
            ),
          ),
        ]),
      ),
    );
  }
}

/// How many are unread, in a pill large enough to read at a glance: at least 1.375rem round, the count in 13-point
/// bold, 99+ past ninety-nine; where no count is known, a dot
/// half as large. In [color], its words in whichever of black and white reads on it, or [ink].
class UnreadBadge extends StatelessWidget {
  const UnreadBadge({super.key, this.count, required this.color, this.ink, this.square = false, this.mentioned = false, this.compact = false});
  final bool compact;
  final int? count;
  final Color color;
  final Color? ink;

  /// Square corners, for Dial-Up's rows.
  final bool square;

  /// Something unread mentions the person: an "@" before the count, as other chat apps mark it.
  final bool mentioned;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final n = count;
    if ((n == null || n <= 0) && !mentioned) {
      final dot = t.lenOf(compact ? '0.5rem' : '0.75rem');
      return Container(width: dot, height: dot, decoration: BoxDecoration(color: color, shape: square ? BoxShape.rectangle : BoxShape.circle));
    }
    final side = t.lenOf(compact ? '1.0625rem' : '1.375rem');
    final words = ink ?? (color.computeLuminance() > 0.5 ? const Color(0xFF000000) : const Color(0xFFFFFFFF));
    return Container(
      constraints: BoxConstraints(minWidth: side, minHeight: side),
      padding: EdgeInsets.symmetric(horizontal: compact ? 4 : t.space(2) - 1),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, borderRadius: square ? null : BorderRadius.circular(side / 2)),
      child: Semantics(
        label: mentioned ? 'Mentions you${n == null || n <= 0 ? '' : ', $n unread'}' : null,
        excludeSemantics: mentioned,
        child: RollText('${mentioned ? '@' : ''}${n == null || n <= 0 ? '' : (n > 99 ? '99+' : '$n')}', value: n, style: t.textAt(compact ? 10 : 13, weight: 'bold', height: 1.15, color: words)),
      ),
    );
  }
}

/// A ghost's hem as a line: a wave rising and falling as deep as it is drawn tall, drawn in [color]. It is measured
/// from its right end, so it always meets that end on its middle line, at the start of a wave, however wide it is;
/// whatever is cut short is at the left. [tail] carries it on level past the right edge, under what stands there (the
/// New tag), so the two join with no gap.
class GhostHem extends CustomPainter {
  const GhostHem({required this.color, this.stroke = 1.5, this.tail = 0, this.drawn}) : super(repaint: drawn);

  /// How much of it is drawn, from the tag out; null for all of it.
  final Animation<double>? drawn;
  final Color color;
  final double stroke;
  final double tail;

  /// Half a wave's length for a line drawn [height] tall: as long as the wave is deep, and a little more, which is
  /// round and not a zigzag.
  static double halfWave(double height, double stroke) => math.max(1.5, height / 2 - stroke / 2) * 2.2;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    final depth = math.max(1.5, mid - stroke / 2);
    final half = halfWave(size.height, stroke);
    final path = Path()
      ..moveTo(size.width + tail, mid)
      ..lineTo(size.width, mid);
    var x = size.width;
    var up = true;
    while (x > -half) {
      final peak = up ? mid - depth : mid + depth;
      // A cubic whose handles sit level with the peak gives a sine's soft crest.
      path.cubicTo(x - half * 0.36, peak, x - half * 0.64, peak, x - half, mid);
      x -= half;
      up = !up;
    }
    final pen = Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = stroke..strokeCap = StrokeCap.round..strokeJoin = StrokeJoin.round..isAntiAlias = true;
    final v = drawn?.value ?? 1;
    if (v < 1) {
      // As far as it has come, which is short of the edge: nothing to cut off.
      final whole = path.computeMetrics().first;
      canvas.drawPath(whole.extractPath(0, whole.length * (size.width + tail) / (size.width + tail + half) * Curves.easeInOutCubic.transform(v)), pen);
      return;
    }
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, 0, size.width + tail, size.height));
    canvas.drawPath(path, pen);
    canvas.restore();
  }

  @override
  bool shouldRepaint(GhostHem old) => old.color != color || old.stroke != stroke || old.tail != tail || old.drawn != drawn;
}

/// Keep the message in place and announce its progress without adding a visible status line.
Widget messageOpacity({required bool sending, required Widget child, bool announce = true}) => Semantics(
      label: sending && announce ? 'Sending…'.t : null,
      child: Opacity(opacity: sending ? 0.6 : 1, child: child),
    );
