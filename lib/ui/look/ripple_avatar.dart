import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../kit/settings_type.dart';
import '../../kit/semantic_colors.dart';
import '../dialup/parts.dart' show VoiceFace, voiceCorner;
import 'ion_name.dart' show OnIonClock;

/// A face in a call, with wobbly rings going out from it while they talk. [level] is how loud they are now, 0 to 1
/// (packages/uplink_voice/lib/rtc.dart reads it from WebRTC): the rings come and go with it, wobble more the louder it is, and are
/// still when quiet.
class RippleAvatar extends StatelessWidget {
  const RippleAvatar({super.key, required this.name, required this.level, this.size = 44, this.color, this.muted = false, this.ringed = false, this.isolate = false, this.child});

  /// Drawn as the face in the initial's place, where given: their picture (lib/ui/spaces/open_space_view.dart). It is clipped
  /// to the face's shape.
  final Widget? child;

  /// A green ring round the face even while quiet: a call that is on.
  final bool ringed;

  /// Painted in a layer of its own ([VoiceRipples.isolate]): for a face whose voice is followed.
  final bool isolate;
  final String name;
  final double level;
  final double size;
  final Color? color;
  final bool muted;

  /// Louder than this is talking.
  static const talking = 0.04;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = color ?? t.online;
    final letter = (name.replaceAll('@', '').trim().characters.firstOrNull ?? '?').toUpperCase();
    // Dial-Up's and Runestone's: square, or a squircle in the pack's frame, and the rings and the green line with it
    // (lib/ui/dialup/parts.dart's voiceCorner).
    final corner = voiceCorner(t, size);
    if (corner != null) {
      final face = VoiceFace(
        size: size,
        child: child ?? ColoredBox(color: t.color('app-paper-3'), child: Center(child: Text(letter, style: pageText(t, size * 0.4, weight: 'bold', color: t.color('app-ink'))))),
      );
      return SizedBox.square(
        dimension: size,
        child: VoiceRipples(
          level: level,
          muted: muted,
          color: ink,
          reach: size / 2 * 0.6,
          corner: corner,
          isolate: isolate,
          over: (strength) => _FaceLine(strength: strength, ink: ink, ringed: ringed, corner: corner),
          child: face,
        ),
      );
    }
    // As big as the face: the rings spill past it, over what is around, rather than holding a row apart.
    return SizedBox.square(
      dimension: size,
      child: VoiceRipples(
        level: level,
        muted: muted,
        color: ink,
        reach: size / 2 * 0.85,
        isolate: isolate,
        // The ring is drawn over the face, not as the border of its ground: a decoration's border holds what is
        // inside it in by its own width, and a picture was then a square laid inside the ring, its corners cut off
        // by the circle and its four sides flat, short of the edge. Over it, the picture is the whole face,
        // round, and stays one size as the ring thickens and thins with their voice.
        over: (strength) => _FaceRing(strength: strength, ink: ink, rule: t.color('app-rule'), ringed: ringed, face: size),
        child: OverflowBox(
          maxWidth: size,
          maxHeight: size,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(shape: BoxShape.circle, color: t.color('app-paper-3')),
            alignment: Alignment.center,
            clipBehavior: child == null ? Clip.none : Clip.antiAlias,
            child: child ?? Text(letter, style: pageText(t, size * 0.4, weight: 'bold', color: t.color('app-ink'))),
          ),
        ),
      ),
    );
  }
}

/// The ring over a round face, [face] across in the middle of its room: green ([ink]) while they talk, by how strong the
/// rings round it are, and while quiet too where it is [ringed]; else a hairline ([rule]).
class _FaceRing extends CustomPainter {
  _FaceRing({required this.strength, required this.ink, required this.rule, required this.ringed, required this.face}) : super(repaint: strength);
  final ValueListenable<double> strength;
  final Color ink;
  final Color rule;
  final bool ringed;
  final double face;

  @override
  void paint(Canvas canvas, Size size) {
    final strength = this.strength.value;
    Border.all(color: strength > 0.05 ? ink.withValues(alpha: (0.4 + strength * 0.6).clamp(0, 1)) : (ringed ? ink : rule), width: strength > 0.05 || ringed ? 2.5 : 1)
        .paint(canvas, Rect.fromCenter(center: size.center(Offset.zero), width: face, height: face), shape: BoxShape.circle);
  }

  @override
  bool shouldRepaint(_FaceRing old) => old.strength != strength || old.ink != ink || old.rule != rule || old.ringed != ringed || old.face != face;
}

/// [TalkingLine] over a square or squircle face, painted by how strong the rings round it are and not built from it:
/// there while they talk, and while quiet too where it is [ringed].
class _FaceLine extends CustomPainter {
  _FaceLine({required this.strength, required this.ink, required this.ringed, required this.corner}) : super(repaint: strength);
  final ValueListenable<double> strength;
  final Color ink;
  final bool ringed;
  final double corner;

  @override
  void paint(Canvas canvas, Size size) {
    final strength = this.strength.value;
    if (strength <= 0.05 && !ringed) return;
    const width = 2.5;
    final out = corner > 0 ? width : 0.0;
    Border.all(color: strength > 0.05 ? ink.withValues(alpha: (0.4 + strength * 0.6).clamp(0, 1)) : ink, width: width)
        .paint(canvas, (Offset.zero & size).inflate(out), borderRadius: BorderRadius.circular(corner > 0 ? corner + out : 0));
  }

  @override
  bool shouldRepaint(_FaceLine old) => old.strength != strength || old.ink != ink || old.ringed != ringed || old.corner != corner;
}

/// The green line round a square or squircle face ([corner], as lib/ui/dialup/parts.dart's voiceCorner gives it) that
/// is talking or in a call. On a square it is over the face's edge; round a squircle, which is in a resource pack's
/// textured frame, it is just outside it, so the frame is still seen, and takes no room there.
class TalkingLine extends StatelessWidget {
  const TalkingLine({super.key, required this.corner, required this.color, required this.width, required this.child});
  final double corner;
  final Color color;
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final out = corner > 0 ? width : 0.0;
    return Stack(clipBehavior: Clip.none, children: [
      child,
      Positioned(
        left: -out,
        top: -out,
        right: -out,
        bottom: -out,
        child: IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(corner > 0 ? corner + out : 0), border: Border.all(color: color, width: width)))),
      ),
    ]);
  }
}

/// Wobbly rings going out from [child] while someone talks, whatever its shape: a face's circle (no [corner]), or a tile
/// with rounded corners ([corner]). Everywhere someone's talking is drawn, it is these. They spill past the child by up
/// to [reach] and take no room. Nothing is built for them while they move: they are painted, and so is what goes [over]
/// the child by how strong they are. (A build at every frame also lays out whatever [LayoutBuilder] it is in again, and
/// with that paints the whole page round it.) [builder] makes what they go out from at every frame instead, told how
/// strong they are, 0 to 1.
class VoiceRipples extends StatefulWidget {
  const VoiceRipples({super.key, required this.level, required this.reach, this.builder, this.child, this.over, this.muted = false, this.color, this.corner, this.isolate = false})
      : assert((builder == null) != (child == null), 'Either what the rings go out from or what makes it');
  final double level;
  final bool muted;
  final Color? color;
  final double reach;
  final double? corner;
  final Widget Function(BuildContext context, double strength)? builder;
  final Widget? child;

  /// Paints over [child] by how strong the rings are, 0 to 1.
  final CustomPainter Function(ValueListenable<double> strength)? over;

  /// The rings and what they go out from are painted in a layer of their own: they move at every frame while someone
  /// talks, and without it everything round them (a call's whole page) is painted again with them. A layer holds
  /// nothing in, so the rings spill past it as they do without. Not for a face nobody's voice is followed on.
  final bool isolate;

  @override
  State<VoiceRipples> createState() => _VoiceRipplesState();
}

class _VoiceRipplesState extends State<VoiceRipples> with OnIonClock {
  /// How far round they are, 0 to 1 in 1.8 seconds and over again; and how strong.
  final ValueNotifier<double> _time = ValueNotifier(0), _strength = ValueNotifier(0);

  /// How far round they were as they last began to move, and the frame that was in.
  double _from = 0;
  Duration? _began;

  /// How strong they are to be; the last frame they were eased towards it in ([_ease]), and what that went on from: how
  /// strong they were and were to be before it, and the seconds gone since the one before.
  double _want = 0;
  Duration? _eased;
  double _before = 0, _was = 0, _gone = 0;

  bool get _speaking => !widget.muted && widget.level > RippleAvatar.talking;

  @override
  void didUpdateWidget(VoiceRipples old) {
    super.didUpdateWidget(old);
    _follow();
  }

  @override
  void initState() {
    super.initState();
    _follow();
  }

  /// Moves the rings while they talk, until they have faded.
  void _follow() {
    if (_speaking && !moving) {
      _from = _time.value;
      _began = frame;
      moving = true;
    }
    // The rings fade out by themselves once quiet, and are still when they are gone.
    if (!_speaking && _strength.value < 0.02) moving = false;
  }

  @override
  void tick(Duration now) {
    _time.value = (_from + (now - (_began ??= now)).inMicroseconds / 1800000) % 1;
    _ease();
    _follow();
  }

  /// Eased towards how loud they are, by the time gone since they last were: as fast on every screen, however many frames
  /// it draws. The frame a new level comes in takes one [_step] towards it, and one frame takes its own but once, however
  /// often it asks (for a tick, and then as it is built with what is new).
  void _ease() {
    final now = frame;
    if (now == null || now != _eased) {
      _before = _strength.value;
      _was = _want;
      _gone = now == null || _eased == null ? _step : (now - _eased!).inMicroseconds / 1e6;
      _eased = now;
    }
    _want = _speaking ? (0.35 + widget.level * 1.6).clamp(0.0, 1.0) : 0.0;
    _strength.value = _want == _was ? _toward(_before, _want, _gone) : _toward(_toward(_before, _was, _gone - _step), _want, _step);
  }

  /// A frame of a 60 Hz screen, in seconds.
  static const _step = 1 / 60;

  /// [at] once it has gone towards [want] for [seconds]: 0.35 of the way in each [_step] as it grows, 0.08 as it fades.
  static double _toward(double at, double want, double seconds) =>
      seconds <= 0 ? at : at + (want - at) * (1 - math.pow(1 - (want > at ? 0.35 : 0.08), seconds / _step));

  @override
  void dispose() {
    _time.dispose();
    _strength.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ink = widget.color ?? context.tokens.online;
    _ease();
    final painter = _Ripples(time: _time, strength: _strength, color: ink, reach: widget.reach, corner: widget.corner);
    final rings = widget.builder == null
        ? CustomPaint(painter: painter, foregroundPainter: widget.over?.call(_strength), child: widget.child)
        : AnimatedBuilder(animation: Listenable.merge([_time, _strength]), builder: (context, _) => CustomPaint(painter: painter, child: widget.builder!(context, _strength.value)));
    return widget.isolate ? RepaintBoundary(child: rings) : rings;
  }
}

/// Three rings going out from the child's edge by [reach], one after another: [time] is 0 to 1 round the loop, [strength]
/// how strongly they are drawn. A circle's, or with [corner] a rounded rectangle's.
class _Ripples extends CustomPainter {
  _Ripples({required this.time, required this.strength, required this.color, required this.reach, this.corner}) : super(repaint: Listenable.merge([time, strength]));
  final ValueListenable<double> time;
  final ValueListenable<double> strength;
  final Color color;
  final double reach;
  final double? corner;

  /// One of each for every ring there is: a canvas keeps its own copy of what it is handed to draw.
  static final Path _path = Path(), _edge = Path();
  static final Paint _ink = Paint()..style = PaintingStyle.stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final time = this.time.value, strength = this.strength.value;
    if (strength < 0.02) return;
    final c = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    const rings = 3;
    for (var i = 0; i < rings; i++) {
      // Each ring goes out and fades, a third of the way behind the one before.
      final phase = (time + i / rings) % 1.0;
      final out = phase * reach;
      final wobble = 0.06 * strength * (1 - phase * 0.5);
      final path = _path..reset();
      final round = corner;
      if (round == null) {
        final r = radius + out;
        const steps = 64;
        for (var s = 0; s <= steps; s++) {
          final a = s / steps * math.pi * 2;
          // Two waves going round at different speeds: a wobble, not a gear.
          final d = r * (1 + wobble * math.sin(a * 5 + time * math.pi * 4 + i) + wobble * 0.6 * math.sin(a * 3 - time * math.pi * 6));
          final p = c + Offset(math.cos(a) * d, math.sin(a) * d);
          s == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
        }
      } else {
        // The same two waves along a rounded rectangle's edge, as far in and out as the rings have room for.
        final edge = _edge
          ..reset()
          ..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(round)).inflate(out));
        final m = edge.computeMetrics().first;
        // Fewer, gentler waves round something as small as a face: many of them would be spikes there.
        final small = size.shortestSide < 60, fast = small ? 5 : 9, slow = small ? 3 : 5;
        const steps = 240;
        for (var s = 0; s < steps; s++) {
          final at = m.getTangentForOffset(m.length * s / steps)!, a = s / steps * math.pi * 2;
          final d = reach * wobble * (small ? 2 : 4) * (math.sin(a * fast + time * math.pi * 4 + i) + 0.6 * math.sin(a * slow - time * math.pi * 6));
          final p = at.position + Offset(-at.vector.dy, at.vector.dx) * d;
          s == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
        }
      }
      path.close();
      canvas.drawPath(
        path,
        _ink
          ..strokeWidth = 2.2 * (1 - phase) + 0.6
          ..color = color.withValues(alpha: (1 - phase) * 0.7 * strength),
      );
    }
  }

  @override
  bool shouldRepaint(_Ripples old) => old.time != time || old.strength != strength || old.color != color || old.reach != reach || old.corner != corner;
}
