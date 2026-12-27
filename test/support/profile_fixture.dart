import 'package:flutter/foundation.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/me/me.dart';

/// Start inside testWidgets so each profile watch runs on that test's clock.
class ProfileFixture {
  AppCore? _current;

  Future<void> start([MemoryMeStore? store]) async {
    final previous = _current;
    final me = Me.instance;
    await me.start(store ?? MemoryMeStore(), ValueNotifier(0), () => null);
    _current = me.seat;
    // start detaches the old watches and sends profileEnd on the old core.
    await previous?.end();
  }

  Future<void> close() async {
    await _current?.end();
  }
}
