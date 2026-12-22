import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../app_state.dart';
import 'dialup/bevel.dart' show isBevelChrome;
import 'motion/lifted.dart' show ApartPaint, Landing, Pose, Posed;
import 'motion/motion.dart' show Pace;

part 'control_motion.dart';
part 'motion_preview.dart';

/// Short feedback for direct interactions. Independent of message-content
/// effects, which are authored by the sender. Dial-Up keeps its static chrome.
enum UiMotion {
  off,
  subtle,
  playful;

  static UiMotion of(BuildContext context) {
    final t = GlacierTheme.maybeOf(context);
    if (MediaQuery.maybeDisableAnimationsOf(context) == true || (t != null && (t.reducedMotion || isBevelChrome(t)))) return off;
    return switch (AppState.maybeOf(context)?.motion) {
      'off' => off,
      'playful' => playful,
      _ => subtle,
    };
  }

  Duration time([int ms = 250]) => this == off ? Duration.zero : Duration(milliseconds: ms);
  Curve get curve => this == playful ? const Cubic(.34, 1.56, .64, 1) : const Cubic(.16, 1, .3, 1);
}

enum Cue { rise, pulse, settle, swap, count, halo }

/// Play once on insertion, or only on changes when [value] is supplied.
/// The child keeps its element and semantics throughout. Resting controls
/// allocate no ticker, and list items don't replay when just rebuilt.
class MotionCue extends StatefulWidget {
  const MotionCue({
    super.key,
    required this.child,
    this.cue = Cue.rise,
    this.effect,
    this.value,
    this.enabled = true,
    this.onInsert = false,
    this.ms = 250,
    this.delay = 0,
    this.origin = AlignmentDirectional.center,
  });

  final Widget child;
  final Cue cue;
  final ControlEffect? effect;
  final Object? value;
  final bool enabled, onInsert;
  final int ms, delay;
  final AlignmentGeometry origin;

  @override
  State<MotionCue> createState() => _MotionCueState();
}

class _MotionCueState extends State<MotionCue> with SingleTickerProviderStateMixin {
  AnimationController? _clock;
  Animation<double>? _gone;
  UiMotion? _style;
  int _direction = 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final first = _style == null;
    // An entrance paused on its first frame hides the shape of the control
    // from the skeleton painter. Show its resting state while tickers are off.
    _style = TickerMode.valuesOf(context).enabled ? UiMotion.of(context) : UiMotion.off;
    if (_style == UiMotion.off) _clock?.value = 1;
    if (first && (widget.value == null || widget.onInsert)) _play();
  }

  @override
  void didUpdateWidget(MotionCue old) {
    super.didUpdateWidget(old);
    if (widget.value != old.value) {
      // A short hover or level dip need not interrupt a cue already playing.
      if (widget.effect != null && !widget.enabled) return;
      if (widget.cue == Cue.count && old.value is int && widget.value is int) {
        _direction = (widget.value as int) < (old.value as int) ? -1 : 1;
      }
      _play();
    }
  }

  void _play() {
    if (!widget.enabled || _style == UiMotion.off) {
      _clock?.value = 1;
      return;
    }
    // Audio levels can cross the talking threshold several times per syllable.
    if (widget.effect == ControlEffect.speaker && (_clock?.isAnimating ?? false)) return;
    final clock = _clock ??= AnimationController(vsync: this);
    // How far through itself the cue is, its wait counted out.
    _gone ??= clock.drive(Animatable.fromCallback((raw) => ((raw * (widget.ms + widget.delay) - widget.delay) / widget.ms).clamp(0.0, 1.0)));
    // What only arrives is there before the end of its curve; an arc and a bounce go on until the last of it.
    final arrives = widget.effect == null && _style == UiMotion.subtle && const {Cue.rise, Cue.count, Cue.swap}.contains(widget.cue);
    final whole = widget.ms + widget.delay;
    clock.land(Duration(milliseconds: whole), from: 0, at: arrives ? (widget.delay + widget.ms * Pace.landed) / whole : 1);
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }

  /// Built once for a cue and not on its way: what moves is a finished picture, so neither the control nor the list or
  /// page it is in is painted again for it (docs/motion.md).
  @override
  Widget build(BuildContext context) {
    final style = _style!;
    if (widget.effect case final effect?) return effect.frame(context, style, _gone, widget.child);
    final more = style == UiMotion.playful;
    if (widget.cue == Cue.halo) {
      return ApartPaint(clock: _gone, painter: _Halo(_gone, style.curve, context.tokens.color('app-accent'), more ? 8 : 6), child: widget.child);
    }
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final cue = widget.cue, from = cue == Cue.count ? _direction * 8.0 : (more ? 12.0 : 6.0);
    return Posed(
      clock: _gone,
      origin: cue == Cue.count || cue == Cue.rise ? widget.origin : Alignment.center,
      way: (t) {
        final p = style.curve.transform(t), left = 1 - p;
        switch (cue) {
          case Cue.settle:
          case Cue.pulse:
            final wave = t < .4 ? t / .4 : (1 - t) / .6;
            final amplitude = cue == Cue.settle ? (more ? .08 : .035) : (more ? .22 : .1);
            final k = 1 + amplitude * Curves.easeOut.transform(wave.clamp(0, 1));
            return Pose(wide: k, tall: k);
          case Cue.swap:
            return Pose(turn: (rtl ? 1 : -1) * (more ? 1 : .28) * left, wide: 1 - .36 * left, tall: 1 - .36 * left);
          case Cue.count:
          case Cue.rise:
          case Cue.halo:
            final k = 1 - (more ? .1 : .03) * left;
            return Pose(by: Offset(0, from * left), wide: k, tall: k, light: p.clamp(0.0, 1.0));
        }
      },
      child: widget.child,
    );
  }
}

/// A ring that goes out from a control and is gone.
class _Halo extends CustomPainter {
  _Halo(this.clock, this.curve, this.color, this.reach) : super(repaint: clock);
  final Animation<double>? clock;
  final Curve curve;
  final Color color;
  final double reach;

  @override
  void paint(Canvas canvas, Size size) {
    final out = curve.transform(clock?.value ?? 1).clamp(0.0, 1.0);
    if (out == 1) return;
    final ring = BoxDecoration(
      borderRadius: BorderRadius.circular(999),
      boxShadow: [BoxShadow(color: color.withValues(alpha: .32 * (1 - out)), spreadRadius: reach * out)],
    ).createBoxPainter();
    ring.paint(canvas, Offset.zero, ImageConfiguration(size: size));
    ring.dispose();
  }

  @override
  bool shouldRepaint(_Halo old) => clock != old.clock || curve != old.curve || color != old.color || reach != old.reach;
}

class _TickReveal extends CustomClipper<Rect> {
  _TickReveal(this.clock, this.rtl) : super(reclip: clock);
  final Animation<double>? clock;
  final bool rtl;

  @override
  Rect getClip(Size size) {
    final amount = Curves.easeOutCubic.transform(clock?.value ?? 1);
    return Rect.fromLTWH(rtl ? size.width * (1 - amount) : 0, 0, size.width * amount, size.height);
  }

  @override
  bool shouldReclip(_TickReveal old) => clock != old.clock || rtl != old.rtl;
}
