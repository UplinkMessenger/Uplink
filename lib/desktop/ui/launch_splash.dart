import 'dart:async';

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../account/account.dart';
import '../../app_state.dart';
import '../../art/loading_logo.dart';
import '../../kit/settings_type.dart' show pageText;
import '../../ui/dialup/bevel.dart' show DialupColors, isBevelChrome;
import '../../ui/look/logo_signal.dart';
import '../../ui/orbit/orbit_scene.dart' show OrbitLaunch;
import '../updates.dart';
import '../window_size.dart';

/// What the launch splash says, and how far a download has got (0 to 1; null for no bar).
typedef SplashStep = ({String words, double? progress});

/// From the launch splash to the app on a Mac, on a signal: the window's ground comes up round the small scene, the logo
/// sends out the line it sends when it is pressed, and the app is lit from there outwards as the line goes by. Picked by
/// Matt of five (2026-12-23). The scene neither grows nor comes apart, and nothing of the app moves or changes size.
///
/// The Mac's window has the app's own size by then, clear all round the scene ([DeskWindow.expandSplash]), so [app] is
/// put up and laid out behind it unseen. Once the ground is solid the window is told so ([onRevealed]), which gives it
/// its shadow and its three buttons.
///
/// [still], or where the device asks for less motion, there is no signal: the two change places in one frame.
class LaunchHandoff extends StatefulWidget {
  const LaunchHandoff({super.key, required this.splash, this.app, this.still = false, this.onRevealed});
  final Widget Function(Animation<double> signal) splash;
  final Widget? app;
  final bool still;
  final Future<void> Function()? onRevealed;

  /// How long the app has behind the scene before it is shown, as on a phone (LaunchGate.settle): its first frames are
  /// its heaviest, and its faces are read in them.
  static const settle = Duration(milliseconds: 200);

  /// How long the signal takes, from the first of the ground to the last of the line.
  static const signal = Duration(milliseconds: 900);

  /// When in it the ground is solid: the app is behind it from then on, and not before.
  static const solid = .1;

  /// The most it moves in one frame, however long that frame took: the first with the app in it may well be a long one.
  static const longestStep = Duration(milliseconds: 34);

  @override
  State<LaunchHandoff> createState() => _LaunchHandoffState();
}

class _LaunchHandoffState extends State<LaunchHandoff> with TickerProviderStateMixin {
  late final _signal = AnimationController(vsync: this);
  late final _ticker = createTicker(_tick);
  Duration _last = Duration.zero, _played = Duration.zero;
  Timer? _settling;
  bool _there = false, _done = false;

  @override
  void initState() {
    super.initState();
    if (widget.app != null) _settle();
  }

  @override
  void didUpdateWidget(LaunchHandoff oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.app == null && widget.app != null) _settle();
  }

  // From the first frame that has the app in it, however long that one takes.
  void _settle() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _settling = Timer(LaunchHandoff.settle, _open);
  });

  void _open() {
    if (widget.still || MediaQuery.disableAnimationsOf(context)) {
      _done = true;
      unawaited(_show());
    } else {
      _ticker.start();
    }
  }

  void _tick(Duration now) {
    final step = now - _last;
    _last = now;
    _played += step < LaunchHandoff.longestStep ? step : LaunchHandoff.longestStep;
    final at = _played.inMicroseconds / LaunchHandoff.signal.inMicroseconds;
    // The ground is seen whole for a frame before anything is put behind it.
    final solid = _signal.value >= LaunchHandoff.solid;
    _signal.value = !solid && at > LaunchHandoff.solid ? LaunchHandoff.solid : at;
    if (solid && !_there) unawaited(_show());
    if (_signal.value < 1) return;
    _ticker.stop();
    setState(() => _done = true);
  }

  Future<void> _show() async {
    final revealed = widget.onRevealed;
    setState(() => _there = true);
    // Told any sooner, the window's own ground, shadow and buttons would stand round the scene for a moment.
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    await revealed?.call();
  }

  @override
  void dispose() {
    _settling?.cancel();
    _ticker.dispose();
    _signal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    textDirection: TextDirection.ltr,
    children: [
      // Laid out and not painted until it is shown, and then not painted again for the line going over it.
      if (widget.app != null) Opacity(opacity: _there ? 1 : 0, child: RepaintBoundary(child: widget.app)),
      if (!_done) AbsorbPointer(key: const ValueKey('launch-overlay'), child: widget.splash(_signal)),
    ],
  );
}

/// The window's ground, coming up and then opening from the logo outwards; and, [over] it all, the line the logo sends.
///
/// The ground is painted over the app and not cut out of it, so the window needs no picture of itself to be cut from.
class _LaunchSignal extends CustomPainter {
  _LaunchSignal(this.signal, this.ground, {required this.over}) : super(repaint: signal);
  final Animation<double> signal;
  final Color ground;
  final bool over;

  static const _way = Cubic(.35, .1, .4, 1);

  /// The line over the scene's night sky and a dark ground; on a light one it has to be darker to be seen.
  static const _light = Color(0xffcfe4ff), _dark = Color(0xff4a63d8);

  /// The line's own ways out, the second a weaker one after it: when each goes, and how large and how strong it gets.
  static const _lines = [
    (from: .044, to: .844, far: 1.88, light: .8, pen: 2.0),
    (from: .2, to: .978, far: 1.43, light: .45, pen: 1.4),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final t = signal.value;
    if (t <= 0 || t >= 1 || size.isEmpty) return;
    final middle = size.center(LaunchSplash.mark);
    // To the corner furthest off, in whatever size the window is.
    final far = Offset(math.max(middle.dx, size.width - middle.dx), math.max(middle.dy, size.height - middle.dy)).distance;
    over ? _sent(canvas, middle, far, t) : _ground(canvas, Offset.zero & size, middle, far, t);
  }

  void _ground(Canvas canvas, Rect whole, Offset middle, double far, double t) {
    if (t <= LaunchHandoff.solid) {
      final come = Curves.easeOut.transform(t / LaunchHandoff.solid);
      canvas.drawRect(whole, Paint()..color = ground.withValues(alpha: ground.a * come));
      return;
    }
    // A wide soft edge: a hole with the app in it would be a picture of its own.
    final soft = .36 * far, reach = (far + soft) * const Interval(LaunchHandoff.solid, .867, curve: _way).transform(t);
    if (reach >= far + soft) return;
    const steps = 10;
    canvas.drawRect(whole, Paint()..shader = ui.Gradient.radial(middle, math.max(reach, 1), [
      for (var i = 0; i <= steps; i++)
        ground.withValues(alpha: ground.a * (1 - Curves.easeInOut.transform(((1 - i / steps) * reach / soft).clamp(0.0, 1.0)))),
    ], [for (var i = 0; i <= steps; i++) i / steps]));
  }

  void _sent(Canvas canvas, Offset middle, double far, double t) {
    final onGround = ground.computeLuminance() > .4 ? _dark : _light;
    for (final line in _lines) {
      if (t <= line.from || t >= line.to) continue;
      final way = Interval(line.from, line.to, curve: _way).transform(t);
      final grid = (LaunchSplash.markWide + (line.far * far - LaunchSplash.markWide) * way) / LogoSignal.wide;
      final color = Color.lerp(_light, onGround, math.min(1, way * 5))!;
      canvas
        ..save()
        ..translate(middle.dx, middle.dy)
        ..scale(grid)
        ..translate(-LogoSignal.middle.dx, -LogoSignal.middle.dy)
        ..drawPath(LogoSignal.line, Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = line.pen / grid
          ..strokeJoin = StrokeJoin.round
          ..color = color.withValues(alpha: line.light * math.pow(1 - way, 1.1)))
        ..restore();
    }
  }

  @override
  bool shouldRepaint(_LaunchSignal old) => signal != old.signal || ground != old.ground || over != old.over;
}

/// The launch splash: a small window with the logo turning, which
/// looks for a newer version first, brings it down and restarts into it where there is one, and otherwise loads the
/// app, then gives the window its size back and opens the app in it (lib/desktop/main.dart). The window is made small
/// by the Mac's and Windows' own halves (MainFlutterWindow.swift, splash.cpp) before anything is drawn.
class LaunchSplash extends StatelessWidget {
  const LaunchSplash({super.key, required this.step, this.inset = 0, this.signal = kAlwaysDismissedAnimation});

  final ValueListenable<SplashStep> step;

  /// The clear room each side of the scene for its islands, in a Mac's window. None: the scene is the whole window.
  final double inset;

  /// How far a Mac's window is on its way from this to the app ([LaunchHandoff]).
  final Animation<double> signal;

  /// The Mac's logo: how wide its picture is and how far down the scene, and in it, how wide the mark itself is and
  /// where its middle lies from the middle of the window.
  static const _logo = 149.0, _down = 62.0, markWide = _logo * 559 / 640;
  static const mark = Offset(_logo * (321.5 / 640 - .5), _down + _logo / LoadingLogo.shape * 285 / 548 - 340 / 2);

  /// Going between [from] and [to] of the signal.
  Widget _going(double from, double to, Widget child) =>
      FadeTransition(opacity: signal.drive(Tween(begin: 1.0, end: 0.0).chain(CurveTween(curve: Interval(from, to, curve: Curves.easeInOut)))), child: child);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ground = isBevelChrome(t) ? DialupColors.of(t).chrome : t.color('glacier-bg');
    const white = Color(0xffffffff);
    return LayoutBuilder(builder: (context, box) {
      // Tiling compositors give us the full window from the first frame.
      // Keep the scene's aspect ratio equal to the window's, scaling down
      // only when the logo and progress controls would no longer fit.
      if (box.biggest.isEmpty) return const SizedBox.shrink();
      final fit = math.min(box.maxWidth / 300, box.maxHeight / 340);
      final world = inset > 0 ? Size(300 + 2 * inset, 340) : box.biggest / math.min(1.0, fit);
      final logo = inset > 0 ? _logo : (_logo * fit).clamp(_logo, 213.0);
      final scene = ColoredBox(
        color: inset > 0 ? const Color(0x00000000) : const Color(0xff06091b),
        child: Center(child: FittedBox(child: SizedBox.fromSize(size: world, child: Stack(children: [
          Positioned.fill(child: _going(.067, .289, RepaintBoundary(child: OrbitLaunch(inset: inset, world: world)))),
          Positioned(top: _down + (world.height - 340) * .37 - (logo - _logo) / LoadingLogo.shape / 2, left: (world.width - logo) / 2,
            child: _going(.156, .333, LoadingLogo(key: const ValueKey('splash-logo'), width: logo, color: white, turning: !t.reducedMotion))),
          Positioned(left: inset + 16, right: inset + 16, bottom: 28, child: _going(0, .133, ValueListenableBuilder<SplashStep>(
            valueListenable: step,
            builder: (context, now, _) {
              final progress = now.progress;
              return Column(mainAxisSize: MainAxisSize.min, children: [
                SizedBox(height: 24, child: Center(child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(now.words, key: const ValueKey('splash-words'),
                      style: pageText(t, 13, weight: 'semibold', color: white)),
                    if (progress != null) ...[
                      const SizedBox(width: 10),
                      ExcludeSemantics(child: Text('${(progress * 100).round()}%',
                        style: pageText(t, 12, weight: 'medium', color: const Color(0xffcdd6ff)))),
                    ],
                  ]),
                ))),
                const SizedBox(height: 10),
                SizedBox(width: 198, height: 4, child: progress == null ? null : GlacierScope(
                  classes: const {'launchProgress'},
                  child: GlacierProgressBar(value: progress * 100, ariaLabel: 'Downloading the update'),
                )),
              ]);
            },
          ))),
        ])))),
      );
      if (inset <= 0) return scene;
      return Stack(fit: StackFit.expand, children: [
        CustomPaint(painter: _LaunchSignal(signal, ground, over: false)),
        scene,
        CustomPaint(painter: _LaunchSignal(signal, ground, over: true)),
      ]);
    });
  }
}

/// Keep the launch window during the first restore. A second device may be
/// asleep or offline. The deadline only dismisses the splash, never the sync.
Future<void> waitForDesktopSync(
  AppState app,
  ValueNotifier<SplashStep> step, {
  required Future<void> local,
  required Future<void> account,
  Duration? limit,
}) async {
  final pending = app.choice(Account.desktopSyncKey, '');
  final history = Completer<void>();
  core.DeskSyncWait plan() => core.deskSyncWait(
    pending: pending,
    current: app.choice(Account.desktopSyncKey, ''),
    history: history.isCompleted || app.flag('history_done', fallback: false),
    limit: limit?.inMicroseconds,
  );
  final start = plan();
  if (!start.begin) return;
  void checkHistory() {
    if (!history.isCompleted && plan().ready) history.complete();
  }

  app.addListener(checkHistory);
  checkHistory();
  step.value = (words: 'Syncing your account…', progress: null);
  try {
    await Future.wait<void>([local, account]).then((_) {
      if (plan().messages) {
        step.value = (words: 'Syncing messages…', progress: null);
      }
      return history.future;
    }).timeout(Duration(microseconds: start.limit), onTimeout: () {});
  } finally {
    app.removeListener(checkHistory);
    if (!history.isCompleted) history.complete();
    if (plan().clear) app.keep(Account.desktopSyncKey, '');
  }
}

/// Looks for an update while [step] says so: a few seconds for the look itself, as long as a download takes once one
/// is found. A version put in place is restarted into; the app goes on loading if that fails or nothing is found.
/// [updates] keeps looking every few hours afterwards, as it always has.
Future<void> checkAtLaunch(MacUpdates updates, ValueNotifier<SplashStep> step, {Duration? lookFor, Duration? downloadFor, Duration? restartWait}) async {
  // What the splash says for where the update stands, each time it moves.
  void said() {
    step.value = switch (updates.phase) {
      MacUpdatePhase.downloading => (words: updates.release == null ? 'Downloading the update' : 'Downloading ${updates.release!.version}', progress: updates.progress),
      MacUpdatePhase.ready || MacUpdatePhase.restarting => (words: 'Restarting to update', progress: null),
      _ => (words: 'Checking for updates', progress: null),
    };
  }

  step.value = (words: 'Checking for updates', progress: null);
  updates.addListener(said);
  try {
    final limits = core.deskUpdateClock(look: lookFor?.inMicroseconds, download: downloadFor?.inMicroseconds, restart: restartWait?.inMicroseconds);
    final clock = Stopwatch()..start();
    core.DeskUpdateWait plan() => core.deskUpdateWait(clock: limits, phase: updates.phase.name, elapsed: clock.elapsedMicroseconds, password: updates.asksPassword);
    final first = updates.startChecking().catchError((_) {});
    // The feed check may continue behind the shell. A download in
    // progress at that point keeps the original overall deadline.
    await first.timeout(Duration(microseconds: limits.look), onTimeout: () {});
    if (plan().more case final micros?) {
      await first.timeout(Duration(microseconds: micros), onTimeout: () {});
    }
    // Not where restarting would have the computer ask for a password (Linux from the .deb, GMFB-32): that window
    // comes only of a press, on the update's banner or in Settings, never of opening the app.
    if (plan().install) {
      await updates.restart();
      // The app quits as it restarts; still here, it couldn't, and opens as it is.
      if (plan().restart case final micros?) await Future<void>.delayed(Duration(microseconds: micros));
    }
  } finally {
    updates.removeListener(said);
  }
}

/// Gives the window its own size back, or the small one for signing up ([compact]): the Mac's and Windows' halves made
/// it the splash's.
Future<void> leaveSplashWindow({bool compact = false}) => DeskWindow.leaveSplash(compact: compact);
