import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'motion.dart';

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
