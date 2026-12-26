/// The rail's own order as it is shown: the circles and the networks' workspaces as the person put them, some of them in
/// folders, the same on every device of the account. The core has it and changes it (native/core/src/rail.rs).
library;

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../account/shared_choices.dart';
import '../../app_core.dart';
import '../../app_state.dart';

export 'package:uplink_core/uplink_core.dart' show RailFolder, RailSlot, Turns;

/// Tells its listeners when the order changes.
class RailOrder extends ChangeNotifier {
  RailOrder(this._app, AppState app) : _order = app.choice('rail_order', '') {
    _app.core.rail().listen((rail) {
      final (order, said) = (_order, _said);
      _order = rail.order;
      _said = (at: rail.at, order: rail.shared);
      if (_order != order) notifyListeners();
      if (_said != said) SharedChoices.changed();
    });
  }

  static final _of = Expando<RailOrder>();

  /// The order kept with [app]'s choices.
  static RailOrder of(AppState app) => _of[app] ??= RailOrder(AppCore.of(app), app);

  /// The key of a circle and of a workspace, as the rail knows them.
  static String circleKey(String seed) => 'c:$seed';
  static String workspaceKey(String key) => 'w:$key';

  final AppCore _app;
  String _order;
  ({int at, String order})? _said;

  /// Where the order is changed: its turns whose names begin with rail.
  core.Core get change => _app.core;

  /// The rail as it is drawn, of the things in [present], in the order the app has them.
  List<core.RailSlot> arrange(List<String> present) => core.railArrange(_order, present);

  core.RailFolder? folder(String id) => core.railFolders(_order).where((folder) => folder.id == id).firstOrNull;

  /// The order as the account's other devices are given it, and when the person last changed it. Not known at first.
  ({int at, String order})? get said => _app.started ? _said : null;

  /// The account's order as its record has it. It is this device's at once where it is the newer.
  void heard(({int at, String order}) theirs) {
    if (_said case final ours? when newer(theirs, ours) > 0) _said = theirs;
    _app.core.railHeard(at: theirs.at, order: theirs.order, ask: false);
  }

  /// Which of two is kept: above 0 the first, below 0 the second.
  static int newer(({int at, String order}) a, ({int at, String order}) b) => core.railNewer(at: a.at, order: a.order, otherAt: b.at, other: b.order);
}
