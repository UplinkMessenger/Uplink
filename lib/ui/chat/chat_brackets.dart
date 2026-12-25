part of 'chat_rail.dart';

/// Read actual row positions at paint time. No work proportional to the
/// history during scrolling, and no row widgets just to draw the brackets.
class _Brackets extends StatelessWidget {
  const _Brackets({required this.rows, required this.lead, required this.sections, required this.colors, required this.folded,
    required this.linked, required this.onToggle, required this.moves, required this.preview, required this.shown});

  final RenderChatRows rows;
  final int lead;
  final List<ChatSection?> sections;
  final Map<int, Color> colors;
  final Set<int> folded;
  final ValueNotifier<ChatSection?> linked;
  final ValueChanged<ChatSection> onToggle;
  final Listenable moves;
  final ValueListenable<({int mark, double y})?> preview;
  final Animation<double> shown;

  @override
  Widget build(BuildContext context) {
    final painter = _BracketPainter(this, context.tokens.color('app-paper'));
    // The underlying list still receives the down event and can win a
    // vertical drag. Only a completed tap changes the fold.
    return MouseRegion(
      opaque: false,
      onHover: (e) => linked.value = painter.at(e.localPosition.dy),
      onExit: (_) => linked.value = null,
      child: GestureDetector(
        key: const ValueKey('chat-brackets'),
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true, // Each section also has a labelled control in Topics.
        onTapUp: (d) {
          final section = painter.at(d.localPosition.dy);
          if (section != null) onToggle(section);
        },
        child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: painter))),
      ),
    );
  }
}

class _BracketPainter extends CustomPainter {
  _BracketPainter(this.source, this.paper) : super(repaint: source.moves);

  final _Brackets source;
  final Color paper;
  final _hits = <({ChatSection section, double top, double bottom})>[];

  ChatSection? at(double y) => _hits.where((span) => span.top <= y && y < span.bottom).firstOrNull?.section;

  @override
  void paint(Canvas canvas, Size size) {
    _hits.clear();
    final rows = source.rows;
    final view = rows.view;
    if (!rows.attached || view == null || size.isEmpty) return;
    canvas.clipRect(Offset.zero & size);
    final mark = source.preview.value?.mark;
    final active = source.linked.value ?? (!source.shown.isDismissed && mark != null && mark < source.sections.length ? source.sections[mark] : null);
    final x = size.width / 2;
    final limit = math.min(source.sections.length, view.hi.ceil() - source.lead);
    for (int i = math.max(0, view.lo.floor() - source.lead); i < limit;) {
      final section = source.sections[i];
      if (section == null) break;
      i = section.oldest + 1;
      if (section.count < 2 || i + source.lead > rows.heights.length) continue;
      double y(int row) => size.height + rows.scrolled - rows.heights.before(row + source.lead);
      final closed = source.folded.contains(section.oldest);
      final top = y(i), bottom = y(closed ? section.oldest : section.newest);
      final start = math.max(top, 0.0), end = math.min(bottom, size.height);
      if (end <= start) continue;
      final color = source.colors[section.oldest]!;
      final hot = section == active;
      final pen = Paint()
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke
        ..strokeWidth = hot ? 2 : 1.35
        ..color = color.withValues(alpha: hot ? 1 : .68);
      final path = Path()..moveTo(x - 9, top + 4)..quadraticBezierTo(x, top + 4, x, top + 12)
        ..lineTo(x, bottom - 12)..quadraticBezierTo(x, bottom - 4, x - 9, bottom - 4);
      canvas.drawPath(path, pen);
      if (end - start < 36) continue;
      _hits.add((section: section, top: start, bottom: end));
      // Keep the handle in reach, including midway through a tall exchange.
      final center = Offset(x, ((top + bottom) * .5).clamp(start + 18, end - 18));
      final box = RRect.fromRectAndRadius(Rect.fromCenter(center: center, width: 23, height: 23), const Radius.circular(7));
      canvas.drawRRect(box.inflate(3), Paint()..color = paper);
      if (hot) canvas.drawRRect(box, Paint()..color = color);
      canvas.drawRRect(box, pen..color = color);
      pen..color = hot ? paper : color..strokeWidth = 1.8;
      canvas.drawLine(center - const Offset(5, 0), center + const Offset(5, 0), pen);
      if (closed) canvas.drawLine(center - const Offset(0, 5), center + const Offset(0, 5), pen);
    }
  }

  @override
  bool shouldRepaint(_BracketPainter old) => true;
}
