/// Keeps a network's helper running (the second audit of the bridges, 2026-12-12): a helper
/// that ended stayed ended until Uplink was started again, its network quiet and still shown as signed in.
library;

import 'dart:async';
import 'dart:io' show Process;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../app_state.dart';
import '../l10n/words.dart';
import 'connection_check.dart';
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

  /// The network is being started (switched on, or the app's own start): whatever start was waiting is off.
  void helperAsked() {
    helperDone();
    _ends = 0;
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
    if (state == InboxState.ready) ConnectionCheck.instance.said(this, false);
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

  int _asks = 0;

  /// Something was asked of the helper that isn't answered yet: a message or a file on its way, a sign-in.
  bool get busy => _asks > 0;

  /// Counts [asked], the answer to [op], for as long as it is waited for ([busy]). What only looks doesn't count.
  Future<Object?> counted(String op, Future<Object?> asked) {
    if (op == 'ping' || op == 'status') return asked;
    _asks++;
    return asked.whenComplete(() => _asks--);
  }

  /// The person switched the network off, or it never was on: its helper is left ended.
  bool get _switchedOff => app?.choice('inbox_on_$id', '') == 'off';

  // --- whether the service still answers (lib/inbox/connection_check.dart) ---------------------------------------------

  @override
  bool get canPing => true;

  /// What the helper said as it was found signed in, or signed in ([said]): it may be connected already, and has said so
  /// before anyone listened.
  void linkFound(Map<Object?, Object?> said) {
    if (said['connected'] == true) ConnectionCheck.instance.said(this, true);
  }

  /// Asks the helper whether its service still answers. One from before it knew how says only whether it is connected.
  Future<LinkAnswer?> askLink(Future<Object?> Function(String op, [Map<String, Object?> args]) ask, {bool now = false}) async {
    try {
      final r = await ask('ping', {if (now) 'now': true});
      if (r is Map) return LinkAnswer.of(r);
    } on StateError catch (e) {
      // Each says it in words of its own, with the op's name in quotes.
      if (!e.message.contains('"ping"')) rethrow;
    }
    final r = await ask('status');
    return r is Map ? LinkAnswer.of(r, status: true) : null;
  }

  // --- a sign-out the helper did not hear ----------------------------------------------------------------------------

  /// Signed out of while the helper was not there to hear it: its session is still on this device, and the next start
  /// would sign in with it again. Kept until a helper has taken the sign-out, which a new
  /// sign-in waits for; until then nothing a helper says of the account is taken.
  bool get signOutWaits => app?.choice('inbox_signout_$id', '') == 'waits';
  set signOutWaits(bool yes) {
    if (yes) ConnectionCheck.instance.forget(this);
    if (yes != signOutWaits) app?.set('inbox_signout_$id', yes ? 'waits' : '');
  }

  Future<bool>? _telling;

  /// Tells the helper of the sign-out that waits ([tell]), and lets go of what was kept once more ([letGo]: the helper
  /// may have said something of the account before it was told); whether it was told. Nothing where none waits. Said once
  /// at a time, so that none said late ends a sign-in made since.
  Future<bool> sayOut(Future<void> Function() tell, Future<void> Function() letGo) {
    if (!signOutWaits) return Future.value(true);
    return _telling ??= _sayOut(tell, letGo).whenComplete(() => _telling = null);
  }

  Future<bool> _sayOut(Future<void> Function() tell, Future<void> Function() letGo) async {
    try {
      await tell();
      await letGo();
      signOutWaits = false;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Said of a sign-in not begun, the helper still having the session signed out of.
  String get stillSignedIn => 'That took too long. Try again.'.t;
}
