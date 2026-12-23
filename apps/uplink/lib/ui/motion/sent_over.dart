import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import 'motion.dart';

/// **Travel**, over everything: [child] leaves where [from] stands, as the page it is on goes, and comes down where
/// [to] stands on the page under it (both [Leaving]), drawing a line of light behind it. What is sent is seen to
/// arrive, and what it comes down in ([Settled], [Lands]) waits for it. Where [to] is nowhere to be seen a moment later
/// it goes out where it is. The light is [color], or a circle's [hue].
void sendOver(BuildContext context, {required Object from, required Object to, Color? color, String? hue, required Widget child}) {
  final over = Overlay.maybeOf(context, rootOverlay: true), start = Places.standing(from);
  if (over == null || start == null || Pace.still(context)) return;
  Places.expect(to);
  late final OverlayEntry entry;
  final flight = _Flight(
    from: start,
    to: to,
    color: color,
    onOver: () => entry
      ..remove()
      ..dispose(),
    child: child,
  );
  entry = OverlayEntry(
    builder: (context) => Positioned.fill(
      child: IgnorePointer(
        child: ExcludeSemantics(child: hue == null ? flight : GlacierScope(attrs: {'hue': hue}, child: flight)),
      ),
    ),
  );
  over.insert(entry);
}

class _Flight extends StatefulWidget {
  const _Flight({required this.from, required this.to, required this.color, required this.onOver, required this.child});
  final Rect from;
  final Object to;
  final Color? color;

  /// It has come down, and the last of its light is gone.
  final VoidCallback onOver;
  final Widget child;

  /// On its way, and how long it is waited for at the other end: milliseconds.
  static const ms = 1150, patience = 700;

  /// The part of that it is in the air for: the rest is the light it lands with.
  static const air = .7;

  @override
  State<_Flight> createState() => _FlightState();
}

class _FlightState extends State<_Flight> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this, duration: const Duration(milliseconds: _Flight.ms));
  Rect? _to;
  Timer? _patience;
  bool _down = false, _lost = false;

  @override
  void initState() {
    super.initState();
    _clock.addListener(() {
      if (_clock.value >= _Flight.air) _land();
    });
    _clock.addStatusListener((s) {
      if (s == AnimationStatus.completed) widget.onOver();
    });
    _patience = Timer(const Duration(milliseconds: _Flight.patience), () {
      if (_to == null) setState(() => _lost = true);
    });
    _look();
  }

  void _land() {
    if (_down) return;
    _down = true;
    Places.here(widget.to);
  }

  void _look() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || _lost) return;
    final to = Places.standing(widget.to);
    // Not in the chat yet, or further up it than can be seen.
    if (to == null || !(Offset.zero & MediaQuery.sizeOf(context)).overlaps(to)) {
      WidgetsBinding.instance.scheduleFrame();
      return _look();
    }
    _patience?.cancel();
    setState(() => _to = to);
    unawaited(_clock.forward());
  });

  @override
  void dispose() {
    // Told once the frame it goes in is over: the card is not built again in the middle of it.
    if (!_down) WidgetsBinding.instance.addPostFrameCallback((_) => _land());
    _patience?.cancel();
    _clock.dispose();
    super.dispose();
  }

  static const _goes = Cubic(.5, 0, .3, 1);

  /// Where it is once [p] of the way is behind it: out in a bow, upward where it goes across the window and over the
  /// open middle where it goes up or down it, never past [view]'s edges, and into place.
  static Offset _at(Rect from, Rect to, double p, Size view) {
    final a = from.center, b = to.center, way = b - a, far = way.distance;
    if (far < 1) return b;
    final aside = Offset(-way.dy, way.dx) / far;
    final open = a.dx + b.dx > view.width ? -1 : 1;
    final side = aside.dx * open * way.dy.abs() - aside.dy * way.dx.abs() < 0 ? -1.0 : 1.0;
    final bow = (a + b) / 2 + aside * side * math.min(240.0, far * .6);
    final top = Offset(bow.dx.clamp(24.0, math.max(24.0, view.width - 24)), bow.dy.clamp(24.0, math.max(24.0, view.height - 24)));
    return a * ((1 - p) * (1 - p)) + top * (2 * p * (1 - p)) + b * (p * p);
  }

  @override
  Widget build(BuildContext context) {
    final from = widget.from, view = MediaQuery.sizeOf(context);
    final color = widget.color ?? context.tokens.colorOf('var(--hue, var(--app-ink))');
    final flight = AnimatedBuilder(
      animation: _clock,
      child: widget.child,
      builder: (context, child) {
        // The chat may move up under it: it comes down where its place is by then.
        final to = _to == null ? null : _to = Places.standing(widget.to) ?? _to;
        final p = to == null ? 0.0 : _goes.transform(math.min(1, _clock.value / _Flight.air));
        final at = to == null ? from.center : _at(from, to, p, view);
        final small = from.shortestSide, side = to == null ? small : small + (to.shortestSide - small) * p + 26 * math.sin(math.pi * p);
        return CustomPaint(
          painter: to == null ? null : _Wake(from, to, p, _clock.value, color),
          child: Stack(children: [
            // Down: the card's own is there.
            if (p < 1) Positioned.fromRect(rect: Rect.fromCenter(center: at, width: side, height: side), child: FittedBox(child: child)),
          ]),
        );
      },
    );
    return AnimatedOpacity(opacity: _lost ? 0 : 1, duration: const Duration(milliseconds: Pace.medium), onEnd: widget.onOver, child: flight);
  }
}

/// The line it leaves behind, which follows it in; and the ring it lands with.
class _Wake extends CustomPainter {
  _Wake(this.from, this.to, this.p, this.t, this.color);
  final Rect from, to;
  final double p, t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final tail = _FlightState._goes.transform((t / _Flight.air - .26).clamp(0.0, 1.0));
    const bits = 32;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < bits; i++) {
      final a = tail + (p - tail) * i / bits, b = tail + (p - tail) * (i + 1) / bits, near = (i + 1) / bits;
      pen
        ..strokeWidth = .6 + 2.4 * near
        ..color = color.withValues(alpha: color.a * near * near * .85);
      canvas.drawLine(_FlightState._at(from, to, a, size), _FlightState._at(from, to, b, size), pen);
    }
    final landed = (t - _Flight.air) / (1 - _Flight.air);
    if (landed <= 0) return;
    canvas.drawCircle(
      to.center,
      to.shortestSide * (.5 + 1.3 * Pace.arrive.transform(landed)),
      pen
        ..strokeWidth = 1.6 * (1 - landed) + .3
        ..color = color.withValues(alpha: color.a * .8 * (1 - landed)),
    );
  }

  @override
  bool shouldRepaint(_Wake old) => old.t != t || old.to != to;
}

/// Where something comes down that is on its way over everything ([sendOver] to [id]): its own picture of it is kept back
/// until it has.
class Lands extends StatelessWidget {
  const Lands({super.key, required this.id, required this.child});
  final Object id;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: Places.coming,
    child: Leaving(id: id, child: child),
    builder: (context, coming, child) => Opacity(opacity: coming.contains(id) ? 0 : 1, child: child),
  );
}

/// **Trace** and light, for what is waited for and then is so: a payment. Light runs along its edge while it is
/// [waiting], for as long as anyone would watch; once it is [done] the light closes round it and passes over it. One
/// that was done before it was seen is simply there.
class Settled extends StatefulWidget {
  const Settled({super.key, this.id, required this.waiting, required this.done, required this.color, required this.radius, required this.child});

  /// What it is known by where something may be on its way to it ([sendOver]): not settled before that is here.
  final Object? id;
  final bool waiting, done;
  final Color color;
  final double radius;
  final Widget child;

  /// How long the light runs at the most.
  static const patience = Duration(seconds: 20);

  @override
  State<Settled> createState() => _SettledState();
}

class _SettledState extends State<Settled> {
  Timer? _patience;
  bool _tired = false;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void didUpdateWidget(Settled old) {
    super.didUpdateWidget(old);
    if (widget.waiting != old.waiting) _wait();
  }

  void _wait() {
    _patience?.cancel();
    _patience = null;
    _tired = false;
    if (widget.waiting) {
      _patience = Timer(Settled.patience, () => setState(() => _tired = true));
    }
  }

  @override
  void dispose() {
    _patience?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: Places.coming,
    child: widget.child,
    builder: (context, coming, child) {
      final wait = coming.contains(widget.id), done = widget.done && !wait;
      return LightPass(
        value: done ? true : null,
        color: widget.color,
        radius: widget.radius,
        child: TraceBorder(
          state: done ? Trace.done : wait || widget.waiting && !_tired ? Trace.busy : Trace.none,
          color: widget.color,
          radius: widget.radius,
          child: child!,
        ),
      );
    },
  );
}
