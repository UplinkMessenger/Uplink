import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../app_state.dart';
import 'dialup/bevel.dart' show isBevelChrome;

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

enum Cue { rise, pulse, settle, swap, ticks, count, reply, halo }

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
    final clock = _clock ??= AnimationController(vsync: this)..addListener(() => setState(() {}));
    clock.duration = Duration(milliseconds: widget.ms + widget.delay);
    clock.forward(from: 0);
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final raw = _clock?.value ?? 1;
    final progress = ((raw * (widget.ms + widget.delay) - widget.delay) / widget.ms).clamp(0.0, 1.0);
    if (widget.effect case final effect?) return effect.frame(context, _style!, progress, widget.child);
    final more = _style == UiMotion.playful;
    final p = _style!.curve.transform(progress);
    final visible = p.clamp(0.0, 1.0);
    final left = 1 - p;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    switch (widget.cue) {
      case Cue.halo:
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            boxShadow: visible == 1
                ? null
                : [
                    BoxShadow(
                      color: context.tokens.color('app-accent').withValues(alpha: .32 * (1 - visible)),
                      spreadRadius: (more ? 8 : 6) * visible,
                    ),
                  ],
          ),
          child: widget.child,
        );
      case Cue.settle:
      case Cue.pulse:
        final wave = progress < .4 ? progress / .4 : (1 - progress) / .6;
        final amplitude = widget.cue == Cue.settle ? (more ? .08 : .035) : (more ? .22 : .1);
        return Transform.scale(scale: 1 + amplitude * Curves.easeOut.transform(wave.clamp(0, 1)), child: widget.child);
      case Cue.swap:
        return Transform.rotate(
          angle: (rtl ? 1 : -1) * (more ? 1 : .28) * left,
          child: Transform.scale(scale: 1 - .36 * left, child: widget.child),
        );
      case Cue.ticks:
        return Transform.scale(
          scale: 1 + (more ? .16 : .08) * 4 * progress * (1 - progress),
          child: ClipRect(clipper: _TickReveal(visible, rtl), child: widget.child),
        );
      case Cue.reply:
        return ClipRect(
          child: Align(
            alignment: Alignment.bottomCenter,
            heightFactor: visible,
            child: Opacity(
              opacity: visible,
              child: Transform.translate(offset: Offset(0, 8 * left), child: widget.child),
            ),
          ),
        );
      case Cue.count:
      case Cue.rise:
        final dy = widget.cue == Cue.count ? _direction * 8.0 : (more ? 12.0 : 6.0);
        return Opacity(
          opacity: visible,
          child: Transform(
            alignment: widget.origin,
            transform: Matrix4.identity()
              ..translateByDouble(0, dy * left, 0, 1)
              ..scaleByDouble(1 - (more ? .1 : .03) * left, 1 - (more ? .1 : .03) * left, 1, 1),
            child: widget.child,
          ),
        );
    }
  }
}

class _TickReveal extends CustomClipper<Rect> {
  const _TickReveal(this.amount, this.rtl);
  final double amount;
  final bool rtl;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(rtl ? size.width * (1 - amount) : 0, 0, size.width * amount, size.height);

  @override
  bool shouldReclip(_TickReveal old) => amount != old.amount || rtl != old.rtl;
}
