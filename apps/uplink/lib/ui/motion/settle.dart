import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'lifted.dart';
import 'pace.dart';

/// **Settle.** A list whose rows change places: put a [GlideScope] round it with the rows' [order] and a [GlideRow]
/// round each. When the order changes, a row still on screen glides from where it was to where it is now, and one that
/// is new here, or came a long way, settles into the room the others made.
///
/// Rows take their final places in the first frame. Only their pictures move, so nothing is laid out or painted again on
/// the way, scrolling is never an arrival, and nothing ticks at rest.
class GlideScope extends StatefulWidget {
  const GlideScope({super.key, required this.order, required this.child, this.ms = Pace.large, this.group, this.whole = false});

  /// The rows' ids, in the order they stand.
  final List<Object> order;

  /// What list this is. Another list (a filter, a tab) is another place, not a list whose rows moved.
  final Object? group;
  final Widget child;
  final int ms;

  /// Every row still on screen goes the whole way, past the others: the same few things in another order (a sort), where
  /// all of them move and none is news.
  final bool whole;

  @override
  State<GlideScope> createState() => _GlideScopeState();
}

class _GlideScopeState extends State<GlideScope> with SingleTickerProviderStateMixin {
  late final _move = _Move(this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _move.length = Pace.time(context, widget.ms);
  }

  @override
  void didUpdateWidget(GlideScope old) {
    super.didUpdateWidget(old);
    if (widget.group != old.group) return _move.forget();
    if (!_same(widget.order, old.order)) _move.start(old.order, whole: widget.whole);
  }

  static bool _same(List<Object> a, List<Object> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _MoveScope(move: _move, child: _GlideGround(move: _move, child: widget.child));
}

class _MoveScope extends InheritedWidget {
  const _MoveScope({required this.move, required super.child});
  final _Move move;

  @override
  bool updateShouldNotify(_MoveScope old) => move != old.move;
}

class _Move extends ChangeNotifier {
  _Move(this.vsync);
  final TickerProvider vsync;
  Duration length = Duration.zero;
  AnimationController? _clock;
  RenderBox? ground;
  final rows = <Object, _RenderGlide>{};

  /// Where the rows were drawn when the order last changed, and which rows the list had then.
  final was = <Object, double>{};
  Set<Object> had = const {};
  bool _whole = false;
  int turn = 0;

  bool get moving => _clock?.isAnimating ?? false;
  double get left => 1 - Pace.arrive.transform(_clock?.value ?? 1);

  /// The others make room first: what settles in shows once they are most of the way.
  double get shown => Curves.easeOut.transform((((_clock?.value ?? 1) - .14) / .5).clamp(0.0, 1.0));

  void start(List<Object> before, {bool whole = false}) {
    _whole = whole;
    if (length == Duration.zero) return forget();
    // The rows still stand as the last frame laid them out: this is the moment to ask where they are.
    final places = {for (final row in rows.values) row.id: ?row.drawnTop};
    if (places.isEmpty) return;
    was
      ..clear()
      ..addAll(places);
    had = before.toSet();
    turn++;
    (_clock ??= AnimationController(vsync: vsync)..addListener(notifyListeners)).land(length, from: 0);
    notifyListeners();
  }

  void forget() {
    _clock?.value = 1;
    was.clear();
    had = const {};
    turn++;
    notifyListeners();
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }
}

class _GlideGround extends SingleChildRenderObjectWidget {
  const _GlideGround({required this.move, required super.child});
  final _Move move;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGround(move);

  @override
  void updateRenderObject(BuildContext context, _RenderGround renderObject) => move.ground = renderObject;
}

class _RenderGround extends RenderProxyBox {
  _RenderGround(_Move move) {
    move.ground = this;
  }
}

/// One row of a [GlideScope], known by its [id]. Outside a scope it is only its child.
class GlideRow extends SingleChildRenderObjectWidget {
  const GlideRow({super.key, required this.id, required super.child});
  final Object id;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGlide(id, _of(context));

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) => (renderObject as _RenderGlide).be(id, _of(context));

  static _Move? _of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_MoveScope>()?.move;
}

class _RenderGlide extends RenderProxyBox with Layered, Carried {
  _RenderGlide(this.id, this._move);
  Object id;
  _Move? _move;
  int _turn = 0;

  /// How far from its place it started, or null when it is new here and settles in.
  double? _far = 0;

  void be(Object id, _Move? move) {
    if (id == this.id && identical(move, _move)) return;
    if (attached) _leave();
    this.id = id;
    _move = move;
    if (attached) _join();
  }

  void _join() {
    _move?.rows[id] = this;
    _move?.addListener(_moved);
    lifted = _move?.moving ?? false;
  }

  void _moved() {
    final move = _move!;
    lifted = move.moving;
    if (!lifted) {
      _turn = move.turn;
      _far = 0;
    } else if (_turn != move.turn) {
      // Another movement: one that settled in may glide now, which is another picture.
      markNeedsPaint();
    } else if (_far != 0) {
      carried();
    }
  }

  void _leave() {
    if (identical(_move?.rows[id], this)) _move!.rows.remove(id);
    _move?.removeListener(_moved);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _join();
  }

  @override
  void detach() {
    _leave();
    super.detach();
  }

  double? get _top {
    final ground = _move?.ground;
    if (ground == null || !ground.attached || !attached || !hasSize) return null;
    return localToGlobal(Offset.zero, ancestor: ground).dy;
  }

  double get _shift {
    final move = _move;
    if (move == null || !move.moving || _turn != move.turn) return 0;
    return _far == null ? Pace.rise * move.left : _far! * move.left;
  }

  /// Where it is drawn now, on its way or not.
  double? get drawnTop {
    final top = _top;
    return top == null ? null : top + _shift;
  }

  /// Where it sets out from, once it stands in its new place.
  void _aim(_Move move) {
    if (_turn == move.turn) return;
    _turn = move.turn;
    final before = move.was[id];
    if (before == null) {
      // Not on screen before: new to the list, or brought into view by the others closing up.
      _far = move.had.contains(id) ? 0 : null;
      return;
    }
    final far = before - (_top ?? 0);
    // A row that came a long way would be read through all the others it passed. It settles in instead.
    _far = !move._whole && far.abs() > size.height * 1.6 ? null : far;
  }

  @override
  (Matrix4, double?) carry() {
    final move = _move;
    if (move == null || !move.moving) return (Matrix4.identity(), null);
    _aim(move);
    return (Matrix4.translationValues(0, _shift, 0), _far == null ? move.shown : null);
  }

  @override
  void paint(PaintingContext context, Offset offset) => lifted ? paintCarried(context, offset) : super.paint(context, offset);
}

/// **Settle**, across a table: people (or cards) seated in both directions, who move up when someone sits down or
/// leaves. Put a [SeatScope] round them with their [plan] and a [Seat] round each. When the plan changes, each one
/// goes from the place and the size it had to the ones it has now, and someone new settles in. One who changes rows would
/// cross over the others on the way, so they settle in at their new place as well; and so does one who goes back from
/// the front to a small seat, which leaves the way to whoever comes forward.
///
/// The seats themselves are laid out once, in their final places, and only moved: nothing in them is painted again on the
/// way. A seat that grows lays out only what is in it on the
/// way, so nothing is stretched; past [most] seats they only move. A window dragged to another size is not a new plan.
class SeatScope extends StatefulWidget {
  const SeatScope({super.key, required this.plan, required this.child, this.ms = Pace.large, this.most = 16});

  /// Who sits where, compared by value.
  final Object plan;
  final Widget child;
  final int ms, most;

  @override
  State<SeatScope> createState() => _SeatScopeState();
}

class _SeatScopeState extends State<SeatScope> with SingleTickerProviderStateMixin {
  late final _table = _Table(this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _table.length = Pace.time(context, widget.ms);
  }

  @override
  void didUpdateWidget(SeatScope old) {
    super.didUpdateWidget(old);
    _table.most = widget.most;
    if (widget.plan != old.plan) _table.start();
  }

  @override
  void dispose() {
    _table.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _TableScope(table: _table, child: _TableGround(table: _table, child: widget.child));
}

class _TableScope extends InheritedWidget {
  const _TableScope({required this.table, required super.child});
  final _Table table;

  @override
  bool updateShouldNotify(_TableScope old) => table != old.table;
}

class _Table extends ChangeNotifier {
  _Table(this.vsync);
  final TickerProvider vsync;
  Duration length = Duration.zero;
  int most = 16;
  AnimationController? _clock;
  RenderBox? ground;

  /// Where each was last drawn, and where each was when the plan changed.
  final seen = <Object, Rect>{};
  Map<Object, Rect> was = const {};

  /// Said while the plan is only just changing, in the middle of a layout: nothing is to be laid out for it again.
  bool starting = false;

  bool get moving => _clock?.isAnimating ?? false;
  double get at => Pace.arrive.transform(_clock?.value ?? 1);
  double get shown => Curves.easeOut.transform((((_clock?.value ?? 1) - .1) / .5).clamp(0.0, 1.0));

  void start() {
    if (length == Duration.zero) {
      _clock?.value = 1;
      return;
    }
    was = Map.of(seen);
    seen.clear();
    if (was.isEmpty) return;
    starting = true;
    (_clock ??= AnimationController(vsync: vsync)..addListener(notifyListeners)).land(length, from: 0, at: .86);
    notifyListeners();
    starting = false;
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }
}

class _TableGround extends SingleChildRenderObjectWidget {
  const _TableGround({required this.table, required super.child});
  final _Table table;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTable(table);
}

class _RenderTable extends RenderProxyBox {
  _RenderTable(_Table table) {
    table.ground = this;
  }
}

/// One place at the table, known by its [id]. Outside a scope it is only its child. [grows]: what is in it can be laid
/// out at any size on the way to its new one; a round face of one size only moves. [outOf]: whose place it comes out of
/// when it is new here, as a shared screen does out of the tile of whoever shares it. It opens to its size as one picture.
class Seat extends SingleChildRenderObjectWidget {
  const Seat({super.key, required this.id, this.grows = true, this.outOf, required super.child});
  final Object id;
  final Object? outOf;
  final bool grows;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSeat(id, _of(context), grows, outOf);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) => (renderObject as _RenderSeat).be(id, _of(context), grows, outOf);

  static _Table? _of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_TableScope>()?.table;
}

class _RenderSeat extends RenderProxyBox with Layered, Carried {
  _RenderSeat(this._id, this._table, this._may, this._outOf);
  Object _id;
  Object? _outOf;
  _Table? _table;
  bool _may;

  void be(Object id, _Table? table, bool may, Object? outOf) {
    _outOf = outOf;
    if (id == _id && identical(table, _table) && may == _may) return;
    if (attached) _table?.removeListener(_moved);
    _id = id;
    _table = table;
    _may = may;
    if (attached) _table?.addListener(_moved);
    markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _table?.addListener(_moved);
    lifted = _table?.moving ?? false;
  }

  @override
  void detach() {
    _table?.removeListener(_moved);
    super.detach();
  }

  void _moved() {
    final table = _table!;
    lifted = table.moving;
    if (table.starting) return markNeedsPaint();
    if (_grows) return markNeedsLayout();
    if (lifted) carried();
  }

  Rect? get _from => _table?.was[_id];
  bool get _grows => _may && _from != null && constraints.isTight && _table!.was.length <= _table!.most && _from!.size != constraints.biggest && !_stepsBack(_from!.size, constraints.biggest);

  /// Whether [to] is far smaller than [from] was.
  static bool _stepsBack(Size from, Size to) => from.width * from.height > to.width * to.height * 5;

  /// Whether going from [a] to [b] is going to another row and another column, among seats of about one size.
  static bool _crosses(Rect a, Rect b) {
    final way = b.center - a.center, area = (a.width * a.height) / (b.width * b.height);
    return way.dx.abs() > b.width / 2 && way.dy.abs() > b.height / 2 && area > .4 && area < 2.5;
  }

  @override
  void performLayout() {
    final table = _table;
    if (table == null || !table.moving || !_grows) return super.performLayout();
    size = constraints.biggest;
    child?.layout(BoxConstraints.tight(Size.lerp(_from!.size, size, table.at)!));
  }

  Offset get _home => MatrixUtils.transformPoint(getTransformTo(_table!.ground), Offset.zero);

  @override
  (Matrix4, double?) carry() {
    final table = _table, inner = child;
    if (table == null || table.ground == null || inner == null || !table.moving) return (Matrix4.identity(), null);
    final home = _home, from = _from, out = from == null && _outOf != null ? table.was[_outOf] : null;
    if (out != null && !out.isEmpty) {
      final to = home & size, k = (out.width / to.width) + (1 - out.width / to.width) * table.at;
      final centre = Offset.lerp(out.center, to.center, table.at)! - to.topLeft - size.center(Offset.zero) * k;
      table.seen[_id] = to;
      return (Matrix4.translationValues(centre.dx, centre.dy, 0)..scaleByDouble(k, k, 1, 1), (table.at * 2.5).clamp(0.0, 1.0));
    }
    if (from == null || _stepsBack(from.size, size) || _crosses(from, home & size)) {
      // Someone new here: in their place, once the others have made room for them.
      table.seen[_id] = home & size;
      final at = size.center(Offset.zero) - inner.size.center(Offset.zero) + Offset(0, Pace.rise * (1 - table.at));
      return (Matrix4.translationValues(at.dx, at.dy, 0), table.shown);
    }
    // A seat that does not grow keeps its middle on the way.
    final start = _grows ? from.topLeft : from.center - size.center(Offset.zero);
    final now = Offset.lerp(start, home, table.at)!, at = now - home;
    table.seen[_id] = now & inner.size;
    return (Matrix4.translationValues(at.dx, at.dy, 0), null);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (lifted) return paintCarried(context, offset);
    final table = _table;
    if (table?.ground != null && child != null) table!.seen[_id] = _home & size;
    super.paint(context, offset);
  }
}
