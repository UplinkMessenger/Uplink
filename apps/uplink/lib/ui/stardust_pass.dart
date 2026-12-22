import 'dart:math' as math;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../app_seen.dart';
import '../art/app_icon.dart';
import '../kit/resting_ticker.dart';
import '../kit/settings_type.dart';
import '../l10n/words.dart';
import 'interaction_motion.dart';

const passGold = Color(0xffffdc88);
const passInk = Color(0xff171622);

/// The jewel drifts gently. Only the pointer moves the card and its reflection.
class StardustPass extends StatefulWidget {
  const StardustPass({super.key, required this.headline, this.reward, this.detail, this.actions, this.compact = false});

  final String headline;
  final String? reward, detail;
  final Widget? actions;
  final bool compact;

  @override
  State<StardustPass> createState() => _StardustPassState();
}

class _StardustPassState extends State<StardustPass> with TickerProviderStateMixin {
  late final _drift = RestingController(duration: const Duration(seconds: 36));
  late final Ticker _tilt;
  final _pose = ValueNotifier((Offset.zero, 0.0));
  bool _active = false;
  Offset? _target;
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _tilt = createTicker(_follow);
    AppSeen.follow();
    AppSeen.front.addListener(_float);
  }

  /// The jewel drifts while the app is in front, and rests behind another window where it was.
  void _float() {
    if (!_active || !AppSeen.front.value) {
      _drift.stop();
    } else if (!_drift.isAnimating) {
      _drift.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled && UiMotion.of(context) != UiMotion.off;
    if (_active == enabled) return;
    _active = enabled;
    _float();
    if (!enabled) {
      _target = null;
      _tilt.stop();
      _pose.value = (Offset.zero, 0.0);
    }
  }

  @override
  void dispose() {
    AppSeen.front.removeListener(_float);
    _drift.dispose();
    _tilt.dispose();
    _pose.dispose();
    super.dispose();
  }

  void _aim(Offset? pointer) {
    if (!_active) return;
    final size = context.size!;
    if (size.isEmpty) return;
    _target = pointer == null ? null : Offset((2 * pointer.dx / size.width - 1).clamp(-1, 1), (2 * pointer.dy / size.height - 1).clamp(-1, 1));
    if (!_tilt.isActive) {
      _last = Duration.zero;
      _tilt.start();
    }
  }

  // Sample the latest target once per frame, even when several mouse events
  // arrive between frames. Let the reflection fade more slowly on exit.
  void _follow(Duration elapsed) {
    final dt = elapsed - _last;
    _last = elapsed;
    final (point, light) = _pose.value;
    final goal = _target ?? Offset.zero;
    final level = _target == null ? 0.0 : 1.0;
    final step = 1 - math.exp(-dt.inMicroseconds / (_target == null ? 60000 : 40000));
    final p = Offset.lerp(point, goal, step)!;
    final glow = light + (level - light) * step;
    if ((p - goal).distance < .005 && (glow - level).abs() < .005) {
      _tilt.stop();
      _pose.value = (goal, level);
    } else {
      _pose.value = (p, glow);
    }
  }

  // Keep the hit area still while the card tips toward the pointer.
  Widget _surface(_Ticket shape, Widget card) {
    return MouseRegion(
      onEnter: (e) => _aim(e.localPosition),
      onHover: (e) => _aim(e.localPosition),
      onExit: (_) => _aim(null),
      child: RepaintBoundary(
        child: ValueListenableBuilder(
          valueListenable: _pose,
          child: RepaintBoundary(child: card),
          builder: (context, pose, child) {
            final (p, light) = pose;
            return Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..setEntry(3, 2, -1 / 1050)
                ..rotateX(p.dy * .055)
                ..rotateY(-p.dx * .065),
              child: ClipPath(
                clipper: shape,
                child: CustomPaint(foregroundPainter: _Foil(p, light), child: child),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _header(BuildContext context, {required bool compact, required double art}) {
    final t = context.tokens;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  const StardustIcon(size: 16),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      'Stardust for Two'.t,
                      style: pageText(t, 13, weight: 'semibold', color: passGold, tracking: .25),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              Text(
                widget.headline,
                style: pageText(t, compact ? 17 : 18, weight: 'semibold', color: const Color(0xfffff8ed), height: 1.16, tracking: -.3),
              ),
              if (widget.reward case final reward?)
                ShaderMask(
                  blendMode: BlendMode.srcIn,
                  shaderCallback: (rect) => _gold.createShader(rect),
                  child: Text(reward, style: pageText(t, compact ? 23 : 27, weight: 'bold', height: 1.12, tracking: -.8)),
                ),
              if (widget.detail case final detail?) ...[const SizedBox(height: 5), Text(detail, style: pageText(t, 13, color: const Color(0xffe2def1), height: 1.35))],
            ],
          ),
        ),
        const SizedBox(width: 8),
        StardustIcon(size: art, drift: _active ? _drift : null),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final compact = widget.compact || box.maxWidth < 280;
        final width = box.maxWidth;
        final art = math.min(width * .35, compact ? 82.0 : 150.0);
        final inset = compact ? 16.0 : 20.0;
        final shape = _Ticket(compact);
        return _surface(
          shape,
          DecoratedBox(
            decoration: const BoxDecoration(
              color: Color(0xff0b0c23),
              image: DecorationImage(image: AssetImage('assets/art/stardust-sky.webp'), fit: BoxFit.cover, alignment: Alignment(.35, -.45), matchTextDirection: true),
            ),
            child: Stack(
              children: [
                // Keep the sky continuous, with a little shade under the copy and code.
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: AlignmentDirectional.centerStart,
                        end: AlignmentDirectional.centerEnd,
                        stops: [0, .47, .72],
                        colors: [Color(0x47070921), Color(0x71070921), Color(0x00070921)],
                      ),
                    ),
                  ),
                ),
                if (widget.actions != null)
                  const Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(begin: Alignment(0, .35), end: Alignment.bottomCenter, colors: [Color(0x00070921), Color(0x95070921)]),
                      ),
                    ),
                  ),
                Positioned.fill(child: CustomPaint(painter: _Engraving(shape))),
                Padding(
                  padding: EdgeInsets.fromLTRB(inset, inset, inset, widget.actions == null ? inset : 11),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _header(context, compact: compact, art: art),
                      if (widget.actions case final actions?) ...[const SizedBox(height: 15), actions],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

const _gold = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xfff9ba58), Color(0xfffff4c7), Color(0xffffd478), Color(0xffffedb1), Color(0xfffcaf61)],
);

class _Ticket extends CustomClipper<Path> {
  const _Ticket(this.compact);
  final bool compact;

  @override
  Path getClip(Size size, [double inset = 0]) {
    final rect = (Offset.zero & size).deflate(inset);
    final y = compact ? size.height / 2 : size.height - 105;
    final edge = Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(19 - inset)));
    final cut = Path()
      ..addOval(Rect.fromCircle(center: Offset(0, y), radius: 6 + inset))
      ..addOval(Rect.fromCircle(center: Offset(size.width, y), radius: 6 + inset));
    return Path.combine(PathOperation.difference, edge, cut);
  }

  @override
  bool shouldReclip(_Ticket oldClipper) => compact != oldClipper.compact;
}

/// The sky shows between the two edges of the foil rim.
class _Engraving extends CustomPainter {
  const _Engraving(this.shape);
  final _Ticket shape;

  static const _rim = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xffffbf63), Color(0xfffff4c7), Color(0xff9fe4ff), Color(0xffffc1ec), Color(0xffffcf68), Color(0xfffff3c8)],
  );

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final area = Offset.zero & size;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..shader = _rim.createShader(area)
      ..strokeWidth = 2.8;
    canvas.drawPath(shape.getClip(size), paint);
    paint
      ..strokeWidth = .7
      ..color = const Color(0x88ffffff);
    canvas.drawPath(shape.getClip(size, 5), paint);
    for (final point in [const Offset(11, 11), Offset(w - 11, 11), Offset(11, h - 11), Offset(w - 11, h - 11)]) {
      canvas.drawCircle(point, 1.45, Paint()..color = passGold);
    }
  }

  @override
  bool shouldRepaint(_Engraving old) => old.shape.compact != shape.compact;
}

class _Foil extends CustomPainter {
  const _Foil(this.point, this.light);
  final Offset point;
  final double light;

  @override
  void paint(Canvas canvas, Size size) {
    if (light <= 0) return;
    final area = Offset.zero & size;
    final center = Alignment(point.dx, point.dy).alongSize(size);
    final width = size.width * .46;
    final band = Rect.fromCenter(center: center, width: width, height: width);
    final slope = .27 + .1 * point.dy;
    final paint = Paint()..color = const Color(0xffffffff).withValues(alpha: light);
    canvas.drawRect(
      area,
      paint
        ..shader = LinearGradient(
          begin: Alignment(-1, -slope),
          end: Alignment(1, slope),
          colors: const [Color(0x00a68bff), Color(0x1ba68bff), Color(0x206afaff), Color(0x30fff9de), Color(0x20ff9fda), Color(0x00ffc763)],
          stops: const [0, .28, .43, .5, .66, 1],
        ).createShader(band),
    );
    canvas.drawRect(area, paint..shader = const RadialGradient(colors: [Color(0x32fff3c9), Color(0x00ffe7c6)]).createShader(band));
  }

  @override
  bool shouldRepaint(_Foil old) => old.point != point || old.light != light;
}
