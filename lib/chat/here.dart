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

import '../app_state.dart';
import '../me/me.dart';
import 'typing.dart';

abstract final class Here {
  static const setting = 'both_here';
  static const every = Duration(seconds: 20), life = Duration(seconds: 50);

  /// Which friends have their chat with this account open now, by [Typing.friendChat].
  static final open = Typing(life: life);

  static bool shared(AppState app) => app.flag(setting) && Me.instance.presenceMode != 'invisible';
}

/// Says that this device has one chat open, by [say], while [may] is so.
class HereOut {
  HereOut(this.say, {required this.may});
  final void Function(bool here) say;
  final bool Function() may;
  Timer? _again;

  /// Something [may] goes by may have changed.
  void look() {
    if (may() == (_again != null)) return;
    if (_again != null) return leave();
    say(true);
    _again = Timer.periodic(Here.every, (_) => may() ? say(true) : leave());
  }

  void leave() {
    if (_again == null) return;
    _again!.cancel();
    _again = null;
    say(false);
  }
}
