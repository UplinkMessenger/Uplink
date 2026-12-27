import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:uplink_voice/rtc.dart' show CallSeen;

/// Whether anyone can see the app now: on the screen (in front, or beside another window), not put away, minimised or
/// behind a locked screen.
///
/// What is only ever looked at stops while it can't be: a call's sound goes on, but how loud each voice is, read
/// several times a second to ripple a face, is not read (packages/uplink_voice/lib/rtc.dart). Matt, 2026-11-24, with Android's battery
/// page saying "High CPU usage" under the app: "please see what you can do about the high CPU usage"; a call cost the
/// same with the phone in a pocket as with its screen on (docs/reports/performance-audit.md, "Calls").
///
/// True until [follow] has been called and the app has been put away: where nothing follows the app's state (a
/// test with no binding), everything runs as if seen.
class AppSeen {
  AppSeen._();

  /// Whether the app can be seen now. Told when that changes.
  static final ValueNotifier<bool> now = ValueNotifier(true);

  /// Whether the app is in front of the person now: on the screen and the one being used (a computer's window with
  /// the keyboard's attention, a phone's app open with nothing pulled over it). Told when that changes.
  ///
  /// What is shown is **read** only while this is so:
  /// a conversation left open in a window behind others, or on a phone in a pocket, used to mark everything that came
  /// into it read as it came, with nobody looking, and now that a read is told to every device of the account
  /// (Friends.noteRead) it would be read everywhere. Stricter than [now], which a window behind another still is.
  static final ValueNotifier<bool> front = ValueNotifier(true);

  /// Whether the app is in front in [state]. Where nothing says (a test with no app to follow), it is.
  static bool frontIn(AppLifecycleState? state) => core.appForeground(state?.name).front;

  /// Whether the app is in front now, asked of the app's state itself where there is one.
  static bool get inFront {
    try {
      return frontIn(WidgetsBinding.instance.lifecycleState);
    } catch (_) {
      return front.value;
    }
  }

  static AppLifecycleListener? _listener;

  /// Whether the app can be seen in [state]: in front, or still on the screen without the keyboard's attention (a
  /// computer's window behind another, a phone's with the shade pulled down). Not while hidden, paused or detached.
  static bool seenIn(AppLifecycleState? state) => core.appForeground(state?.name).seen;

  /// Begins following the app's state, once. Safe to call again, and where there is no app to follow.
  static void follow() {
    if (_listener != null) return;
    try {
      void update(AppLifecycleState? state) {
        final next = core.appForeground(state?.name);
        now.value = next.seen;
        front.value = next.front;
      }
      update(WidgetsBinding.instance.lifecycleState);
      _listener = AppLifecycleListener(onStateChange: update);
    } catch (_) {
      // No binding (a plain test): nothing to follow, and everything stays as if seen.
    }
  }

  /// Hands this to a call's media (CallSeen, packages/uplink_voice/lib/rtc.dart), which can't ask the app itself:
  /// said once as the app starts (lib/main.dart, lib/web/app.dart).
  static void lendToCalls() {
    CallSeen.now = now;
    CallSeen.follow = follow;
  }

  /// For a test: as if the app were put away or brought back.
  @visibleForTesting
  static void set(bool seen) => now.value = seen;
}

/// A repeating timer with two paces: [seen] while the app is on the screen, [away] while it is not, and none at all
/// away where [away] is null. Kept running past the screen by a foreground service, the app went on
/// asking each network every 15 to 30 seconds with the phone in a pocket: each asking wakes the phone's radio, which
/// then stays up for seconds, so at that pace it never slept.
///
/// Brought back to the screen, [work] is done at once (what was missed is caught up before the first tick), and the
/// pace is [seen] again. [cancel] ends it for good.
class PacedTimer {
  PacedTimer(this.seen, this.away, this.work) {
    // Nothing else may have asked yet whether the app can be seen.
    AppSeen.follow();
    _wasSeen = AppSeen.now.value;
    AppSeen.now.addListener(_changed);
    _arm();
  }

  final Duration seen;
  final Duration? away;
  final void Function() work;

  Timer? _timer;
  bool _wasSeen = true;
  bool _cancelled = false;

  /// Whether it is ticking now (not cancelled, and not stopped for being away).
  bool get isActive => _timer?.isActive ?? false;

  void _arm() {
    _timer?.cancel();
    final visible = AppSeen.now.value;
    final pace = core.wakePace(was: _wasSeen, visible: visible, seen: seen.inMicroseconds, away: away?.inMicroseconds);
    _wasSeen = visible;
    _timer = pace.every == null ? null : Timer.periodic(Duration(microseconds: pace.every!), (_) => work());
    if (pace.catchUp) work();
  }

  void _changed() {
    if (!_cancelled) _arm();
  }

  void cancel() {
    _cancelled = true;
    _timer?.cancel();
    _timer = null;
    AppSeen.now.removeListener(_changed);
  }
}
