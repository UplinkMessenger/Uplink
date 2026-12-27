/// Local handle for the account's list of circles and spaces left on this device.
library;

import 'dart:convert';
import 'package:uplink_core/uplink_core.dart' as core;
import '../app_state.dart';

class Standings {
  Standings(this.key);
  final String key;
  AppState? _app;
  String _kept = '{}';
  String _said = '{}';
  Map<String, int> get said => (jsonDecode(_said) as Map).cast();
  int get _now => DateTime.now().millisecondsSinceEpoch;

  void _take(core.LeftOnDevice it) {
    _kept = it.kept;
    _said = it.said;
    if (it.write) _app?.set(key, it.kept);
  }

  void load(AppState app, Iterable<String> undated) {
    _app = app;
    _take(core.standingsLoad(kept: app.choice(key, '{}'), undated: undated.toList(), now: _now));
  }

  void clear() {
    _kept = '{}';
    _said = '{}';
  }

  void left(String id, {int? at, int came = 0, bool mine = true}) => _take(core.standingsLeft(kept: _kept, id: id, at: at, came: came, mine: mine, now: _now));

  bool leftSince(String id, int at) => core.standingsSince(kept: _kept, id: id, at: at);
  int after(String id) => core.standingsAfter(kept: _kept, id: id, now: _now);
}
