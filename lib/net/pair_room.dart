/// A short-lived room for a pairing code. Only the core holds its secret and handles the room's events.
library;

import 'dart:async';
import 'package:uplink_core/uplink_core.dart' show Turns;
import '../app_core.dart';
import '../app_state.dart';
import 'net.dart';

class PairRoom {
  PairRoom({AppState? app}) : _page = app;
  final AppState? _page;

  static int _next = 0;
  static const sayAgain = Duration(seconds: 6);
  int _number = 0;
  AppCore? _host;
  Completer<bool>? _opening;
  void Function()? _came;
  String? _link;
  String? get link => _link;
  bool get open => _link != null;

  Future<bool> openRoom({void Function()? onCame}) async {
    if (open) return true;
    // The page can open before the network. Use its existing seat so the core
    // can wait for the relay and report a timeout even during startup.
    final app = Net.instance.app ?? _page;
    if (app == null || _host != null) return false;
    final host = _host = AppCore.beforeStart(app);
    _number = ++_next;
    host.pairRooms[_number] = this;
    final result = _opening = Completer<bool>();
    _came = onCame;
    try {
      await host.running.pairRoomOpen(_number);
      return await result.future;
    } catch (_) {
      close();
      return false;
    }
  }

  void joined(String? link) {
    _link = link;
    _opening?.complete(open);
    _opening = null;
    if (link == null) close();
  }

  void came() => _came?.call();
  void showCode(String url) => _host?.running.pairRoomShow(_number, url).ignore();
  void done() => _host?.running.pairRoomDone(_number).ignore();
  void close() {
    final host = _host;
    _host = null;
    _link = null;
    _came = null;
    _opening?.complete(false);
    _opening = null;
    host?.pairRooms.remove(_number);
    host?.running.pairRoomClose(_number).ignore();
  }
}
