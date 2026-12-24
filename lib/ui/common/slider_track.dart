import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../look/interaction_motion.dart';

/// Shared track for text size, sound and stepped settings. A drag maps to the
/// value directly. Only the thumb's emphasis eases in and out.
class SliderTrack extends StatefulWidget {
  const SliderTrack({super.key, required this.fraction, required this.onChanged, required this.onStep, required this.color, this.mark, this.compact = false});

  final double fraction;
  final ValueChanged<double> onChanged;
  final ValueChanged<int> onStep;
  final Color color;
  final double? mark;
  final bool compact;

  @override
  State<SliderTrack> createState() => _SliderTrackState();
}

class _SliderTrackState extends State<SliderTrack> {
  bool _hover = false, _down = false, _focus = false;

  void _held(bool value) {
    if (_down == value) return;
    setState(() => _down = value);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final motion = UiMotion.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final engaged = _focus || _hover || _down;
    final color = widget.color;
    final small = widget.compact;
    final side = small ? 16.0 : 22.0;
    final height = small ? 4.0 : 6.0;
    final fraction = widget.fraction.clamp(0.0, 1.0);
    final round = BorderRadius.circular(height / 2);
    return Focus(
      onFocusChange: (value) => setState(() => _focus = value),
      onKeyEvent: (_, event) {
        if (event is KeyUpEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        final increase = key == LogicalKeyboardKey.arrowUp || key == (rtl ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowRight);
        final decrease = key == LogicalKeyboardKey.arrowDown || key == (rtl ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft);
        if (!increase && !decrease) return KeyEventResult.ignored;
        widget.onStep(increase ? 1 : -1);
        return KeyEventResult.handled;
      },
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth;
            void at(Offset local) {
              if (w <= 0) return;
              widget.onChanged(((rtl ? w - local.dx : local.dx) / w).clamp(0, 1));
            }

            final x = (w * fraction - side / 2).clamp(0.0, math.max(0.0, w - side)).toDouble();
            final zoom = motion == UiMotion.off ? 1.0 : (_down ? (motion == UiMotion.playful ? 1.26 : 1.16) : (engaged ? 1.08 : 1.0));
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) {
                _held(true);
                at(d.localPosition);
              },
              onTapUp: (_) => _held(false),
              onTapCancel: () => _held(false),
              onHorizontalDragStart: (_) => _held(true),
              onHorizontalDragUpdate: (d) => at(d.localPosition),
              onHorizontalDragEnd: (_) => _held(false),
              onHorizontalDragCancel: () => _held(false),
              child: SizedBox(
                height: small ? 28 : 32,
                child: Stack(
                  alignment: AlignmentDirectional.centerStart,
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      height: height,
                      alignment: AlignmentDirectional.centerStart,
                      decoration: BoxDecoration(color: small ? const Color(0x55FFFFFF) : t.color('app-paper-3'), borderRadius: round),
                      child: Container(
                        width: w * fraction,
                        height: height,
                        decoration: BoxDecoration(color: color, borderRadius: round),
                      ),
                    ),
                    if (widget.mark case final mark?)
                      PositionedDirectional(
                        start: w * mark - 1,
                        child: Container(width: 2, height: 12, color: t.color('app-ink-4')),
                      ),
                    PositionedDirectional(
                      start: x,
                      child: AnimatedScale(
                        scale: zoom,
                        curve: motion.curve,
                        duration: motion.time(_down ? 100 : 180),
                        child: AnimatedContainer(
                          duration: motion.time(140),
                          width: side,
                          height: side,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: small ? color : t.color('app-paper'),
                            border: small ? null : Border.all(color: color, width: 2),
                            boxShadow: [
                              if (!small) ...t.shadowOf('0 1px 4px rgba(0,0,0,0.2)'),
                              BoxShadow(
                                color: color.withValues(alpha: engaged ? .15 : 0),
                                spreadRadius: engaged ? 4 : 0,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
