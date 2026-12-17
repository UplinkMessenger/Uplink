import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../art/app_icon.dart';
import '../art/lucide.g.dart';
import '../l10n/words.dart';

/// The signal is still until touched, typed into or explicitly played. Only the
/// username feeds it, never a password, verification code or recovery words.
class SignalWave extends StatefulWidget {
  const SignalWave({super.key, required this.username, required this.signIn, required this.fadeEdges});

  final TextEditingController username;
  final bool signIn;
  final bool fadeEdges;

  @override
  State<SignalWave> createState() => _SignalWaveState();
}

class _SignalWaveState extends State<SignalWave> with SingleTickerProviderStateMixin {
  late final _signal = _Signal(this);
  late String _lastName;
  bool _reduce = false;
  bool _playing = false;
  bool _paused = false;
  int? _pointer;

  bool get _interactive => _playing || (!_paused && !_reduce);

  @override
  void initState() {
    super.initState();
    _listen();
  }

  void _listen() {
    _lastName = widget.username.text;
    widget.username.addListener(_edit);
  }

  @override
  void didUpdateWidget(SignalWave oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.username != oldWidget.username) {
      oldWidget.username.removeListener(_edit);
      _listen();
    }
  }

  void _edit() {
    if (_lastName == widget.username.text) return;
    _lastName = widget.username.text;
    if (_interactive) _signal.pulse(0, .96);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.disableAnimationsOf(context) || context.tokens.reducedMotion;
    if (reduce && !_reduce) {
      _playing = false;
      _pointer = null;
      _signal.stop();
    }
    _reduce = reduce;
  }

  void _toggle() {
    setState(() {
      _playing = !_playing;
      _paused = !_playing;
      _pointer = null;
      if (_playing) {
        _signal.play();
      } else {
        _signal.stop();
      }
    });
  }

  void _aim(Offset position) {
    final size = context.size!;
    final x = (2 * position.dx / size.width - 1).clamp(-1.0, 1.0);
    final y = (2 * position.dy / size.height - 1).clamp(-1.0, 1.0);
    _signal.aim(Offset(x, y), pressed: _pointer != null);
  }

  void _release(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _signal.release(pressed: true);
  }

  @override
  void dispose() {
    widget.username.removeListener(_edit);
    _signal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = t.color('app-ink');
    final paper = t.color('app-paper');
    final clear = paper.withValues(alpha: 0);
    final artwork = CustomPaint(
      painter: _GridPainter(ink),
      child: RepaintBoundary(child: CustomPaint(painter: _WavePainter(_signal, ink, widget.signIn ? 1.7 : 0))),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        MouseRegion(
          cursor: _interactive ? SystemMouseCursors.grab : MouseCursor.defer,
          onHover: (e) {
            if (_interactive && _pointer == null) _aim(e.localPosition);
          },
          onExit: (_) {
            if (_interactive && _pointer == null) _signal.release(pressed: false);
          },
          // Observing the pointer leaves vertical page scrolling available on a short screen.
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) {
              if (!_interactive || _pointer != null) return;
              _pointer = e.pointer;
              _aim(e.localPosition);
              _signal.pulse(_signal.target.dx, .82);
            },
            onPointerMove: (e) {
              if (e.pointer == _pointer) _aim(e.localPosition);
            },
            onPointerUp: _release,
            onPointerCancel: _release,
            // In a wide window the strands end inside the page instead of at the screen edge.
            child: widget.fadeEdges
                ? DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [paper, clear, clear, paper], stops: const [0, .14, .86, 1]),
                    ),
                    child: artwork,
                  )
                : artwork,
          ),
        ),
        PositionedDirectional(
          end: t.space(6) - 6,
          bottom: 0,
          child: GlacierPressable(
            key: const ValueKey('signal-play'),
            semanticLabel: _playing ? 'Pause signal waves'.t : 'Play signal waves'.t,
            onPressed: _toggle,
            builder: (context, state) => SizedBox.square(
              dimension: 44,
              child: Center(
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: t.color(state.hovered || state.pressed ? 'app-paper-3' : 'app-paper-2'),
                    border: Border.all(color: state.focused ? ink : t.color('app-rule')),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: AppIcon(_playing ? Lucide.pause : Lucide.play, size: 15, color: ink, wash: false),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Drive only the painter. A short burst of ripples needs no frames once it settles.
class _Signal extends ChangeNotifier {
  _Signal(TickerProvider vsync) {
    _ticker = vsync.createTicker(_step);
  }

  late final Ticker _ticker;
  Duration _last = Duration.zero;
  bool _playing = false;
  bool _over = false;
  double _lastDrag = 0;
  double time = 0;
  double drift = 0;
  Offset pull = Offset.zero;
  Offset target = Offset.zero;
  final ripples = <({double x, double time, double energy})>[];

  void _wake() {
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void play() {
    _playing = true;
    _wake();
  }

  void stop() {
    _ticker.stop();
    _playing = _over = false;
    ripples.clear();
    pull = target = Offset.zero;
    notifyListeners();
  }

  void pulse(double x, double energy) {
    if (ripples.length == 5) ripples.removeAt(0);
    ripples.add((x: x, time: time, energy: energy));
    _wake();
  }

  void aim(Offset point, {required bool pressed}) {
    if (!_over) {
      _over = true;
      pull = Offset(point.dx, 0);
      pulse(point.dx, .36);
    }
    if (pressed && (point.dx - target.dx).abs() > .03 && time - _lastDrag > .085) {
      _lastDrag = time;
      pulse(point.dx, .48);
    }
    target = Offset(point.dx, point.dy * (pressed ? 1.1 : .59));
    _wake();
  }

  void release({required bool pressed}) {
    if (pressed) pulse(target.dx, 1.2);
    _over = false;
    target = Offset(target.dx, 0);
    _wake();
  }

  void _step(Duration elapsed) {
    // A covered route can be ticker-muted for an arbitrarily long time.
    final dt = ((elapsed - _last).inMicroseconds / Duration.microsecondsPerSecond).clamp(0.0, .045);
    _last = elapsed;
    time += dt;
    if (_playing) drift += dt * .85;
    pull = Offset.lerp(pull, target, 1 - math.exp(-dt * 13))!;
    ripples.removeWhere((r) => time - r.time >= 1.6);
    if (!_playing && ripples.isEmpty && (target - pull).distanceSquared < .000001) {
      pull = target;
      _ticker.stop();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}

/// The dot grid and centre line stay put when the strands repaint.
class _GridPainter extends CustomPainter {
  const _GridPainter(this.ink);
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final pen = Paint();
    for (double y = h / 2 % 15; y < h; y += 15) {
      final fade = (math.min(y, h - y) / (h * .16)).clamp(0.0, 1.0);
      pen.color = ink.withValues(alpha: .19 * fade);
      for (double x = w / 2 % 15; x < w; x += 15) {
        canvas.drawCircle(Offset(x, y), 1.15, pen);
      }
    }
    pen.color = ink.withValues(alpha: .18);
    pen.strokeWidth = 1;
    canvas.drawLine(Offset(0, h / 2), Offset(w, h / 2), pen);
  }

  @override
  bool shouldRepaint(_GridPainter old) => ink != old.ink;
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.signal, this.ink, this.start) : super(repaint: signal);

  final _Signal signal;
  final Color ink;
  final double start;

  // Each column shares the displacement of the same wavefront across all 27 strands.
  static const _samples = 190;
  static double _x(int j) => 2 * j / _samples - 1;
  static final _envelope = List.generate(_samples + 1, (j) => math.exp(-3.6 * _x(j) * _x(j)));
  final _phase = List.filled(_samples + 1, 0.0);
  final _swell = List.filled(_samples + 1, 0.0);
  final _pull = List.filled(_samples + 1, 0.0);

  static double _tanh(double x) => 2 / (1 + math.exp(-2 * x)) - 1;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    if (size.isEmpty) return;
    final pen = Paint();
    pen.strokeWidth = 1;
    final phase = start + signal.drift + .09 * math.sin(1.3 * signal.drift);
    final breath = 1 + .05 * math.sin(2.1 * signal.drift);
    for (int j = 0; j <= _samples; j++) {
      final x = _x(j);
      final d = x - signal.pull.dx;
      final pull = math.exp(-10 * d * d) * signal.pull.dy;
      double shift = 0;
      for (final ripple in signal.ripples) {
        final age = signal.time - ripple.time;
        final r = (x - ripple.x).abs() - age * 1.7;
        shift += math.cos(13 * r) * ripple.energy * math.exp(-17 * r * r - 1.34 * age) * math.min(1, age * 17);
      }
      _phase[j] = phase + .8 * _tanh(shift * .55) + pull * .45;
      _swell[j] = 16 * _tanh(shift * .88);
      _pull[j] = pull;
    }

    pen.style = PaintingStyle.stroke;
    pen.strokeJoin = StrokeJoin.round;
    final path = Path();
    for (int i = 0; i < 27; i++) {
      final p = i * .11;
      final gain = 1 - .13 * math.cos(p * 4);
      final swell = .84 + .16 * math.cos(p * 2);
      final tug = 36 + 4 * math.sin(p);
      pen.color = ink.withValues(alpha: .34 + .6 * math.cos(i / 7).abs());
      path.reset();
      for (int j = 0; j <= _samples; j++) {
        final x = _x(j);
        final shape = 56 * math.sin(6 * x + p + _phase[j]) * math.cos(2.8 * x - p * .36) + 13 * math.sin(13 * x - p * .2 + _phase[j]);
        var y = (_envelope[j] * shape * breath + (p - 1.45) * 8) * gain + _swell[j] * swell + _pull[j] * tug;
        // Compress peaks near the edges so even a strong pull keeps the lines inside the art.
        if (y.abs() > 62) y = y.sign * (62 + 14 * _tanh((y.abs() - 62) / 14));
        final py = h * (.5 + y / 160);
        if (j == 0) {
          path.moveTo(0, py);
        } else {
          path.lineTo(w * j / _samples, py);
        }
      }
      canvas.drawPath(path, pen);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => signal != old.signal || ink != old.ink || start != old.start;
}
