/// Ion Thruster draws a plume over a cached, gradient-lit name.
///
/// [IonClock] drives visible, animated names. The text remains in the
/// layout for baseline alignment and accessibility.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../kit/resting_ticker.dart';
import '../kit/gradient_fill.dart';
import 'name_raster_cache.dart';

/// The one clock every Ion name on screen runs by: started as the first is shown, stopped as the last goes, and
/// ticking [fps] times a second, which is smooth for a flicker and half the work of every frame.
///
/// It runs only while the app is in front. Every tick redraws each moving piece into its picture and then the whole
/// window, and one nameplate left on screen kept Uplink at most of a processor core for as long as it was open,
/// behind other windows too (the performance audit of 2026-12-11, finding 4; Matt's 0.13.62). In the background the
/// pieces hold the picture they had, and go on from it when the app is in front again.
///
/// Nor does it run while none of them is on the screen. A list builds its rows up to 250 points past its edge and paints
/// none of those, and one moving plate among them had the whole window drawn thirty times a second with nothing in it
/// changed. So the clock goes by who asks it the time while painting ([seconds]): after two ticks that nobody did, it
/// stands. Those two have left every piece due to be painted, so one that comes into view is, in that very frame, and
/// the clock goes on from where it stood.
///
/// Between two ticks it asks for no frame. A ticker left running asks for one at every refresh of the screen, 60 or
/// 120 a second, and each is a whole scene sent to be drawn though only 30 differ; so after a tick the ticker is muted
/// until only the refresh the next one comes with is ahead.
///
/// What moves in a call and in a recording ([OnIonClock]: the rings round a face, the banner's beat, a meter's bars)
/// goes by its ticks too, so that all that moves on a page is drawn in the same frames. Those are not held behind other
/// windows, as they never were: the clock then runs for them alone, and the names' own time ([seconds]) stands.
class IonClock extends ChangeNotifier {
  IonClock._();
  static final instance = IonClock._();

  static const fps = 30;

  /// The shared ticker has no widget owner. Respect the local ticker mode
  /// so a covered route or the app behind the mini window can't keep it alive.
  static bool canMove(BuildContext context) =>
      TickerMode.valuesOf(context).enabled &&
      !(MediaQuery.maybeDisableAnimationsOf(context) ?? false) &&
      !context.tokens.reducedMotion;

  /// How far short of its moment, in seconds, a tick is still taken. At 60 or 120 refreshes a second every other or
  /// fourth one falls on a tick's own moment, a few microseconds to one side or the other: one that came those few
  /// microseconds too soon was drawn for nothing, and its tick made a whole refresh late.
  static const _near = 0.002;

  Ticker? _ticker;
  Timer? _wake;

  /// Those told of its ticks who do not go by its time ([OnIonClock]).
  final _pieces = _Pieces();

  /// Whether the names' time ([seconds]) goes on with the ticks; and the clock's own at the last tick, ahead of theirs
  /// once it has run for [_pieces] alone.
  bool _names = false;
  double _ticked = 0;

  /// When the refresh comes that the clock is resting for, on its own seconds; and how many ticks it has still to make
  /// without a rest, having come too late for one.
  double _awaited = double.infinity;
  int _restless = 0;
  int _users = 0;
  double _offset = 0, _seconds = 0;
  int _lastFrame = -1;

  /// How many ticks it has told since a piece was last painted.
  int _unseen = 0;

  /// The time, in seconds, that the effects are drawn at. To be asked for in a piece's paint: that keeps the clock going.
  double get seconds {
    _look();
    return _seconds;
  }

  /// Someone is looking, where it is a paint that asks. (A piece being put on or taken off asks too, out of sight or not.)
  void _look() {
    if (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.persistentCallbacks) return;
    final stood = _unseen > 1;
    _unseen = 0;
    if (stood) _run();
  }

  /// How many names are using it, for a test.
  @visibleForTesting
  int get users => _users;

  /// Whether it is ticking, for a test.
  @visibleForTesting
  bool get running => _ticker?.isActive ?? false;

  AppLifecycleListener? _front;

  void attach() {
    _users++;
    _front ??= AppLifecycleListener(onStateChange: (_) => _begin());
    _begin();
  }

  /// Runs where it may, for two ticks at the least: a piece on the screen is painted in the first of them.
  void _begin() {
    _unseen = 0;
    _run();
  }

  void detach() {
    if (_users == 0) return;
    _users--;
    if (_users == 0) {
      _run();
      _front?.dispose();
      _front = null;
    }
  }

  /// In front: the window has the keyboard, and a piece is on the screen. Where the platform has not said (a test, the
  /// first moment), it has.
  bool get _inFront {
    final state = SchedulerBinding.instance.lifecycleState;
    return _unseen < 2 && (state == null || state == AppLifecycleState.resumed);
  }

  /// Counted as it is told, so not while something keeps the clock going that does not ask it the time.
  @override
  void notifyListeners() {
    _unseen++;
    super.notifyListeners();
  }

  /// [onTick] at every tick, whether or not the app is in front, until [removePiece].
  void addPiece(VoidCallback onTick) {
    _pieces.addListener(onTick);
    _run();
  }

  void removePiece(VoidCallback onTick) {
    _pieces.removeListener(onTick);
    _run();
  }

  /// Ticking while something uses it and the app is in front, or a piece goes by it; stopped otherwise, the time kept
  /// for the next start.
  void _run() {
    final names = _users > 0 && _inFront;
    // Begun anew where it ran for the pieces alone: the names' time goes on from where it stood, however long it did.
    if (names && !_names && running) _stop();
    _names = names;
    final on = names || _pieces.any;
    if (on == running) return;
    if (on) {
      (_ticker ??= Ticker(_tick, debugLabel: 'IonClock')).start();
    } else {
      _stop();
    }
  }

  void _stop() {
    _offset = _seconds;
    _lastFrame = -1;
    _awaited = double.infinity;
    _wake?.cancel();
    _wake = null;
    // Unmuted once stopped: a ticker stays muted through a stop, and one started muted would never tick.
    _ticker
      ?..stop()
      ..muted = false;
  }

  void _tick(Duration elapsed) {
    final s = _offset + elapsed.inMicroseconds / 1e6;
    if (s > _awaited + 0.01) _restless = fps;
    _awaited = double.infinity;
    final frame = ((s + _near) * fps).floor();
    if (frame == _lastFrame) return;
    if (_unseen > 1) {
      _run();
      if (!running) return;
    }
    RestingTicker.stepped();
    _lastFrame = frame;
    _ticked = s;
    if (_names) {
      _seconds = s;
      notifyListeners();
    }
    if (_pieces.any) {
      _pieces.tick();
      // The last of them may have gone in it.
      if (!_pieces.any) _run();
    }
    if (_restless > 0) {
      _restless--;
    } else {
      _rest((frame + 1) / fps - s);
    }
  }

  /// Asks for no frame before the one the next tick comes with, that tick due in [left] seconds. The ticker stays
  /// active (so [running] holds and its time goes on), only unscheduled.
  ///
  /// It wakes a quarter of a refresh after the refresh before that one, not just before the tick is due: a timer is
  /// some milliseconds late, more on a busy computer, and one that misses its refresh makes the tick late by another.
  /// Where one comes over 10 ms late all the same the clock goes a second without a rest, so the pieces move as evenly
  /// as they did (at 120 refreshes a second or more a single one missed is less than that, and is let be).
  /// With several screens it goes by the slowest, soon enough for the others; where one does not say how fast it is
  /// there is no rest.
  void _rest(double left) {
    final ticker = _ticker;
    if (ticker == null || !ticker.isActive) return;
    final rates = [for (final screen in SchedulerBinding.instance.platformDispatcher.displays) screen.refreshRate];
    final rate = rates.isEmpty ? 0.0 : rates.reduce(math.min);
    // On a Mac the engine divides by the display link's period, which can be 0: a rate that is no number. Counted with
    // below it would throw, and the ticker, thrown out of its tick, never ask for a frame again.
    if (!rate.isFinite) return;
    // How many refreshes away the tick is; the fewer, where it falls between two.
    final away = ((left - _near) * rate - 0.1).ceil();
    if (away < 2) return;
    _awaited = _ticked + away / rate;
    ticker.muted = true;
    _wake?.cancel();
    _wake = Timer(Duration(microseconds: ((away - 0.75) / rate * 1e6).round()), () {
      _wake = null;
      ticker.muted = false;
    });
  }
}

/// The clock's other audience ([IonClock.addPiece]).
class _Pieces extends ChangeNotifier {
  bool get any => hasListeners;
  void tick() => notifyListeners();
}

/// Moves with [IonClock]'s ticks while it is [moving] and on the page in front (its [TickerMode]), and asks for no
/// frame otherwise: for what moves in a call or a recording, each of which had a ticker of its own until 2026-12-22 and
/// drew the whole window again at every refresh of the screen, 120 times a second on many. Unlike a name it goes on
/// behind other windows and under reduced motion, as it did.
mixin OnIonClock<T extends StatefulWidget> on State<T> {
  ValueListenable<TickerModeData>? _mode;
  bool _ticking = false;

  /// Moves it to where it is in the frame that came at [now].
  @protected
  void tick(Duration now);

  @protected
  bool get moving => _mode != null;
  @protected
  set moving(bool on) {
    if (on != moving) _follow(on);
  }

  /// When the frame being made came, as [tick] is told it. Null between two frames: what begins to move there does so
  /// with its first tick, as a [Ticker] does.
  @protected
  Duration? get frame => switch (SchedulerBinding.instance.schedulerPhase) {
    SchedulerPhase.idle || SchedulerPhase.postFrameCallbacks => null,
    _ => SchedulerBinding.instance.currentFrameTimeStamp,
  };

  void _follow(bool on) {
    final mode = on ? TickerMode.getValuesNotifier(context) : null;
    if (!identical(mode, _mode)) {
      _mode?.removeListener(_join);
      _mode = mode?..addListener(_join);
    }
    _join();
  }

  void _join() {
    final on = _mode?.value.enabled ?? false;
    if (on == _ticking) return;
    _ticking = on;
    on ? IonClock.instance.addPiece(_ticked) : IonClock.instance.removePiece(_ticked);
  }

  void _ticked() => tick(SchedulerBinding.instance.currentFrameTimeStamp);

  @override
  void activate() {
    super.activate();
    // Put elsewhere, under another [TickerMode] perhaps.
    if (moving) _follow(true);
  }

  @override
  void dispose() {
    _follow(false);
    super.dispose();
  }
}

/// Where a beat is that goes from 0 to 1 and back for ever, [way] long each way, once [gone] has passed since it was at
/// [from] going up: what an AnimationController repeating in reverse says.
double thereAndBack(double from, Duration gone, Duration way) {
  final at = (from + gone.inMicroseconds / way.inMicroseconds) % 2;
  return at <= 1 ? at : 2 - at;
}

/// What is under it moves only while [moving], and stands still otherwise, as it does under reduced motion: that is
/// what every piece on [IonClock] reads (the nameplates, the frames, the name effects). For a piece that is always
/// on screen, so that it asks for frames only while someone is looking at it.
class MovesOnlyWhen extends StatelessWidget {
  const MovesOnlyWhen({super.key, required this.moving, required this.child});
  final bool moving;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return MediaQuery(data: mq.copyWith(disableAnimations: mq.disableAnimations || !moving), child: child);
  }
}

/// The shader, loaded once for the whole app.
class _IonProgram {
  static ui.FragmentProgram? program;
  static bool _asked = false;
  static final ready = ValueNotifier<bool>(false);

  static void load() {
    if (_asked) return;
    _asked = true;
    ui.FragmentProgram.fromAsset('shaders/ion_name.frag').then((p) {
      program = p;
      ready.value = true;
    }, onError: (Object _) {
      // No shader here: the plain plume stands in.
    });
  }
}

final _nameRasters = NameRasterCache();

/// For a test: how many names are kept drawn, and forgetting them.
@visibleForTesting
int ionRastersKept() => _nameRasters.count;
@visibleForTesting
void ionRastersClear() => _nameRasters.clear();

/// [text] in [style] with the Ion Thruster firing off its end. As tall as the text and as wide as it plus the plume
/// ([plumeOf]); the text itself (invisible, for its layout, its baseline and what a screen reader says) sits under the
/// drawing.
class IonNameText extends StatefulWidget {
  const IonNameText(this.text, {super.key, required this.style, this.maxLines = 1});
  final String text;
  final TextStyle style;
  final int maxLines;

  /// How far the plume reaches past a name in [style], at the text size [scaler] asks for.
  static double plumeOf(TextStyle style, TextScaler scaler) => scaler.scale(style.fontSize ?? 14) * 3.3;

  /// How much of that room the name keeps for it: less than it reaches, so its tail runs a little over what follows (a
  /// message's time), as a flame would.
  static double roomOf(TextStyle style, TextScaler scaler) => scaler.scale(style.fontSize ?? 14) * 1.4;

  @override
  State<IonNameText> createState() => _IonNameTextState();
}

class _IonNameTextState extends State<IonNameText> {
  ui.FragmentShader? _shader;
  bool _moving = false, _attached = false;

  @override
  void initState() {
    super.initState();
    _IonProgram.load();
    _IonProgram.ready.addListener(_programReady);
    _programReady();
  }

  void _programReady() {
    final p = _IonProgram.program;
    if (p != null && _shader == null) {
      _shader = p.fragmentShader();
      if (mounted) setState(() {});
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _moving = IonClock.canMove(context);
    if (_moving && !_attached) {
      IonClock.instance.attach();
      _attached = true;
    } else if (!_moving && _attached) {
      IonClock.instance.detach();
      _attached = false;
    }
  }

  @override
  void dispose() {
    _IonProgram.ready.removeListener(_programReady);
    if (_attached) IonClock.instance.detach();
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final style = widget.style;
    final room = IonNameText.roomOf(style, MediaQuery.textScalerOf(context));
    // White, turning to the flame's blue: never a role's colour, which the flame's light would fight. On a light
    // look, the page's ink in its place, since white would not show.
    final ink = t.isDark ? const Color(0xFFFFFFFF) : t.color('app-ink');
    final lit = t.isDark ? const Color(0xFF8CCFFF) : const Color(0xFF1F6FD6);
    return Stack(children: [
      Padding(
        padding: EdgeInsetsDirectional.only(end: room),
        child: Text(widget.text, maxLines: widget.maxLines, overflow: TextOverflow.ellipsis, style: style.copyWith(color: const Color(0x00000000), shadows: const [])),
      ),
      Positioned.fill(
        child: IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(
              key: const ValueKey('ion-name'),
              painter: _IonPainter(
                text: widget.text,
                style: style,
                maxLines: widget.maxLines,
                ink: ink,
                lit: lit,
                dpr: MediaQuery.devicePixelRatioOf(context),
                scaler: MediaQuery.textScalerOf(context),
                shader: _shader,
                moving: _moving,
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}

class _IonPainter extends CustomPainter {
  _IonPainter({
    required this.text,
    required this.style,
    required this.maxLines,
    required this.ink,
    required this.lit,
    required this.dpr,
    required this.scaler,
    required this.shader,
    required this.moving,
  }) : super(repaint: moving ? IonClock.instance : null);

  final String text;
  final TextStyle style;
  final int maxLines;
  final Color ink, lit;
  final double dpr;
  final TextScaler scaler;
  final ui.FragmentShader? shader;
  final bool moving;

  @override
  void paint(Canvas canvas, Size size) {
    final fs = scaler.scale(style.fontSize ?? 14);
    final plume = IonNameText.plumeOf(style, scaler), room = IonNameText.roomOf(style, scaler);
    final name = _nameRasters.of(text: text, style: style, maxLines: maxLines, maxWidth: size.width - room, ink: ink, lit: lit, dpr: dpr, scaler: scaler);
    final top = (size.height - name.size.height) / 2;
    final box = Rect.fromLTWH(0, top, name.size.width, name.size.height);
    // Kept small (it wraps every 1000 s, never noticed in a flicker): a GPU's floats lose digits on big numbers.
    final t = moving ? IonClock.instance.seconds % 1000 : 0.0;
    final s = shader;
    if (s != null) {
      // Drawn past the box by what the plume reaches beyond the room kept for it.
      final drawn = Size(size.width + plume - room, size.height);
      s
        ..setFloat(0, drawn.width)
        ..setFloat(1, size.height)
        ..setFloat(2, t)
        ..setFloat(3, box.left)
        ..setFloat(4, box.top)
        ..setFloat(5, box.right)
        ..setFloat(6, box.bottom)
        ..setFloat(7, fs)
        ..setFloat(8, moving ? 1 : 0)
        ..setImageSampler(0, name.image);
      canvas.pourRect(Offset.zero & drawn, Paint()..shader = s);
      return;
    }
    // Without the shader: the name, lit, and a plain plume.
    canvas.drawImageRect(name.image, Offset.zero & Size(name.image.width.toDouble(), name.image.height.toDouble()), box, Paint()..filterQuality = FilterQuality.medium);
    final ex = box.right + fs * 0.1, cy = box.center.dy + fs * 0.04, th = fs * 0.5;
    final flick = moving ? 0.86 + 0.14 * math.sin(t * 23) + 0.07 * math.sin(t * 61) : 0.85;
    final len = fs * 3.2 * flick;
    for (final (frac, wf, color) in const [(1.0, 1.7, Color(0x4D7850FF)), (0.85, 1.15, Color(0x9946AAFF)), (0.6, 0.62, Color(0xF2C8F0FF)), (0.28, 0.3, Color(0xFFFFFFFF))]) {
      final l = len * frac, w = th * wf;
      final path = Path()
        ..moveTo(ex, cy - w * 0.17)
        ..quadraticBezierTo(ex + l * 0.35, cy - w * 0.55, ex + l, cy)
        ..quadraticBezierTo(ex + l * 0.35, cy + w * 0.55, ex, cy + w * 0.17)
        ..close();
      canvas.drawPath(path, Paint()..shader = ui.Gradient.linear(Offset(ex, 0), Offset(ex + l, 0), [color, color.withValues(alpha: 0)]));
    }
  }

  @override
  bool shouldRepaint(_IonPainter old) =>
      old.text != text || old.style != style || old.maxLines != maxLines || old.ink != ink || old.lit != lit || old.dpr != dpr || old.shader != shader || old.moving != moving || old.scaler != scaler;
}
