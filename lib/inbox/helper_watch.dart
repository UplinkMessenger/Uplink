/// Keeps a network's helper running (the second audit of the bridges, 2026-12-12): a helper
/// that ended stayed ended until Uplink was started again, its network quiet and still shown as signed in.
library;

import 'dart:async';
import 'dart:io' show Process;

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:uplink_core/uplink_core.dart' as core;

import '../app_state.dart';
import '../l10n/words.dart';
import 'inbox_network.dart';

/// Ends the helper that is [p]. Its end of the talk is closed, which it takes for Uplink quitting: it answers what it was
/// asked, writes down what it has to keep (a session its service changed a moment ago) and ends. One that hasn't in a
/// few seconds is ended.
Future<void> endHelper(Process p) async {
  final limits = core.helperTiming();
  try {
    await p.stdin.close().timeout(Duration(milliseconds: limits.inputMs));
  } catch (_) {}
  try {
    await p.exitCode.timeout(Duration(milliseconds: limits.exitMs));
  } catch (_) {
    p.kill();
  }
}

/// A helper that ended is started again after a wait, longer each time it ends: a minute at most for the first ten, then
/// every ten minutes. And after a few times in a row the person is told ([keepsStopping]).
mixin HelperWatch on InboxNetwork {
  AppState? get app;

  Timer? _again;

  core.HelperProgress? _watch;
  String get _choice => app?.choice(core.linkedSwitch(id, true).key, '') ?? '';

  core.HelperProgress _step(core.HelperTransition event) {
    _again?.cancel();
    _again = null;
    return _watch = core.helperWatch(previous: _watch, event: event, now: DateTime.now().millisecondsSinceEpoch, choice: _choice);
  }

  /// The wait after the [ends]th end in a row; a test's own.
  @visibleForTesting
  static Duration Function(int ends) wait = defaultWait;
  @visibleForTesting
  static Duration defaultWait(int ends) => Duration(milliseconds: core.helperWait(ends));

  static Duration waitAfter(int ends, int waitMs) => wait == defaultWait ? Duration(milliseconds: waitMs) : wait(ends);

  /// Said where a helper keeps ending, beside the chats and in Settings.
  String get keepsStopping => '{name} keeps stopping on this device. Uplink will keep trying to start it.'.tf({'name': name});

  @override
  bool get troubled => _watch?.troubled ?? false;

  /// Starts a new run, cancelling any retry. A helper found later may only attach while this run is wanted.
  bool Function() helperAsked() {
    final run = _step(.asked).run;
    return () => run == _watch?.run;
  }

  /// No more starts: the network is let go of.
  void helperDone() => _step(.done);

  /// A start is waited for: the helper ended, and the network is still on.
  bool get helperComing => _again != null;

  /// A helper is running.
  void helperUp() => _step(.up);

  /// The helper ended, or could not be started again: [start] is asked for after the wait, and answers whether the
  /// start is still wanted as it was asked for ([run] goes on being the latest). Nothing where the network is off.
  void helperEnded(Future<void> Function(bool Function() wanted) start) {
    final retry = _step(.ended);
    final waitMs = retry.waitMs;
    if (waitMs == null) return;
    bool wanted() => core.helperWanted(current: _watch!.run, run: retry.run, choice: _choice);
    _again = Timer(waitAfter(retry.ends, waitMs), () async {
      await gone;
      if (wanted()) unawaited(start(wanted));
    });
  }

  /// The helper before, still ending ([letEnd]): two at once would be two connections with the same sign-in.
  Future<void>? gone;

  /// Waits for a helper let go of to end ([closing]), and has the next one wait as well.
  Future<void> letEnd(Future<void> closing) => gone = closing;
}
