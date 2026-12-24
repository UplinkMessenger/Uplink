import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../art/loading_logo.dart';
import '../common/app_scale.dart';

/// A phone's loading splash:
/// the logo turning (lib/art/loading_logo.dart) on the page from the app's first frame, the app put under it as soon
/// as what it starts with has been read (the stylesheets, the person's choices, the language, the plugins, the lock:
/// lib/main.dart), and the splash faded away over it once the logo has been seen for a moment. A computer has had one
/// since 2026-11-20 (lib/desktop/ui/launch_splash.dart), in a small window of its own, which also looks for an update.
///
/// **Before anything is read.** The splash is up before the choices are, so it can't know the look or the theme
/// chosen: it is black on white or white on black by the phone's own setting, which is also what Android shows
/// before the app draws at all (the launch theme's window), so the two meet without a flash.
///
/// **Only as long as it's needed**. The
/// splash goes as soon as the app is under it and has drawn its first frames, however little of the logo's film has
/// played. It no longer waits for the film to go round once or for the logo to have been seen for a moment.
///
/// **The app loads under it.** The app is put under the splash the moment it can be, and draws its first page
/// there (the heaviest frames it has), so the fade isn't drawn through them. Nothing under the splash can be pressed
/// or read out until it starts to go.
class PhoneSplash extends StatelessWidget {
  const PhoneSplash({super.key, this.onShown});

  /// [LoadingLogo.onShown]: told once the logo is on the page, or can't be.
  final ValueChanged<bool>? onShown;

  /// How wide the logo is on a screen [across] wide: most of the way across a phone, and no wider than reads as a
  /// logo on a tablet or an unfolded one. The pane with nothing open in it has the logo as wide (lib/ui/shell/shell.dart,
  /// PaneLogo).
  static double logoWidth(double across) => (across * 0.62).clamp(160.0, 340.0);

  /// The page and the ink where the phone is [dark] or not: Android's own launch window's, and its opposite.
  static ({Color page, Color ink}) colours(bool dark) => dark ? (page: const Color(0xFF000000), ink: const Color(0xFFFFFFFF)) : (page: const Color(0xFFFFFFFF), ink: const Color(0xFF000000));

  @override
  Widget build(BuildContext context) {
    final dark = (MediaQuery.maybePlatformBrightnessOf(context) ?? PlatformDispatcher.instance.platformBrightness) == Brightness.dark;
    final c = colours(dark);
    final marks = dark ? Brightness.light : Brightness.dark;
    // The clock and the bars' marks read on this page while it is up, whatever the app under it would have them.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: const Color(0x00000000),
        systemNavigationBarColor: const Color(0x00000000),
        statusBarIconBrightness: marks,
        statusBarBrightness: dark ? Brightness.dark : Brightness.light,
        systemNavigationBarIconBrightness: marks,
      ),
      child: ColoredBox(
        color: c.page,
        child: Center(
          child: LayoutBuilder(builder: (context, box) => LoadingLogo(key: const ValueKey('launch-logo'), width: logoWidth(box.maxWidth), color: c.ink, onShown: onShown)),
        ),
      ),
    );
  }
}

/// What is on the screen from the first frame: [PhoneSplash], with the app under it once [LaunchHandle.open] is
/// given it, and then the app alone.
class LaunchGate extends StatefulWidget {
  const LaunchGate._(this._launch);
  final LaunchHandle _launch;

  /// How long the splash takes to fade away over the app.
  static const fade = Duration(milliseconds: 260);

  /// How long the app has under the splash before the splash starts to go: its first frames are its heaviest, and a
  /// fade drawn through them is a jump.
  static const settle = Duration(milliseconds: 200);

  /// Puts the splash up as the app's first frame, and answers with what opens the app under it.
  static LaunchHandle show() {
    final launch = LaunchHandle._();
    runApp(LaunchGate._(launch));
    return launch;
  }

  /// For a test: the gate itself, to pump, and its handle.
  @visibleForTesting
  static (Widget, LaunchHandle) forTest() {
    final launch = LaunchHandle._();
    return (LaunchGate._(launch), launch);
  }

  @override
  State<LaunchGate> createState() => _LaunchGateState();
}

class _LaunchGateState extends State<LaunchGate> {
  @override
  void initState() {
    super.initState();
    widget._launch.addListener(_changed);
  }

  @override
  void dispose() {
    widget._launch.removeListener(_changed);
    // Taken off the screen whole (something else drawn in its place): nothing of it is left waiting.
    widget._launch._stop();
    super.dispose();
  }

  void _changed() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final launch = widget._launch;
    final app = launch.app;
    if (app != null) launch._appShown();
    // The app keeps its place for good (the first of the stack, by its key), so the splash coming off it changes
    // nothing of it; each fills the screen, as the app did when it stood here alone.
    return Stack(fit: StackFit.expand, alignment: Alignment.center, children: [
      if (app != null) KeyedSubtree(key: const ValueKey('launch-app'), child: app),
      if (!launch.gone)
        IgnorePointer(
          key: const ValueKey('launch-splash'),
          // Whole, it takes every press (the app under it is not there to be pressed yet); going, none.
          ignoring: launch.leaving,
          child: BlockSemantics(
            blocking: !launch.leaving,
            child: AnimatedOpacity(
              opacity: launch.leaving ? 0 : 1,
              duration: LaunchGate.fade,
              onEnd: launch._faded,
              child: const AppScale(child: PhoneSplash()),
            ),
          ),
        ),
    ]);
  }
}

/// Opens the app under the splash [LaunchGate.show] put up, and knows where the splash stands.
class LaunchHandle extends ChangeNotifier {
  LaunchHandle._();
  final Stopwatch _clock = Stopwatch()..start();

  /// The app, once it is under the splash.
  Widget? get app => _app;
  Widget? _app;

  /// The splash is fading away over the app.
  bool get leaving => _leaving;
  bool _leaving = false;

  /// The splash is gone: the app stands alone.
  bool get gone => _gone;
  bool _gone = false;

  /// For anyone measuring a start, from when the splash went up: how long the reading took, and when the splash was
  /// gone.
  Duration? took, leftAt;

  /// Done once the splash is gone.
  Future<void> get left => _left.future;
  final Completer<void> _left = Completer<void>();

  Timer? _settling;

  /// [app] under the splash, from now on; the splash goes once the app has drawn its first frames there.
  void open(Widget app) {
    if (_app != null) return;
    _app = app;
    took = _clock.elapsed;
    notifyListeners();
  }

  // Start the delay on the first frame with the app underneath. If loading
  // finishes before the gate mounts, fading earlier would create the opacity
  // animation already at zero. Its onEnd would never remove the splash.
  void _appShown() {
    _settling ??= Timer(LaunchGate.settle, _leave);
  }

  void _leave() {
    if (_leaving) return;
    _leaving = true;
    _stop();
    notifyListeners();
  }

  void _stop() => _settling?.cancel();

  void _faded() {
    if (_gone || !_leaving) return;
    _gone = true;
    leftAt = _clock.elapsed;
    notifyListeners();
    _left.complete();
  }
}
