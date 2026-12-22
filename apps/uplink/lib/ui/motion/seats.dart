import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'motion.dart';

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
