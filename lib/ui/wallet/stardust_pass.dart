// The invite card with two stars, yours and your friend's, on the referral, Add me and welcome pages.
// The small star flies to whatever gives the link away, and another takes its place.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart' hide StardustIcon;
import '../../art/stardust_icon.dart';
import '../../kit/resting_ticker.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../motion/motion.dart';

const passGold = Color(0xffffdc88);
const passInk = Color(0xff171622);

/// The invite pass. Its jewel is two stars: the large one is whoever holds the pass, the small one is the friend. They rise
/// and sink against each other while it is looked at. The small one comes out from behind the large one as the pass
/// [arrives], and goes into what gives the link or the code away ([PassGives]). Light lies on the foil where the pointer is.
class StardustPass extends StatefulWidget {
  const StardustPass({super.key, required this.headline, this.reward, this.detail, this.actions, this.compact = false, this.arrives = false});

  final String headline;
  final String? reward, detail;
  final Widget? actions;
  final bool compact;

  /// It is what its page is about, and is seen to come. Else it is simply there.
  final bool arrives;

  /// The friend's star goes from the pass keyed [pass] to [mark], outside it perhaps, and [landed] is told as it is there:
  /// at once, where nothing may move.
  static void give(GlobalKey pass, BuildContext mark, VoidCallback landed) {
    final state = pass.currentState;
    state is _StardustPassState ? state._give(mark, landed) : landed();
  }

  @override
  State<StardustPass> createState() => _StardustPassState();
}

class _StardustPassState extends State<StardustPass> with TickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  late final _drift = RestingController(duration: const Duration(seconds: 36));
  late final Ticker _hand;
  final _pose = ValueNotifier((Offset.zero, 0.0));
  final _jewel = GlobalKey();
  bool _active = false, _asked = false;
  Offset? _target;
  Duration _last = Duration.zero;

  /// The small star while it is not in its place, and what takes it there; the light round the edge and through the
  /// large star; and when the next one comes, where one was given away.
  SmallStar? _star;
  SteadyClock? _flight, _light;
  Animation<double>? _rim, _glint;
  Timer? _next;
  bool _given = false;

  /// Told once the star it is about is there, or will not get there: whatever waits for it must not wait for ever.
  VoidCallback? _landed;

  /// One that has come stays, though its list is scrolled past it: it does not come again.
  @override
  bool get wantKeepAlive => widget.arrives;

  @override
  void initState() {
    super.initState();
    _hand = createTicker(_follow);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = !Pace.still(context);
    if (_active != enabled) {
      _active = enabled;
      if (enabled) {
        _drift.repeat();
      } else {
        _drift.stop();
        _target = null;
        _hand.stop();
        _pose.value = (Offset.zero, 0.0);
        _home();
        _dark();
      }
    }
    if (_asked) return;
    _asked = true;
    if (!enabled || !widget.arrives) return;
    // Carried here from a smaller pass, both its stars are there already.
    if (Places.standing(Places.pass) != null) return _shine(after: 340, round: true);
    _comeOut(after: 160);
    _shine(after: 480, round: true);
  }

  @override
  void dispose() {
    _home();
    _dark();
    _drift.dispose();
    _hand.dispose();
    _pose.dispose();
    super.dispose();
  }

  void _home() {
    _next?.cancel();
    _next = null;
    _flight?.dispose();
    _flight = null;
    _star = null;
    _given = false;
    // It may be in the middle of a build that motion was turned off.
    if (_landed case final landed?) scheduleMicrotask(landed);
    _landed = null;
  }

  void _dark() {
    _light?.dispose();
    _light = null;
    _rim = _glint = null;
  }

  /// The friend's star, out from behind the large one and round into its place.
  void _comeOut({int after = 0}) {
    const ms = 620;
    _home();
    const behind = (size: .3, light: 1.0);
    final clock = _flight = SteadyClock(this, after + ms, () => setState(_home));
    _star = _Way(
      clock,
      wait: after / (after + ms),
      curve: Pace.arrive,
      from: (
        (by: SmallStar.large - SmallStar.star, size: behind.size, light: behind.light),
        (by: SmallStar.large - SmallStar.bead, size: behind.size, light: behind.light),
      ),
      to: ({required bool bead}) => SmallStar.home,
      by: const Offset(.98, .6),
    );
  }

  /// Light through the large star and, for [round], from the small one's corner round both sides of the edge until it
  /// closes.
  void _shine({int after = 0, bool round = false}) {
    const ms = 680;
    _dark();
    final all = after + ms, light = _light = SteadyClock(this, all, () => setState(_dark));
    Animation<double> part(double from, double to) => light.way.drive(CurveTween(curve: Interval((after + from * ms) / all, (after + to * ms) / all)));
    if (round) _rim = part(0, 1);
    _glint = part(0, .8);
  }

  /// The friend's star goes into [mark], a button's own, and [landed] is told as it is there. The large one gives another
  /// when the tick there has been read. With none to give it is there at once.
  void _give(BuildContext mark, VoidCallback landed) {
    final jewel = _jewel.currentContext?.findRenderObject(), to = mark.findRenderObject();
    if (!_active || _given || jewel is! RenderBox || to is! RenderBox) return landed();
    final wide = jewel.size.width, small = to.size.shortestSide / (SmallStar.width * wide);
    final now = (_star?.at(bead: false) ?? SmallStar.home, _star?.at(bead: true) ?? SmallStar.home);
    _home();
    _dark();
    _given = true;
    _landed = landed;
    // It may be on its way itself, as the page makes room for it.
    var goal = Offset.zero;
    Offset there() => to.attached && jewel.attached ? goal = (to.localToGlobal(to.size.center(Offset.zero)) - jewel.localToGlobal(Offset.zero)) / wide : goal;
    final clock = _flight = SteadyClock(this, 540, () => setState(() {
      _flight?.dispose();
      _flight = null;
      _star = const _Given();
    }));
    final way = _Way(
      clock,
      curve: const Cubic(.5, 0, .3, 1),
      from: now,
      to: ({required bool bead}) => (by: there() - (bead ? SmallStar.bead : SmallStar.star), size: small, light: 0),
      // Behind the large one on its way.
      by: Offset(SmallStar.large.dx, SmallStar.large.dy + .1),
    );
    clock.way.addListener(() {
      if (_next != null || way.done(bead: false) < _Way.here) return;
      _landed = null;
      landed();
      _next = Timer(CopyAnswer.moment, () => setState(() {
        _comeOut();
        _shine(after: 260);
      }));
    });
    setState(() => _star = way);
  }

  void _aim(Offset? pointer) {
    if (!_active) return;
    final size = context.size!;
    if (size.isEmpty) return;
    _target = pointer == null ? null : Offset((2 * pointer.dx / size.width - 1).clamp(-1, 1), (2 * pointer.dy / size.height - 1).clamp(-1, 1));
    // It comes up where the pointer is, and not on its way there.
    if (_target case final at? when _pose.value.$2 == 0) _pose.value = (at, 0);
    if (!_hand.isActive) {
      _last = Duration.zero;
      _hand.start();
    }
  }

  // Sample the latest target once per frame, even when several mouse events
  // arrive between frames. Leaving, the light goes out where it was.
  void _follow(Duration elapsed) {
    final dt = elapsed - _last;
    _last = elapsed;
    final (point, light) = _pose.value;
    final goal = _target ?? point;
    final level = _target == null ? 0.0 : 1.0;
    double step(int us) => 1 - math.exp(-dt.inMicroseconds / us);
    final p = Offset.lerp(point, goal, step(60000))!;
    final glow = light + (level - light) * step(110000);
    if ((p - goal).distance < .005 && (glow - level).abs() < .005) {
      _hand.stop();
      _pose.value = (goal, level);
    } else {
      _pose.value = (p, glow);
    }
  }

  /// From the pass that was pressed to the one it opens. One on a page nobody sees is nowhere.
  Widget _carried(Widget jewel) {
    final here = Leaving(id: _active ? Places.pass : this, child: jewel);
    return widget.arrives ? CarriedIn(id: Places.pass, child: here) : here;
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
        _carried(StardustIcon(key: _jewel, size: art, drift: _active ? _drift : null, away: _star, glint: _glint)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return LayoutBuilder(
      builder: (context, box) {
        final compact = widget.compact || box.maxWidth < 280;
        final width = box.maxWidth;
        final art = math.min(width * .35, compact ? 82.0 : 150.0);
        final inset = compact ? 16.0 : 20.0;
        final shape = _Ticket(compact);
        return MouseRegion(
          onEnter: (e) => _aim(e.localPosition),
          onHover: (e) => _aim(e.localPosition),
          onExit: (_) => _aim(null),
          child: RepaintBoundary(
            child: Stack(
              children: [
                Positioned.fill(child: RepaintBoundary(child: _Sky(shape: shape, shaded: widget.actions != null))),
                // Under the words and the buttons, which it leaves as they are.
                Positioned.fill(child: RepaintBoundary(child: CustomPaint(painter: _Foil(shape, _pose)))),
                if (_rim case final rim?) Positioned.fill(child: RepaintBoundary(child: CustomPaint(painter: _Round(shape, rim, Directionality.of(context))))),
                Padding(
                  padding: EdgeInsets.fromLTRB(inset, inset, inset, widget.actions == null ? inset : 11),
                  // From the foot up, so the small star is drawn over the button it goes into.
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    verticalDirection: VerticalDirection.up,
                    children: [
                      if (widget.actions case final actions?) ...[actions, const SizedBox(height: 15)],
                      _header(context, compact: compact, art: art),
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

/// What gives the pass's link or code away: [give] says whether it did, and then the friend's star goes into the button's
/// [icon] and is the tick there.
class PassGives extends StatefulWidget {
  const PassGives({super.key, required this.give, required this.icon, required this.size, required this.color, required this.builder});
  final Future<bool> Function() give;
  final LucideIcon icon;
  final double size;
  final Color color;
  final Widget Function(BuildContext context, Widget mark, VoidCallback press) builder;

  @override
  State<PassGives> createState() => _PassGivesState();
}

class _PassGivesState extends State<PassGives> {
  final _mark = GlobalKey();

  Future<void> _press(VoidCallback say) async {
    if (!await widget.give() || !mounted) return;
    final mark = _mark.currentContext, pass = context.findAncestorStateOfType<_StardustPassState>();
    if (mark != null && mark.mounted) pass?._give(mark, say);
  }

  @override
  Widget build(BuildContext context) => CopyAnswer(
    builder: (context, said, say) => widget.builder(
      context,
      CopyMark(key: _mark, said: said, size: widget.size, color: widget.color, child: AppIcon(widget.icon, color: widget.color, size: widget.size, wash: false)),
      () => unawaited(_press(say)),
    ),
  );
}

/// The small star from one place to another, [by] a point beside the straight way, its bead a little after it.
class _Way extends SmallStar {
  _Way(this.clock, {this.wait = 0, required this.curve, required this.from, required this.to, required this.by});
  final SteadyClock clock;

  /// The part of the clock it stands for before it sets out.
  final double wait;
  final Curve curve;
  final (StarPose, StarPose) from;
  final StarPose Function({required bool bead}) to;
  final Offset by;

  static const _behind = .14;

  /// From when on it is there: what is left is its going out.
  static const here = .94;

  /// How much of the way is behind it.
  double done({required bool bead}) {
    final own = ((clock.way.value - wait) / (1 - wait)).clamp(0.0, 1.0);
    return curve.transform((((bead ? own - _behind : own) / (1 - _behind))).clamp(0.0, 1.0));
  }

  @override
  Listenable get moves => clock.way;

  @override
  StarPose at({required bool bead}) {
    final p = done(bead: bead), a = bead ? from.$2 : from.$1, b = to(bead: bead), home = bead ? SmallStar.bead : SmallStar.star;
    final at = (home + a.by) * ((1 - p) * (1 - p)) + by * (2 * p * (1 - p)) + (home + b.by) * (p * p);
    return (by: at - home, size: a.size + (b.size - a.size) * p, light: a.light + (b.light - a.light) * ((p - here) / (1 - here)).clamp(0.0, 1.0));
  }
}

/// Given away, and the next not here yet.
class _Given extends SmallStar {
  const _Given();
  @override
  Listenable get moves => const AlwaysStoppedAnimation(0);
  @override
  StarPose at({required bool bead}) => (by: Offset.zero, size: 1, light: 0);
}

class _Sky extends StatelessWidget {
  const _Sky({required this.shape, required this.shaded});
  final _Ticket shape;

  /// Darker along the foot, where the buttons are.
  final bool shaded;

  @override
  Widget build(BuildContext context) => ClipPath(
    clipper: shape,
    child: DecoratedBox(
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
          if (shaded)
            const Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(begin: Alignment(0, .35), end: Alignment.bottomCenter, colors: [Color(0x00070921), Color(0x95070921)]),
                ),
              ),
            ),
          Positioned.fill(child: CustomPaint(painter: _Engraving(shape))),
        ],
      ),
    ),
  );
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

/// Where the pointer is the sky is a little warmer and the rim takes the light.
class _Foil extends CustomPainter {
  _Foil(this.shape, this.pose) : super(repaint: pose);
  final _Ticket shape;
  final ValueNotifier<(Offset, double)> pose;

  @override
  void paint(Canvas canvas, Size size) {
    final (point, light) = pose.value;
    if (light <= 0) return;
    final path = shape.getClip(size), at = Alignment(point.dx, point.dy).alongSize(size), far = math.min(size.width * .5, size.height * 1.1);
    Color lit(int rgb, double a) => Color(0xff000000 | rgb).withValues(alpha: a * light);
    canvas.drawPath(
      path,
      Paint()
        ..blendMode = BlendMode.plus
        ..shader = RadialGradient(colors: [lit(0xffd9a0, .17), lit(0xc79bff, .08), lit(0xc79bff, 0)], stops: const [0, .45, 1]).createShader(Rect.fromCircle(center: at, radius: far)),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..blendMode = BlendMode.plus
        ..shader = RadialGradient(colors: [lit(0xfff4d6, .95), lit(0xffd68a, .5), lit(0xffd68a, 0)], stops: const [0, .4, 1]).createShader(Rect.fromCircle(center: at, radius: far * 1.1)),
    );
  }

  @override
  bool shouldRepaint(_Foil old) => old.pose != pose || old.shape.compact != shape.compact;
}

/// Light from the small star's corner round both sides of the edge, that lets go of the whole of it as it closes.
class _Round extends CustomPainter {
  _Round(this.shape, this.way, this.reading) : super(repaint: way);
  final _Ticket shape;
  final Animation<double> way;
  final TextDirection reading;

  @override
  void paint(Canvas canvas, Size size) {
    final t = way.value;
    if (t <= 0 || t >= 1) return;
    final edge = shape.getClip(size).computeMetrics().first, length = edge.length;
    final corner = Offset(reading == TextDirection.ltr ? size.width : 0, 0);
    var start = 0.0, near = double.infinity;
    for (var d = 0.0; d < length; d += 6) {
      final off = (edge.getTangentForOffset(d)!.position - corner).distanceSquared;
      if (off < near) (start, near) = (d, off);
    }
    final reach = Pace.follow.transform((t / .72).clamp(0.0, 1.0)) * .5, gone = 1 - Curves.easeOut.transform(((t - .6) / .4).clamp(0.0, 1.0));
    const bits = 24;
    final wide = Paint()
      ..style = PaintingStyle.stroke
      ..blendMode = BlendMode.plus
      ..strokeWidth = 6;
    final fine = Paint()
      ..style = PaintingStyle.stroke
      ..blendMode = BlendMode.plus
      ..strokeWidth = 1.8;
    for (final side in [1, -1]) {
      for (var i = 0; i < bits; i++) {
        final a = reach * i / bits, b = reach * (i + 1) / bits, head = (i + 1) / bits, light = (.25 + .75 * head * head) * gone;
        wide.color = passGold.withValues(alpha: .2 * light);
        fine.color = const Color(0xfffff6de).withValues(alpha: .95 * light);
        final from = start + side * (side > 0 ? a : b) * length, piece = _piece(edge, from, (b - a) * length + .4);
        canvas
          ..drawPath(piece, wide)
          ..drawPath(piece, fine);
      }
    }
  }

  /// [long] of [edge] from [from], past its own beginning where it goes there.
  static Path _piece(PathMetric edge, double from, double long) {
    final a = from % edge.length, b = a + long;
    final path = edge.extractPath(a, math.min(b, edge.length));
    if (b > edge.length) path.addPath(edge.extractPath(0, b - edge.length), Offset.zero);
    return path;
  }

  @override
  bool shouldRepaint(_Round old) => old.way != way || old.reading != reading || old.shape.compact != shape.compact;
}
