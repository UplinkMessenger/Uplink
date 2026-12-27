/// Keeps a network's helper running (the second audit of the bridges, 2026-12-12): a helper
/// that ended stayed ended until Uplink was started again, its network quiet and still shown as signed in.
library;

import 'dart:async';
import 'dart:io' show Process;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../app_state.dart';
import '../l10n/words.dart';
import 'inbox_network.dart';

/// Ends the helper that is [p]. Its end of the talk is closed, which it takes for Uplink quitting: it answers what it was
/// asked, writes down what it has to keep (a session its service changed a moment ago) and ends. One that hasn't in a
/// few seconds is ended.
Future<void> endHelper(Process p) async {
  try {
    await p.stdin.close().timeout(const Duration(milliseconds: 500));
  } catch (_) {}
  try {
    await p.exitCode.timeout(const Duration(seconds: 4));
  } catch (_) {
    p.kill();
  }
}

/// A helper that ended is started again after a wait, longer each time it ends: a minute at most for the first ten, then
/// every ten minutes. And after a few times in a row the person is told ([keepsStopping]).
mixin HelperWatch on InboxNetwork {
  AppState? get app;

  Timer? _again;

  /// Ends in a row, each soon after its start; when the one running was started; and which start is the latest, so one
  /// overtaken by the person's own ([helperAsked]) lets go of what it started.
  int _ends = 0, _run = 0;
  DateTime? _up;

  /// How many ends in a row before it is said, and how long one runs for the count to begin again.
  static const sayAfter = 3;
  static const stands = Duration(minutes: 5);

  /// The wait after the [ends]th end in a row; a test's own.
  @visibleForTesting
  static Duration Function(int ends) wait = defaultWait;
  @visibleForTesting
  static Duration defaultWait(int ends) => ends > 10 ? const Duration(minutes: 10) : Duration(seconds: (1 << (ends - 1).clamp(0, 6)).clamp(1, 60));

  static Duration waitAfter(int ends) => wait(ends);

  /// Said where a helper keeps ending, beside the chats and in Settings.
  String get keepsStopping => '{name} keeps stopping on this device. Uplink will keep trying to start it.'.tf({'name': name});

  @override
  bool get troubled => _ends >= sayAfter;

  /// Starts a new run, cancelling any retry. A helper found later may only attach while this run is wanted.
  bool Function() helperAsked() {
    helperDone();
    _ends = 0;
    final run = _run;
    return () => run == _run;
  }

  /// No more starts: the network is let go of.
  void helperDone() {
    _again?.cancel();
    _again = null;
    _run++;
  }

  /// A start is waited for: the helper ended, and the network is still on.
  bool get helperComing => _again != null;

  /// A helper is running.
  void helperUp() {
    _up = DateTime.now();
    _again = null;
  }

  /// The helper ended, or could not be started again: [start] is asked for after the wait, and answers whether the
  /// start is still wanted as it was asked for ([run] goes on being the latest). Nothing where the network is off.
  void helperEnded(Future<void> Function(bool Function() wanted) start) {
    final up = _up;
    _up = null;
    if (up != null && DateTime.now().difference(up) >= stands) _ends = 0;
    _again?.cancel();
    _again = null;
    if (_switchedOff) return;
    _ends++;
    final run = ++_run;
    bool wanted() => run == _run && !_switchedOff;
    _again = Timer(waitAfter(_ends), () async {
      await gone;
      if (wanted()) unawaited(start(wanted));
    });
  }

  /// The helper before, still ending ([letEnd]): two at once would be two connections with the same sign-in.
  Future<void>? gone;

  /// Waits for a helper let go of to end ([closing]), and has the next one wait as well.
  Future<void> letEnd(Future<void> closing) => gone = closing;

  /// The person switched the network off, or it never was on: its helper is left ended.
  bool get _switchedOff => app?.choice('inbox_on_$id', '') == 'off';
}
