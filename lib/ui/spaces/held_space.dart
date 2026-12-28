import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../voice/channels.dart';
import '../../voice/hangout.dart';
import '../../voice/voice.dart';

/// A page can open before Voice has a route. Take its hold as soon as
/// the room exists, including when another holder opened it meanwhile.
/// The room exposes its cache immediately and reports the join itself.
mixin HoldsSpace<T extends StatefulWidget> on State<T> {
  VoiceChannel? get spaceToHold;
  HangoutRoom? _held;
  HangoutRoom? get heldSpace => _held;

  void _take() {
    final channel = spaceToHold;
    if (channel == null || !channel.hangout) return;
    final voice = Voice.instance;
    final held = voice.beginHold(channel);
    _held = held?.room;
    if (held == null) {
      voice.shape.addListener(_routeChanged);
    } else {
      unawaited(held.opening);
    }
  }

  void _routeChanged() {
    if (Voice.instance.route == null) return;
    Voice.instance.shape.removeListener(_routeChanged);
    setState(_take);
  }

  void _release() {
    Voice.instance.shape.removeListener(_routeChanged);
    final room = _held;
    _held = null;
    if (room != null) unawaited(Voice.instance.release(room.channel));
  }

  @override
  void initState() {
    super.initState();
    _take();
  }

  @override
  void didUpdateWidget(T oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (spaceToHold?.seed == _held?.channel.seed && _held != null) return;
    _release();
    _take();
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }
}
