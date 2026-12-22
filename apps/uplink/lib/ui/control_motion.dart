part of 'interaction_motion.dart';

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
