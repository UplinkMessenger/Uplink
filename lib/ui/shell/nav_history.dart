/// Where the window has been, for the title strip's Back and Forward arrows: each place the frame
/// showed, in the order it showed them, as a browser keeps its pages. Going somewhere new from the middle of it
/// forgets what was ahead. The frame (lib/ui/shell/shell.dart) writes it and goes where it says; the arrows
/// (lib/desktop/ui/desk_title_bar.dart), the keys (lib/app/keys.dart) and a mouse's side buttons step through it.
library;

import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;

/// One place: what stands in the list's place and the page open in the pane.
@immutable
class NavPlace {
  const NavPlace({required this.side, this.page, this.thread, this.showing, this.section, this.space, this.title});

  final String? title;

  /// The list's place, including a circle as `circle:<seed>` or workspace as `workspace:<network>:<id>`.
  final String side;

  /// The pane's page as it was opened, and what the frame was told of it (AppShellState.show); null: nothing open.
  final Widget? page;
  final int? thread;
  final String? showing;
  final String? section;

  /// The circle's space the page is, by its seed, where it is one: the row the circle's list marks.
  final String? space;

  static const circlePrefix = 'circle:';
  static const workspacePrefix = 'workspace:';

  /// The workspace key in the list's place, or null.
  String? get workspace => core.windowDestination(side).workspace;

  /// The seed of the circle in the list's place, or null.
  String? get circle => core.windowDestination(side).circle;

  /// Whether [other] is this place over again: the same list, and the same page or one of its kind with its key (a
  /// conversation opened twice is one place).
  bool same(NavPlace other) {
    if (side != other.side) return false;
    final a = page, b = other.page;
    if (identical(a, b)) return true;
    if (a == null || b == null) return false;
    return a.runtimeType == b.runtimeType && a.key != null && a.key == b.key;
  }

  @override
  String toString() => 'NavPlace($side, ${page == null ? 'nothing' : '${page.runtimeType} ${page!.key ?? ''}'})';
}

/// The places been to and which of them is shown. Tells its listeners when what Back or Forward can do changes.
class NavHistory extends ChangeNotifier {
  /// The history of the frame on the screen, for the title strip, which stands above the app's pages; null with no
  /// frame (setting up, signed out).
  static final ValueNotifier<NavHistory?> live = ValueNotifier<NavHistory?>(null);

  /// The most places kept: the oldest are forgotten past it.
  static final most = core.windowPlaces();

  NavHistory({this.goBack, this.goForward, this.toggleSide, this.goTo});
  final void Function(NavPlace place)? goTo;

  /// The frame's own Back and Forward (AppShellState.back, forward), for what stands outside it: each false where
  /// there was nowhere to go.
  final bool Function()? goBack;
  final bool Function()? goForward;

  /// The frame's Show or hide the list (KeyCommand.toggleSidebar), for the title strip's toggle beside the arrows;
  /// false where it could not.
  final bool Function()? toggleSide;

  /// Whether the list is put away now, and whether it can be: only on a wide window with something open beside it.
  bool get sideHidden => _sideHidden;
  bool get canToggleSide => _canToggleSide;
  bool _sideHidden = false;
  bool _canToggleSide = false;

  /// The frame says how its list stands; listeners are told only when that changes.
  void sideIs({required bool hidden, required bool can}) {
    if (hidden == _sideHidden && can == _canToggleSide) return;
    _sideHidden = hidden;
    _canToggleSide = can;
    notifyListeners();
  }

  final List<NavPlace> _places = [];
  core.WindowHistory _history = core.windowHistory();

  /// The places kept, oldest first, and which is shown (-1 before the first).
  List<NavPlace> get places => List.unmodifiable(_places);
  int get at => _history.at;
  NavPlace? get now => at < 0 ? null : _places[at];

  /// Whether something is open over the place shown (a page opened from a conversation, a drawer): Back closes it
  /// before it goes anywhere.
  bool get over => _history.over;
  set over(bool v) {
    if (v != over) _change(core.WindowMove.overlay, overlay: v);
  }

  bool get canBack => _history.back;
  bool get canForward => _history.forward;

  /// The pages themselves are Flutter handles. The core chooses which survive
  /// a move and whether observers need a new snapshot.
  bool _change(core.WindowMove action, {NavPlace? page, int by = 0, bool? overlay}) {
    final change = core.windowMove(
      count: _places.length, at: at, over: overlay ?? over, action: action, by: by,
      same: page != null && (now?.same(page) ?? false),
    );
    if (change.replace) _places[at] = page!;
    _places.removeRange(change.remove, change.end);
    if (change.append) _places.add(page!);
    _places.removeRange(0, change.trim);
    _history = change.history;
    if (change.notify) notifyListeners();
    return change.notify;
  }

  void visit(NavPlace place) => _change(core.WindowMove.visit, page: place);
  void settle(NavPlace place) => _change(core.WindowMove.settle, page: place);

  Iterable<NavPlace> nearby({required bool forward}) sync* {
    for (final i in forward ? _history.after : _history.before) {
      yield _places[i];
    }
  }

  NavPlace? step(int by) => _change(core.WindowMove.step, by: by) ? now : null;
  void drop({required int by}) => _change(core.WindowMove.drop, by: by);
}

/// Tells [changed] whenever a page comes to or goes from the navigator it watches.
class NavTold extends NavigatorObserver {
  NavTold(this.changed);
  final VoidCallback changed;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => changed();
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => changed();
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => changed();
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => changed();
}
