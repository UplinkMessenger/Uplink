import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../kit/settings_type.dart';
import '../../l10n/words.dart';

/// Where the messages not yet read begin, in a group chat (Matt, 2026-11-16: "Add a "new messages" divider like
/// discord has for all group chats across telegram signal and RCS"): a thin red line across, and a small red "New"
/// at its end. It marks where they began as the chat was opened, and stays there while it is open.
class NewMessagesDivider extends StatelessWidget {
  const NewMessagesDivider({super.key});

  static const red = Color(0xFFDD3A30);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      label: 'New messages',
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: t.space(2)),
        // Wavy like a ghost's hem, running on behind the tag (Matt, 2026-11-18: "Make the new chat marker wavy like a
        // ghost"; "make the new message more wavy and make the wave dissaper behind the tag that says new"). The wave is
        // measured from the tag, not from the far edge: it comes to the line's middle exactly at the tag's edge and
        // runs level under it, whatever the width (Matt, 2026-11-19: "the squiggle always ends in the middle of the
        // "new" tag i suggest starting the squiggle from that end so it's always lined up").
        child: Row(children: [
          Expanded(child: SizedBox(height: t.lenOf('1rem'), child: CustomPaint(painter: GhostHem(color: red, stroke: 2, tail: t.space(2))))),
          Container(
            padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: 1),
            decoration: BoxDecoration(color: red, borderRadius: BorderRadius.circular(t.radius('sm'))),
            child: ExcludeSemantics(child: Text('New', style: pageText(t, t.fontSize('xs'), weight: 'bold', color: const Color(0xFFFFFFFF), height: 1.3))),
          ),
        ]),
      ),
    );
  }
}

/// How many are unread, in a pill large enough to read at a glance (Matt, 2026-11-18: "The notification badges are too
/// small"): at least 1.375rem round, the count in 13-point bold, 99+ past ninety-nine; where no count is known, a dot
/// half as large. In [color], its words in whichever of black and white reads on it, or [ink].
class UnreadBadge extends StatelessWidget {
  const UnreadBadge({super.key, this.count, required this.color, this.ink, this.square = false, this.mentioned = false, this.compact = false});
  final bool compact;
  final int? count;
  final Color color;
  final Color? ink;

  /// Square corners, for Dial-Up's rows.
  final bool square;

  /// Something unread mentions the person: an "@" before the count, as other chat apps mark it (Matt, 2026-11-19:
  /// "Add mentions support to spaces and circles with the @user prefix").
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
      child: Text('${mentioned ? '@' : ''}${n == null || n <= 0 ? '' : (n > 99 ? '99+' : '$n')}', semanticsLabel: mentioned ? 'Mentions you${n == null || n <= 0 ? '' : ', $n unread'}' : null, style: t.textAt(compact ? 10 : 13, weight: 'bold', height: 1.15, color: words)),
    );
  }
}

/// A ghost's hem as a line: a wave rising and falling as deep as it is drawn tall, drawn in [color]. It is measured
/// from its right end, so it always meets that end on its middle line, at the start of a wave, however wide it is;
/// whatever is cut short is at the left. [tail] carries it on level past the right edge, under what stands there (the
/// New tag), so the two join with no gap.
class GhostHem extends CustomPainter {
  const GhostHem({required this.color, this.stroke = 1.5, this.tail = 0});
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
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, 0, size.width + tail, size.height));
    canvas.drawPath(path, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = stroke..strokeCap = StrokeCap.round..strokeJoin = StrokeJoin.round..isAntiAlias = true);
    canvas.restore();
  }

  @override
  bool shouldRepaint(GhostHem old) => old.color != color || old.stroke != stroke || old.tail != tail;
}

/// Keep the message in place and announce its progress without adding a visible status line.
Widget messageOpacity({required bool sending, required Widget child, bool announce = true}) => Semantics(
      label: sending && announce ? 'Sending…'.t : null,
      child: Opacity(opacity: sending ? 0.6 : 1, child: child),
    );
