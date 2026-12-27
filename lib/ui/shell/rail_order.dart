/// The rail's own order as it is shown: the circles and the networks' workspaces as the person put them, some of them in
/// folders, the same on every device of the account. The core has it and changes it (native/core/src/rail.rs).
library;

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../app_core.dart';
import '../../app_state.dart';

export 'package:uplink_core/uplink_core.dart' show RailFolder, RailSlot, Turns;

/// Tells its listeners when the order changes.
class RailOrder extends ChangeNotifier {
  RailOrder(this._app, AppState app) : _order = app.choice('rail_order', '') {
    _app.core.rail().listen((order) {
      if (_order == order) return;
      _order = order;
      notifyListeners();
    });
  }

  static final _of = Expando<RailOrder>();

  /// The order kept with [app]'s choices.
  static RailOrder of(AppState app) => _of[app] ??= RailOrder(AppCore.of(app), app);

  /// The key of a circle and of a workspace, as the rail knows them.
  static String circleKey(String seed) => core.windowItemKey(false, seed);
  static String workspaceKey(String key) => core.windowItemKey(true, key);

  final AppCore _app;
  String _order;

  /// Where the order is changed: its turns whose names begin with rail.
  core.Core get change => _app.core;

  /// The rail as it is drawn, of the things in [present], in the order the app has them.
  List<core.RailSlot> arrange(List<String> present) => core.railArrange(_order, present);

  core.RailFolder? folder(String id) => core.windowFolder(_order, id);
}
