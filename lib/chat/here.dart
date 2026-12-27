/// Both of you having the same chat open (lib/ui/chat/both_here.dart).
///
/// Said to a friend while their chat is the one open and in front here, as typing is (lib/chat/typing.dart): on the
/// same envelope, so an Uplink from before takes it for "not typing" and nothing more; never kept, asking no answer,
/// and only while they are using Uplink themselves. Again every [every] while it stays so, and off as it is left.
///
/// It goes both ways or not at all: with Settings › Privacy & security › Both here off, or shown as Invisible, this
/// device says nothing and shows nothing.
library;

import 'dart:async';

import 'package:uplink_core/uplink_core.dart' as core;

import '../app_state.dart';
import '../me/me.dart';
import 'typing.dart';

abstract final class Here {
  static const setting = 'both_here';
  static final _timing = core.chatTiming();
  static final every = Duration(milliseconds: _timing.hereEvery), life = Duration(milliseconds: _timing.hereLife);

  /// Which friends have their chat with this account open now, by [Typing.friendChat].
  static final open = Typing(life: life);

  static bool shared(AppState app) => core.chatPresence(app.flag(setting), Me.instance.presenceMode);
}

/// Says that this device has one chat open, by [say], while [may] is so.
class HereOut {
  HereOut(this.say, {required this.may});
  final void Function(bool here) say;
  final bool Function() may;
  Timer? _again;

  /// Something [may] goes by may have changed.
  void look() => _tell(may());
  void leave() => _tell(false);

  void _tell(bool allowed, {bool tick = false}) {
    final signal = core.chatHere(allowed: allowed, active: _again != null, tick: tick);
    if (signal == null) return;
    _again?.cancel();
    _again = signal ? Timer(Here.every, () => _tell(may(), tick: true)) : null;
    say(signal);
  }
}
