import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../kit/settings_type.dart';
import 'dialup/bevel.dart';

/// A thread attached to its parent channel. The branch follows the leading edge
/// in both reading directions and stretches with the system's text size.
class SidebarThread extends StatelessWidget {
  const SidebarThread({
    super.key,
    required this.title,
    required this.label,
    required this.first,
    required this.last,
    required this.onPress,
    this.onMenu,
    this.trailing,
    this.selected = false,
    this.unread = false,
    this.muted = false,
    this.workspace = false,
  });

  final String title, label;
  final bool first, last, selected, unread, muted, workspace;
  final Widget? trailing;
  final VoidCallback onPress;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bevel = isBevelChrome(t);
    final mark = bevel && !workspace ? 28.0 : t.lenOf('1.875rem');
    final stem = (bevel && !workspace ? 0.0 : t.space(2)) + t.space(3) + mark / 2;
    final bold = selected || unread && !muted;
    final row = GlacierPressable(
      onPressed: onPress,
      onLongPress: onMenu,
      semanticLabel: label,
      builder: (context, state) {
        final active = state.pressed || state.hovered;
        final ink = t.color(bold || active ? 'app-ink' : muted ? 'app-ink-3' : 'app-ink-2');
        return Padding(
          padding: EdgeInsetsDirectional.only(start: stem, end: t.space(2)),
          child: CustomPaint(
            painter: _Branch(
              color: t.color('app-ink-3').withValues(alpha: 0.36),
              last: last,
              rtl: Directionality.of(context) == TextDirection.rtl,
              round: !bevel,
              above: first ? t.space(2) : 0,
              width: mark / 2 + t.space(2),
            ),
            child: Container(
              constraints: BoxConstraints(minHeight: t.lenOf('1.875rem')),
              margin: EdgeInsetsDirectional.only(start: mark / 2 + t.space(3), top: 1, bottom: 1),
              padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(1)),
              decoration: BoxDecoration(
                color: selected ? t.color('app-paper-3') : active ? t.color('app-paper-2') : null,
                borderRadius: bevel ? null : BorderRadius.circular(t.radius('sm')),
              ),
              child: ExcludeSemantics(child: Row(children: [
                Expanded(
                  child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: bold ? 'semibold' : 'regular', color: ink)),
                ),
                if (trailing != null) ...[SizedBox(width: t.space(2)), trailing!],
              ])),
            ),
          ),
        );
      },
    );
    return onMenu == null ? row : GestureDetector(behavior: HitTestBehavior.translucent, onSecondaryTap: onMenu, child: row);
  }
}

class _Branch extends CustomPainter {
  const _Branch({required this.color, required this.last, required this.rtl, required this.round, required this.above, required this.width});
  final Color color;
  final bool last, rtl, round;
  final double above, width;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2, radius = round ? 6.0 : 0.0;
    final path = Path()
      ..moveTo(0, -above)
      ..lineTo(0, mid - radius)
      ..quadraticBezierTo(0, mid, radius, mid)
      ..lineTo(width, mid);
    if (!last) {
      path
        ..moveTo(0, mid - radius)
        ..lineTo(0, size.height);
    }
    canvas.save();
    if (rtl) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    canvas.drawPath(path, Paint()
      ..color = color
      ..strokeWidth = 1.25
      ..style = PaintingStyle.stroke);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Branch old) => old.color != color || old.last != last || old.rtl != rtl || old.round != round || old.above != above || old.width != width;
}
