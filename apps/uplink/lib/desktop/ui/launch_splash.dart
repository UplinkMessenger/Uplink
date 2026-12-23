import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../account/account.dart';
import '../../app_state.dart';
import '../../art/loading_logo.dart';
import '../../kit/settings_type.dart' show pageText;
import '../../ui/motion/motion.dart' show Pace;
import '../../ui/orbit/orbit_scene.dart' show LaunchVeil, OrbitLaunch;
import '../updates.dart';
import '../window_size.dart';

/// What the launch splash says, and how far a download has got (0 to 1; null for no bar).
typedef SplashStep = ({String words, double? progress});

/// Keep the original scene mounted while the Mac switches to the full
/// transparent frame. Mount the real desktop once, behind the expanding sky.
///
/// The way out is one movement: the scene widens to the window, goes on widening by a hair, and opens on the app from
/// its middle outwards, each piece of it going in its own way. Nothing new comes into it.
///
/// The scene always plays and clears. It stands for at least [hold], which a slow load uses up by
/// itself, and the way out moves at most [longestStep] a frame: the app's first frames are its heaviest, and a clock
/// that ran on through them left the clouds gone by the next frame drawn.
class LaunchHandoff extends StatefulWidget {
  const LaunchHandoff({super.key, required this.splash, this.app, this.onRevealed});
  final Widget Function(Animation<double>) splash;
  final Widget? app;
  final Future<void> Function()? onRevealed;

  /// How long the small scene is seen at the least, from its first frame.
  static const hold = Duration(milliseconds: 1200);

  /// How long the scene takes to widen over the window and clear off the app.
  static const reveal = Duration(milliseconds: 1600);

  /// How wide the scene is at [t] of its way out: 0 is the small window, 1 the app's own. It is carried a little past
  /// that, so it is still opening as it goes and never comes to a stop first.
  static double widened(double t) => 1.07 * const Interval(0, .68, curve: Pace.follow).transform(t);

  /// How far the scene has gone at [t]. It begins to once it covers the window.
  static double leaving(double t) => const Interval(.465, 1).transform(t);

  /// The most the way out moves in one frame, however long that frame took.
  static const longestStep = Duration(milliseconds: 34);

  @override
  State<LaunchHandoff> createState() => _LaunchHandoffState();
}

class _LaunchHandoffState extends State<LaunchHandoff> with TickerProviderStateMixin {
  late final _exit = AnimationController(vsync: this);
  late final _ticker = createTicker(_tick);
  Duration _last = Duration.zero, _played = Duration.zero;
  Timer? _holding;
  bool _held = false, _laidOut = false, _done = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _holding = Timer(LaunchHandoff.hold, () {
        _held = true;
        _reveal();
      });
    });
    if (widget.app != null) _afterLayout();
  }

  @override
  void didUpdateWidget(LaunchHandoff oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.app == null && widget.app != null) _afterLayout();
  }

  void _afterLayout() {
    // Start after desktop layout so first-frame work can't skip the animation.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _laidOut = true;
      _reveal();
    });
  }

  void _reveal() {
    if (!_laidOut || _done || _ticker.isActive) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _exit.value = 1;
      unawaited(_finish());
    } else if (_held) {
      unawaited(_ticker.start());
    }
  }

  void _tick(Duration now) {
    final step = now - _last;
    _last = now;
    _played += step < LaunchHandoff.longestStep ? step : LaunchHandoff.longestStep;
    _exit.value = _played.inMicroseconds / LaunchHandoff.reveal.inMicroseconds;
    if (_exit.value < 1) return;
    _ticker.stop();
    unawaited(_finish());
  }

  Future<void> _finish() async {
    setState(() => _done = true);
    await widget.onRevealed?.call();
  }

  @override
  void dispose() {
    _holding?.cancel();
    _ticker.dispose();
    _exit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    textDirection: TextDirection.ltr,
    children: [
      if (widget.app != null)
        // Mount and lay out the desktop immediately. Painting it at 1/255
        // opacity also allocated a full-window layer behind the splash.
        // Paint at full opacity once the sky covers the window, just
        // before it starts to go.
        FadeTransition(opacity: _exit.drive(Animatable.fromCallback((t) => LaunchHandoff.widened(t) < 1 ? 0.0 : 1.0)), child: widget.app),
      if (!_done)
        AbsorbPointer(key: const ValueKey('launch-overlay'), child: widget.splash(_exit)),
    ],
  );
}

/// The launch splash: a small window with the logo turning, which
/// looks for a newer version first, brings it down and restarts into it where there is one, and otherwise loads the
/// app, then gives the window its size back and opens the app in it (lib/desktop/main.dart). The window is made small
/// by the Mac's and Windows' own halves (MainFlutterWindow.swift, splash.cpp) before anything is drawn.
class LaunchSplash extends StatelessWidget {
  const LaunchSplash({super.key, required this.step, this.inset = 0, this.exit = kAlwaysDismissedAnimation});

  final ValueListenable<SplashStep> step;
  final double inset;
  final Animation<double> exit;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    const white = Color(0xffffffff);
    return LayoutBuilder(builder: (context, box) => AnimatedBuilder(
      animation: exit,
      builder: (context, child) {
        final leave = inset > 0 ? LaunchHandoff.leaving(exit.value) : 0.0;
        final wide = LaunchHandoff.widened(exit.value), grow = math.min(wide, 1.0);
        // Tiling compositors give us the full window from the first frame.
        // Keep the scene's aspect ratio equal to the window's, scaling down
        // only when the logo and progress controls would no longer fit.
        if (box.biggest.isEmpty) return const SizedBox.shrink();
        final fit = math.min(box.maxWidth / 300, box.maxHeight / 340);
        final world = inset > 0
            ? Size.lerp(Size(300 + 2 * inset, 340), box.biggest, grow)!
            : box.biggest / math.min(1.0, fit);
        final logo = inset > 0 ? 149 + 64 * grow : (149 * fit).clamp(149.0, 213.0);
        // Past the window's own size the finished picture is carried on at the speed its edges had.
        final beyond = 1 + (wide - grow) * (1 - 300 / box.maxWidth);
        return ColoredBox(
          color: inset > 0 ? const Color(0x00000000) : const Color(0xff06091b),
          child: Center(child: FittedBox(child: Transform.scale(scale: beyond, child: SizedBox.fromSize(size: world, child: Stack(children: [
              Positioned.fill(child: RepaintBoundary(child: OrbitLaunch(
                inset: inset, world: world, grow: grow, leave: leave,
              ))),
              Positioned(top: 62 + (world.height - 340) * .37 - (logo - 149) / LoadingLogo.shape / 2, left: (world.width - logo) / 2,
                // Light passes through it from the bubble's tail to its tip and takes it along. It is the first to go,
                // so it is never read through the app's own words.
                child: LaunchVeil.sweep(gone: inset > 0 ? const Interval(.41, .64, curve: Curves.easeInOut).transform(exit.value) : 0,
                  from: const Alignment(-.7, 1), to: const Alignment(.7, -1), soft: .7,
                  child: LoadingLogo(key: const ValueKey('splash-logo'), width: logo, color: white, turning: !t.reducedMotion))),
              Positioned(left: inset + 16, right: inset + 16, bottom: 28,
                child: Opacity(opacity: 1 - const Interval(0, .24).transform(exit.value), child: child!)),
            ]),
          )))),
        );
      },
      child: ValueListenableBuilder<SplashStep>(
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
      ),
    ));
  }
}

/// Keep the launch window during the first restore. A second device may be
/// asleep or offline. The deadline only dismisses the splash, never the sync.
Future<void> waitForDesktopSync(
  AppState app,
  ValueNotifier<SplashStep> step, {
  required Future<void> local,
  required Future<void> account,
  Duration limit = const Duration(seconds: 15),
}) async {
  final pending = app.choice(Account.desktopSyncKey, '');
  if (pending.isEmpty) return;
  final history = Completer<void>();
  void checkHistory() {
    if (!history.isCompleted && (pending != 'history' || app.flag('history_done', fallback: false))) {
      history.complete();
    }
  }

  app.addListener(checkHistory);
  checkHistory();
  step.value = (words: 'Syncing your account…', progress: null);
  try {
    await Future.wait<void>([local, account]).then((_) {
      if (!history.isCompleted && app.choice(Account.desktopSyncKey, '') == pending) {
        step.value = (words: 'Syncing messages…', progress: null);
      }
      return history.future;
    }).timeout(limit, onTimeout: () {});
  } finally {
    app.removeListener(checkHistory);
    if (!history.isCompleted) history.complete();
    if (app.choice(Account.desktopSyncKey, '') == pending) app.keep(Account.desktopSyncKey, '');
  }
}

/// Looks for an update while [step] says so: a few seconds for the look itself, as long as a download takes once one
/// is found. A version put in place is restarted into; the app goes on loading if that fails or nothing is found.
/// [updates] keeps looking every few hours afterwards, as it always has.
Future<void> checkAtLaunch(MacUpdates updates, ValueNotifier<SplashStep> step, {Duration lookFor = const Duration(seconds: 8), Duration downloadFor = const Duration(minutes: 10), Duration restartWait = const Duration(seconds: 20)}) async {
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
    final clock = Stopwatch()..start();
    final first = updates.startChecking().catchError((_) {});
    // The feed check may continue behind the shell. A download in
    // progress at that point keeps the original overall deadline.
    await first.timeout(lookFor < downloadFor ? lookFor : downloadFor, onTimeout: () {});
    if (updates.phase == MacUpdatePhase.downloading && clock.elapsed < downloadFor) {
      await first.timeout(downloadFor - clock.elapsed, onTimeout: () {});
    }
    // Not where restarting would have the computer ask for a password (Linux from the .deb, GMFB-32): that window
    // comes only of a press, on the update's banner or in Settings, never of opening the app.
    if (updates.phase == MacUpdatePhase.ready && !updates.asksPassword) {
      await updates.restart();
      // The app quits as it restarts; still here, it couldn't, and opens as it is.
      if (updates.phase == MacUpdatePhase.restarting) await Future<void>.delayed(restartWait);
    }
  } finally {
    updates.removeListener(said);
  }
}

/// Gives the window its own size back, or the small one for signing up ([compact]): the Mac's and Windows' halves made
/// it the splash's.
Future<void> leaveSplashWindow({bool compact = false}) => DeskWindow.leaveSplash(compact: compact);
