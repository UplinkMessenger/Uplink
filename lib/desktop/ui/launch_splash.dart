import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../account/account.dart';
import '../../app_state.dart';
import '../../art/loading_logo.dart';
import '../../kit/settings_type.dart' show pageText;
import '../updates.dart';
import '../window_size.dart';

/// What the launch splash says, and how far a download has got (0 to 1; null for no bar).
typedef SplashStep = ({String words, double? progress});

/// The launch splash (Matt, 2026-11-20: "add a checking for updates splash window that shows before the app launches
/// and load the app on this screen too similar to how discord does on launch"): a small window with the logo turning, which
/// looks for a newer version first, brings it down and restarts into it where there is one, and otherwise loads the
/// app, then gives the window its size back and opens the app in it (lib/desktop/main.dart). The window is made small
/// by the Mac's and Windows' own halves (MainFlutterWindow.swift, splash.cpp) before anything is drawn.
class LaunchSplash extends StatelessWidget {
  const LaunchSplash({super.key, required this.step, this.inset = 0});

  final ValueListenable<SplashStep> step;
  final double inset;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    const white = Color(0xffffffff);
    return ColoredBox(
      color: inset > 0 ? const Color(0x00000000) : const Color(0xff06091b),
      child: Center(child: FittedBox(
        child: SizedBox(width: 300 + 2 * inset, height: 340, child: Stack(children: [
          // Keep the landscape independent of progress ticks and the turning logo.
          Positioned.fill(child: RepaintBoundary(child: _CloudSky(inset))),
          Positioned(top: 78, left: inset + 75.5, child: const LoadingLogo(
            key: ValueKey('splash-logo'), width: 149, color: white,
          )),
          Positioned(left: inset + 16, right: inset + 16, bottom: 28, child: ValueListenableBuilder<SplashStep>(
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
          )),
        ])),
      )),
    );
  }
}

class _CloudSky extends StatelessWidget {
  const _CloudSky(this.inset);
  final double inset;

  @override
  Widget build(BuildContext context) {
    Widget island(String name, double width) => Image.asset(
      'assets/art/orbit/$name.webp', width: width,
      cacheWidth: (width * MediaQuery.devicePixelRatioOf(context)).ceil(),
      excludeFromSemantics: true,
    );
    // Only the islands and cloud paint in the clear Mac margins. Keep the sky and
    // contrast gradient clipped together to the original 300 x 340 panel.
    return Stack(children: [
      Positioned.fill(left: inset, right: inset, child: ClipRRect(
        borderRadius: BorderRadius.circular(inset > 0 ? 16 : 0),
        child: ColoredBox(color: const Color(0xff06091b), child: Stack(fit: StackFit.expand, children: [
          Image.asset(
            'assets/art/orbit/sky-still.webp', fit: BoxFit.cover,
            alignment: Alignment.centerLeft,
            cacheHeight: (340 * MediaQuery.devicePixelRatioOf(context)).ceil(),
            excludeFromSemantics: true,
          ),
          const DecoratedBox(decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Color(0x00060f38), Color(0x38060f38), Color(0xa0081034), Color(0xb80b1036)],
              stops: [.61, .71, .82, 1],
            ),
          )),
        ])),
      )),
      // Fade the cropped edge of the login cloud into the transparent margin.
      if (inset > 0)
        Positioned(left: inset - 27, top: 42, width: 92, height: 80, child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => const RadialGradient(
            center: Alignment(0, .1), radius: .48,
            colors: [Color(0xffffffff), Color(0x00ffffff)],
            stops: [.59, 1],
          ).createShader(rect),
          child: Image.asset('assets/art/orbit/cirrus.webp',
            fit: BoxFit.none, alignment: Alignment.bottomLeft,
            scale: 6, excludeFromSemantics: true),
        )),
      Positioned(top: 156, left: inset > 0 ? inset - 22 : -9, child: island('island', 83)),
      Positioned(top: 180, right: inset > 0 ? inset - 24 : -17, child: island('east', 94)),
    ]);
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
