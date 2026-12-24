import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../kit/gradient_fill.dart';
import '../../kit/settings_type.dart';
import '../../plugins/plugin.dart';
import '../look/interaction_motion.dart';
import 'plugin_art.dart';

/// The featured plugin's artwork. Keep the decorative sample messages out
/// of the accessibility tree and let the surrounding card size the picture.
class SpotlightArt extends StatelessWidget {
  const SpotlightArt({super.key, required this.plugin});

  final GhostPlugin plugin;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: plugin.id == 'translate' && plugin.source == PluginSource.builtIn ? const _Translation() : GlassChip(plugin: plugin, size: 88),
    ),
  );
}

/// A pair of example messages. Scale the entire illustration together.
class _Translation extends StatelessWidget {
  const _Translation();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget bubble(String text, {bool reply = false}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
      decoration: BoxDecoration(
        color: reply ? const Color(0xff8ef4dc) : const Color(0xfff2fffc),
        boxShadow: const [BoxShadow(color: Color(0x33031a24), blurRadius: 18, offset: Offset(0, 8))],
        borderRadius: BorderRadius.circular(22).copyWith(bottomLeft: Radius.circular(reply ? 22 : 4), bottomRight: Radius.circular(reply ? 4 : 22)),
      ),
      child: Text(
        text,
        textDirection: TextDirection.ltr,
        textScaler: TextScaler.noScaling,
        style: pageText(t, 23, weight: 'semibold', tracking: -.7, color: const Color(0xff07333a)),
      ),
    );
    return SizedBox(
      width: 184,
      height: 132,
      child: Stack(
        children: [
          Positioned(left: 2, top: 6, child: MotionCue(child: bubble('¡Hola!'))),
          Positioned(right: 2, bottom: 6, child: MotionCue(delay: 90, child: bubble('Hello!', reply: true))),
        ],
      ),
    );
  }
}

/// Keep the lines behind the illustration as the card grows with its text.
/// The start edge stays dark for the title in both reading directions.
class SpotlightBackdrop extends CustomPainter {
  const SpotlightBackdrop({required this.compact, required this.direction});

  final bool compact;
  final TextDirection direction;

  /// How many times it has been drawn, counted in a test (test/ui/workspace/perf_audit6_workspace_test.dart).
  @visibleForTesting
  static int debugPaints = 0;

  @override
  void paint(Canvas canvas, Size size) {
    debugPaints++;
    final w = size.width, h = size.height;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    if (direction == TextDirection.rtl) {
      canvas.translate(w, 0);
      canvas.scale(-1, 1);
    }
    const gradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xff0c2737), Color(0xff0e4350), Color(0xff0a6565)],
    );
    final rect = Offset.zero & size;
    canvas.pourRect(rect, Paint()..shader = gradient.createShader(rect));
    final center = Offset(w * .78, compact ? 54 : h / 2);
    final radius = math.min(w * .38, compact ? 128.0 : 280.0);
    final light = Rect.fromCircle(center: center, radius: radius);
    const glow = RadialGradient(colors: [Color(0x5511caae), Color(0x0011caae)]);
    canvas.pourRect(rect, Paint()..shader = glow.createShader(light));
    canvas.translate(center.dx, center.dy);
    if (compact) canvas.scale(1, .7);
    final pen = Paint()
      ..strokeWidth = .9
      ..style = PaintingStyle.stroke
      ..shader = const RadialGradient(
        colors: [Color(0x7090ecdc), Color(0x3690ecdc), Color(0x0090ecdc)],
        stops: [0, .62, 1],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: radius));
    final rings = compact ? 18 : 28;
    for (var i = 0; i < rings; i++) {
      final f = i / (rings - 1);
      canvas.save();
      canvas.rotate(-.62 + f * .9);
      canvas.pourOval(Rect.fromCenter(center: Offset.zero, width: radius * (.53 + f * 1.52), height: radius * (.41 + f * .85)), pen);
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(SpotlightBackdrop old) => old.compact != compact || old.direction != direction;
}
