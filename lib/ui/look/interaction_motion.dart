// The short animations of controls: a tick, a pulse, a count that rolls. Each plays once, as it appears or changes.
// MotionPreview is there for the motion studio in test/studio/ to slow them down and replay them.
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../motion/lifted.dart' show ApartPaint, Landing, Pose, Posed;
import '../motion/pace.dart';

export '../motion/pace.dart' show UiMotion;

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
  /// page it is in is painted again for it (docs/app/motion.md).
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
        if (cue == Cue.settle || cue == Cue.pulse) {
          final wave = t < .4 ? t / .4 : (1 - t) / .6;
          final amplitude = cue == Cue.settle ? (more ? .08 : .035) : (more ? .22 : .1);
          final k = 1 + amplitude * Curves.easeOut.transform(wave.clamp(0, 1));
          return Pose(wide: k, tall: k);
        }
        final p = style.curve.transform(t), left = 1 - p;
        if (cue == Cue.swap) return Pose(turn: (rtl ? 1 : -1) * (more ? 1 : .28) * left, wide: 1 - .36 * left, tall: 1 - .36 * left);
        // What rises, and a count.
        final k = 1 - (more ? .1 : .03) * left;
        return Pose(by: Offset(0, from * left), wide: k, tall: k, light: p.clamp(0.0, 1.0));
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

/// Studio replays the same frames and timings used by the controls.
enum ControlEffect {
  metrics(560),
  deck(390),
  markRead(350),
  search(340),
  network(320),
  unread(360),
  suggestions(285),
  attachment(320),
  circle(350),
  identity(380),
  pins(400),
  microphone(330),
  callTools(310),
  speaker(490),
  fileMode(320),
  note(430),
  contact(310),
  wallet(440),
  plugin(410),
  feedback(350),
  settings(320);

  const ControlEffect(this.ms);
  final int ms;
  static const stagger = 65;

  bool get fades => switch (this) {
    deck || suggestions || pins || plugin => true,
    _ => false,
  };

  Alignment get origin => switch (this) {
    deck || suggestions => Alignment.bottomCenter,
    pins => Alignment.topCenter,
    _ => Alignment.center,
  };

  /// [control] while [clock] runs, 0 to 1: held as [pose] says, and what is drawn on it drawn as it goes.
  Widget frame(BuildContext context, UiMotion style, Animation<double>? clock, Widget control) {
    // The inbox selector animates between actual tab bounds.
    if (this == network) return control;
    return Posed(
      clock: clock,
      origin: origin,
      touch: false,
      way: (t) => pose(style, t),
      child: switch (this) {
        metrics => ClipPath(clipper: _RingSweep(clock), child: control),
        markRead => ClipRect(clipper: _TickReveal(clock, Directionality.of(context) == TextDirection.rtl), child: control),
        speaker => CustomPaint(foregroundPainter: _SpeakerPulse(clock), child: control),
        _ => control,
      },
    );
  }

  Pose pose(UiMotion style, double t) {
    final strength = style == UiMotion.playful ? 1.25 : 1.0;
    final arc = t == 1 ? 0.0 : math.sin(math.pi * t) * strength;
    final spring = t == 1 ? 0.0 : math.sin(2 * math.pi * t) * (1 - t) * strength;
    final enter = Curves.easeOutCubic.transform(t);
    final rem = 1 - enter;
    double dx = 0, dy = 0, tilt = 0, width = 1, height = 1, opacity = 1;
    switch (this) {
      case ControlEffect.metrics:
        width = height = 1 - .10 * rem;
      case ControlEffect.deck:
        dy = 12 * rem;
        width = height = 1 - .025 * rem;
        opacity = .62 + .38 * enter;
      case ControlEffect.markRead:
        width = height = 1 + .1 * arc;
      case ControlEffect.search:
        tilt = -.3 * arc;
        width = height = 1 + .18 * arc;
      case ControlEffect.suggestions:
        dy = 10 * rem;
        opacity = enter;
        height = 1 - .18 * rem;
      case ControlEffect.identity:
        tilt = .17 * spring;
        width = height = 1 - .17 * spring;
      case ControlEffect.callTools:
        dy = 3 * spring;
        width = height = 1 - .18 * spring;
      case ControlEffect.fileMode:
        dy = -2 * arc;
        width = 1 - .32 * spring;
        height = 1 + .12 * spring;
      case ControlEffect.feedback:
        tilt = .28 * spring;
        width = 1 - .38 * rem;
        dy = 4 * rem;
      case ControlEffect.network:
        break;
      case ControlEffect.unread:
        width = height = 1 - .88 * rem + .35 * arc;
        dy = -2 * arc;
      case ControlEffect.attachment:
        tilt = math.pi / 4 * spring;
        width = height = 1 + .14 * arc;
      case ControlEffect.circle:
        tilt = -.36 * spring;
        width = height = 1 + .22 * arc;
      case ControlEffect.pins:
        dy = -10 * rem;
        tilt = .022 * spring;
        opacity = enter;
      case ControlEffect.microphone:
        width = height = 1 - .35 * spring;
        tilt = -.38 * spring;
      case ControlEffect.speaker:
        width = height = 1 + .095 * arc;
      case ControlEffect.note:
        tilt = -.88 * arc;
      case ControlEffect.contact:
        dy = -2 * arc;
        width = height = 1 + .09 * arc;
      case ControlEffect.wallet:
        width = 1 - .68 * rem;
        dy = 9 * rem - 2 * arc;
        tilt = -.21 * spring;
      case ControlEffect.plugin:
        dy = 9 * rem;
        opacity = .4 + .6 * enter;
      case ControlEffect.settings:
        dx = 3 * arc;
        tilt = .3 * spring;
    }
    return Pose(by: Offset(dx, dy), turn: tilt, wide: width, tall: height, light: fades ? opacity : null);
  }
}

/// Keep the existing metric glyph visible while revealing only its outer track.
class _RingSweep extends CustomClipper<Path> {
  _RingSweep(this.clock) : super(reclip: clock);
  final Animation<double>? clock;
  @override
  Path getClip(Size size) {
    final progress = Curves.easeOutCubic.transform(clock?.value ?? 1);
    final bounds = Offset.zero & size;
    if (progress == 1) return Path()..addRect(bounds);
    return Path()
      ..addOval(bounds.deflate(4))
      ..moveTo(bounds.center.dx, bounds.center.dy)
      ..arcTo(bounds.inflate(1), -math.pi / 2, math.pi * 2 * progress, false)
      ..close();
  }

  @override
  bool shouldReclip(_RingSweep old) => old.clock != clock;
}

class _SpeakerPulse extends CustomPainter {
  _SpeakerPulse(this.clock) : super(repaint: clock);
  final Animation<double>? clock;

  @override
  void paint(Canvas canvas, Size size) {
    final t = clock?.value ?? 1;
    if (t >= 1) return;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = const Color(0xff56d699).withValues(alpha: .75 * (1 - t));
    canvas.drawCircle(size.center(Offset.zero), size.shortestSide / 2 + 2 + 7 * t, pen);
  }

  @override
  bool shouldRepaint(_SpeakerPulse old) => old.clock != clock;
}

extension ControlFeedback on Widget {
  /// Only the incoming selection or newly focused control moves.
  Widget onActivation(BuildContext context, ControlEffect effect, bool active, {bool onInsert = false}) =>
      controlMotion(context, effect, value: active, active: active, onInsert: onInsert);

  /// Play when [value] changes, or once on insertion when it is absent.
  Widget controlMotion(
    BuildContext context,
    ControlEffect effect, {
    Object? value,
    bool active = true,
    int order = 0,
    bool onInsert = false,
  }) {
    final review = context.dependOnInheritedWidgetOfExactType<MotionPreview>();
    if (review != null) return review.wrap(effect, this, value, active, order);
    if (effect == ControlEffect.network) return this;
    return MotionCue(
      value: value,
      enabled: active,
      onInsert: onInsert,
      ms: effect.ms,
      delay: order.clamp(0, 3) * ControlEffect.stagger,
      effect: effect,
      child: this,
    );
  }
}

/// Studio overrides playback for replay, comparison and slow motion.
typedef PreviewBuilder = Widget Function(ControlEffect target, Widget child, Object? value, bool selected, int? order);

class MotionPreview extends InheritedWidget {
  const MotionPreview({super.key, required this.wrap, this.enabled = true, this.speed = 1, required super.child});
  final bool enabled;
  final double speed;
  final PreviewBuilder wrap;

  @override
  bool updateShouldNotify(MotionPreview oldWidget) => oldWidget.wrap != wrap || oldWidget.enabled != enabled || oldWidget.speed != speed;
}
