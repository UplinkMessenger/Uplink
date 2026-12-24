import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../art/app_icon.dart';
import 'lifted.dart';
import 'pace.dart';

/// One thing drawn as far as [clock] has brought it: faded, a little short of its place and a little small, and with
/// [room] taking only that much of its own height (or width). The clock moves layout and paint alone, so nothing is
/// built again on the way, and at rest it is exactly its child: the same constraints, the same size, no layers.
class Fold extends SingleChildRenderObjectWidget {
  const Fold({
    super.key,
    required this.clock,
    this.going = false,
    this.from = Alignment.bottomCenter,
    this.room = false,
    this.axis = Axis.vertical,
    this.rise = 0,
    this.scale = 1,
    this.curve = Pace.arrive,
    this.fade = true,
    required super.child,
  });

  /// 1 where it stands, 0 where it is not there.
  final Animation<double> clock;

  /// It is on its way out: [clock] runs back, and it can no longer be pressed or read out.
  final bool going;
  final AlignmentGeometry from;
  final bool room;
  final Axis axis;
  final double rise, scale;
  final Curve curve;

  /// Off, it only moves.
  final bool fade;

  @override
  RenderFold createRenderObject(BuildContext context) => RenderFold(clock, going, from.resolve(Directionality.maybeOf(context) ?? TextDirection.ltr), room, axis, rise, scale, curve, fade);

  @override
  void updateRenderObject(BuildContext context, RenderFold renderObject) =>
      renderObject.show(clock, going, from.resolve(Directionality.maybeOf(context) ?? TextDirection.ltr), room, axis, rise, scale, curve, fade);
}

class RenderFold extends RenderBox with RenderObjectWithChildMixin<RenderBox>, Layered, Carried {
  RenderFold(this._clock, this._going, this._from, this._room, this._axis, this._rise, this._scale, this._curve, this._fade) : _moved = _going || _clock.value < 1 {
    lifted = _moved && !_room;
  }
  Animation<double> _clock;
  bool _going;
  Alignment _from;
  bool _room;
  Axis _axis;
  double _rise, _scale;
  Curve _curve;
  bool _fade;

  /// Whether it is on its way just now. One that only moves is carried; one whose room opens is laid out as it goes, so
  /// it is drawn again each time, through layers, with what is in it [Apart].
  bool _moved;

  void show(Animation<double> clock, bool going, Alignment from, bool room, Axis axis, double rise, double scale, Curve curve, bool fade) {
    if (!identical(clock, _clock)) {
      if (attached) _clock.removeListener(_tick);
      _clock = clock;
      if (attached) _clock.addListener(_tick);
      _tick();
    }
    if (going != _going) {
      _going = going;
      markNeedsSemanticsUpdate();
      _tick();
    }
    if (room != _room || axis != _axis) {
      _room = room;
      _axis = axis;
      lifted = _moved && !_room;
      markNeedsLayout();
    }
    if (from != _from || rise != _rise || scale != _scale || curve != _curve || fade != _fade) {
      _from = from;
      _rise = rise;
      _scale = scale;
      _curve = curve;
      _fade = fade;
      _tick();
    }
  }

  bool get _still => !_going && _clock.value >= 1;

  /// How much of it is there. Leaving runs the clock back, so its curve is turned round to start gently and go.
  double get shown => _still ? 1 : (_going ? 1 - Pace.leave.transform((1 - _clock.value).clamp(0.0, 1.0)) : _curve.transform(_clock.value.clamp(0.0, 1.0)));

  void _tick() {
    if (_moved == _still) {
      _moved = !_still;
      lifted = _moved && !_room;
      markNeedsCompositingBitsUpdate();
    }
    _room ? markNeedsLayout() : carried();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _clock.addListener(_tick);
    if (_moved == _still) _tick();
  }

  @override
  void detach() {
    _clock.removeListener(_tick);
    _layers.layer = null;
    _clip.layer = null;
    super.detach();
  }

  @override
  void dispose() {
    _layers.layer = null;
    _clip.layer = null;
    super.dispose();
  }

  // Layout: its child's, and with room as much of that as is there.

  double _part(Axis axis) => _room && axis == _axis ? shown.clamp(0.0, 1.0) : 1;
  Size _of(Size child) => Size(child.width * _part(Axis.horizontal), child.height * _part(Axis.vertical));

  @override
  double computeMinIntrinsicWidth(double height) => (child?.getMinIntrinsicWidth(height) ?? 0) * _part(Axis.horizontal);
  @override
  double computeMaxIntrinsicWidth(double height) => (child?.getMaxIntrinsicWidth(height) ?? 0) * _part(Axis.horizontal);
  @override
  double computeMinIntrinsicHeight(double width) => (child?.getMinIntrinsicHeight(width) ?? 0) * _part(Axis.vertical);
  @override
  double computeMaxIntrinsicHeight(double width) => (child?.getMaxIntrinsicHeight(width) ?? 0) * _part(Axis.vertical);

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final inner = child;
    return inner == null ? constraints.smallest : constraints.constrain(_of(inner.getDryLayout(constraints)));
  }

  @override
  double? computeDryBaseline(covariant BoxConstraints constraints, TextBaseline baseline) {
    final inner = child;
    final at = inner?.getDryBaseline(constraints, baseline);
    if (inner == null || at == null) return null;
    final whole = inner.getDryLayout(constraints);
    return at + _place(constraints.constrain(_of(whole)), whole).dy;
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) {
    final inner = child;
    final at = inner?.getDistanceToActualBaseline(baseline);
    return inner == null || at == null ? null : at + _place(size, inner.size).dy;
  }

  @override
  void performLayout() {
    final inner = child;
    if (inner == null) {
      size = constraints.smallest;
      return;
    }
    inner.layout(constraints, parentUsesSize: true);
    size = constraints.constrain(_of(inner.size));
  }

  /// Where the child stands in what room there is: pinned to the far edge, so it comes from behind the one it opens from.
  Offset _place(Size size, Size child) {
    if (!_room) return Offset.zero;
    return _axis == Axis.vertical ? Offset(0, (size.height - child.height) * (1 - _from.y) / 2) : Offset((size.width - child.width) * (1 - _from.x) / 2, 0);
  }

  Matrix4 _way(Size child) {
    final p = shown;
    final at = _place(size, child) + Offset(_from.x, _from.y) * (_rise * (1 - p));
    final small = _scale + (1 - _scale) * p;
    final about = _from.alongSize(child);
    return Matrix4.translationValues(at.dx + about.dx, at.dy + about.dy, 0)
      ..scaleByDouble(small, small, 1, 1)
      ..translateByDouble(-about.dx, -about.dy, 0, 1);
  }

  // Paint.

  final _layers = LayerHandle<OpacityLayer>();
  final _clip = LayerHandle<ClipRectLayer>();

  @override
  bool get alwaysNeedsCompositing => child != null && _moved && _fade;

  @override
  (Matrix4, double?) carry() => (child == null ? Matrix4.identity() : _way(child!.size), _fade ? shown : null);

  @override
  void paint(PaintingContext context, Offset offset) {
    final inner = child;
    if (inner == null) return;
    if (_still) {
      _layers.layer = null;
      _clip.layer = null;
      return context.paintChild(inner, offset);
    }
    if (lifted) return paintCarried(context, offset);
    final light = _fade ? (shown.clamp(0.0, 1.0) * 255).round() : 255;
    if (light == 0) return;
    void faded(PaintingContext context, Offset offset) {
      if (!_fade) {
        _layers.layer = null;
        context.pushTransform(needsCompositing, offset, _way(inner.size), (context, offset) => context.paintChild(inner, offset));
        return;
      }
      _layers.layer = context.pushOpacity(offset, light, (context, offset) => context.pushTransform(needsCompositing, offset, _way(inner.size), (context, offset) => context.paintChild(inner, offset)), oldLayer: _layers.layer);
    }

    _clip.layer = context.pushClipRect(needsCompositing, offset, Offset.zero & size, faded, oldLayer: _clip.layer);
  }

  @override
  void applyPaintTransform(covariant RenderObject child, Matrix4 transform) {
    if (!_still) transform.multiply(_way((child as RenderBox).size));
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => !_going && super.hitTest(result, position: position);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final inner = child;
    if (inner == null) return false;
    if (_still) return inner.hitTest(result, position: position);
    return result.addWithPaintTransform(transform: _way(inner.size), position: position, hitTest: (result, at) => inner.hitTest(result, position: at));
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (!_going) super.visitChildrenForSemantics(visitor);
  }
}

/// **Unfold.** Something that comes and goes: give it as [child], or null when it is not there. It opens from [from]
/// and leaves the same way, holding what it last showed until it has gone. With [room] the space it takes opens and
/// closes with it; without, it only moves where it stands (an overlay, a card).
class Unfold extends StatefulWidget {
  const Unfold({
    super.key,
    required this.child,
    this.from = Alignment.bottomCenter,
    this.room = true,
    this.axis = Axis.vertical,
    this.rise = Pace.rise,
    this.scale = 1,
    this.ms = Pace.medium,
    this.onInsert = false,
    this.onGone,
  });

  final Widget? child;

  /// The edge or corner it opens from, and goes back to.
  final Alignment from;
  final bool room;
  final Axis axis;

  /// How far it moves, and how small it starts.
  final double rise, scale;
  final int ms;

  /// Whether what is there in the first frame opens too. Off, it is simply there, as a page that opens with it has it.
  final bool onInsert;

  /// It has gone: what stood for it can be let go.
  final VoidCallback? onGone;

  @override
  State<Unfold> createState() => _UnfoldState();
}

class _UnfoldState extends State<Unfold> with SingleTickerProviderStateMixin {
  AnimationController? _clock;
  Widget? _held;
  bool _first = true;

  /// While the clock is set in the middle of a build: what it says then is dealt with by who set it.
  bool _setting = false;

  AnimationController get _c => _clock ??= AnimationController(vsync: this, value: widget.child == null ? 0 : 1)
    ..addStatusListener((s) {
      if (s != AnimationStatus.dismissed || _setting || !mounted) return;
      setState(() => _held = null);
      widget.onGone?.call();
    });

  /// It has gone in this very build: nothing of it was seen yet, or nothing moves here. Whoever keeps its place hears of
  /// it once the build is over.
  void _over() {
    _held = null;
    if (widget.onGone == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.child == null) widget.onGone?.call();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_first) {
      if (Pace.still(context) && (_clock?.isAnimating ?? false)) {
        _setting = true;
        _clock!.value = widget.child == null ? 0 : 1;
        _setting = false;
        if (widget.child == null) _over();
      }
      return;
    }
    _first = false;
    _held = widget.child;
    if (widget.onInsert && _held != null) _show(true, from: 0);
  }

  @override
  void didUpdateWidget(Unfold old) {
    super.didUpdateWidget(old);
    if (widget.child != null) _held = widget.child;
    if ((widget.child == null) != (old.child == null)) _show(widget.child != null);
  }

  void _show(bool on, {double? from}) {
    // Once the frame is done: while it is built, what holds the focus may be on its way out of the tree.
    if (!on) WidgetsBinding.instance.addPostFrameCallback((_) => _letGo());
    final time = Pace.time(context, widget.ms);
    _setting = true;
    if (time == Duration.zero) {
      _clock?.value = on ? 1 : 0;
    } else {
      final c = _c;
      if (from != null) {
        c.value = from;
      } else if (on && !c.isAnimating) {
        c.value = 0;
      } else if (!on && !c.isAnimating) {
        c.value = 1;
      }
      on ? c.land(time) : c.animateBack(0, duration: time * Pace.leaving);
    }
    _setting = false;
    if (!on && !(_clock?.isAnimating ?? false)) _over();
  }

  /// What is on its way out holds no focus.
  void _letGo() {
    if (!mounted || widget.child != null) return;
    final node = FocusManager.instance.primaryFocus;
    final at = node?.context;
    if (at == null || !at.mounted) return;
    var inside = false;
    at.visitAncestorElements((e) {
      if (identical(e, context)) inside = true;
      return !inside;
    });
    if (inside) node!.unfocus();
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final held = _held;
    if (held == null) return const SizedBox.shrink();
    // One tree throughout, so what is inside keeps its state as it opens and closes.
    return Fold(
      clock: _clock ?? kAlwaysCompleteAnimation,
      going: widget.child == null,
      from: widget.from,
      room: widget.room,
      axis: widget.axis,
      rise: widget.rise,
      scale: widget.scale,
      child: widget.room ? Apart(clock: _clock, child: held) : held,
    );
  }
}

/// **Unfold**, for a short column (or a row) whose parts come and go: one that comes opens where it stands and one that
/// goes closes up from where it stood, while the rest only make room. What is there in the first frame is simply there.
///
/// A part is known by its key, or by its type where it has none ([same] says otherwise). A change of more than [most]
/// at once is another list, not something that came, and [group] says outright when it is one: neither moves.
class Comings extends StatefulWidget {
  const Comings({
    super.key,
    required this.children,
    this.axis = Axis.vertical,
    this.from,
    this.cross = CrossAxisAlignment.stretch,
    this.same,
    this.most = 6,
    this.rise = Pace.rise,
    this.ms = Pace.medium,
    this.group,
  });
  final List<Widget> children;
  final Axis axis;

  /// The edge each opens from: by default the one before it.
  final Alignment? from;
  final CrossAxisAlignment cross;
  final bool Function(Widget a, Widget b)? same;
  final int most, ms;
  final double rise;
  final Object? group;

  @override
  State<Comings> createState() => _ComingsState();
}

/// One part, and whether it came after the first frame or is on its way out.
class _Part {
  _Part(this.child, {this.came = false}) : id = _next++;
  static int _next = 0;
  final int id;
  Widget child;
  final bool came;
  bool gone = false;
}

class _ComingsState extends State<Comings> {
  late List<_Part> _parts = [for (final c in widget.children) _Part(c)];

  bool _same(Widget a, Widget b) => Widget.canUpdate(a, b) && (widget.same?.call(a, b) ?? true);

  @override
  void didUpdateWidget(Comings old) {
    super.didUpdateWidget(old);
    final here = [for (final p in _parts) if (!p.gone) p], next = widget.children;
    if (widget.group != old.group) {
      _parts = [for (final c in next) _Part(c)];
    } else if (!_stay(here, next)) {
      _match(here, next);
    }
  }

  /// Most rebuilds change nothing about who is here: each part takes its new self, and that is all.
  bool _stay(List<_Part> here, List<Widget> next) {
    if (here.length != next.length) return false;
    for (var i = 0; i < next.length; i++) {
      if (!Widget.canUpdate(here[i].child, next[i])) return false;
    }
    for (var i = 0; i < next.length; i++) {
      here[i].child = next[i];
    }
    return true;
  }

  void _match(List<_Part> here, List<Widget> next) {
    // The longest run both have in common, in order: what stays.
    final n = here.length, m = next.length;
    final run = [for (var i = 0; i <= n; i++) List.filled(m + 1, 0)];
    for (var i = n - 1; i >= 0; i--) {
      for (var j = m - 1; j >= 0; j--) {
        run[i][j] = _same(here[i].child, next[j]) ? run[i + 1][j + 1] + 1 : math.max(run[i + 1][j], run[i][j + 1]);
      }
    }
    final kept = run[0][0];
    final still = Pace.still(context) || (kept == 0 && n > 0) || math.max(n, m) - kept > widget.most;
    final now = <_Part>[], out = <_Part>[], came = <Widget>[];

    // Between two that stay: one of the same kind takes the place of one that went, and the rest go or come.
    void close() {
      while (out.isNotEmpty || came.isNotEmpty) {
        final p = out.isEmpty ? null : out.removeAt(0), w = came.isEmpty ? null : came.removeAt(0);
        if (p != null && w != null && Widget.canUpdate(p.child, w)) {
          now.add(p..child = w);
          continue;
        }
        if (p != null && !still) now.add(p..gone = true);
        if (w != null) now.add(_back(w, still) ?? _Part(w, came: !still));
      }
    }

    var i = 0, j = 0;
    while (i < n || j < m) {
      if (i < n && j < m && _same(here[i].child, next[j])) {
        close();
        now.add(here[i++]..child = next[j++]);
      } else if (j < m && (i == n || run[i][j + 1] >= run[i + 1][j])) {
        came.add(next[j++]);
      } else {
        out.add(here[i++]);
      }
    }
    close();
    // What was already leaving stays beside what it stood after.
    if (!still) {
      for (var at = 0; at < _parts.length; at++) {
        final p = _parts[at];
        if (!p.gone || now.contains(p)) continue;
        now.insert(at == 0 ? 0 : now.indexOf(_parts[at - 1]) + 1, p);
      }
    }
    _parts = now;
  }

  /// One that comes again while it is still on its way out turns round, and is not there twice.
  _Part? _back(Widget w, bool still) {
    if (still) return null;
    for (final p in _parts) {
      if (p.gone && _same(p.child, w)) {
        return p
          ..gone = false
          ..child = w;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => Flex(
    direction: widget.axis,
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: widget.cross,
    children: [
      for (final p in _parts)
        Unfold(
          key: ValueKey(p.id),
          axis: widget.axis,
          from: widget.from ?? (widget.axis == Axis.vertical ? Alignment.topCenter : Alignment.centerLeft),
          rise: widget.rise,
          ms: widget.ms,
          onInsert: p.came,
          onGone: () => _forget(p),
          child: p.gone ? null : p.child,
        ),
    ],
  );

  /// It has closed up: its place is no longer kept.
  void _forget(_Part p) {
    if (mounted && p.gone) setState(() => _parts.remove(p));
  }
}

/// The mark at the end of a heading that folds: down while its rows show, turned to the reading direction while they
/// are put away.
class FoldMark extends StatelessWidget {
  const FoldMark({super.key, required this.folded, required this.size, required this.color});
  final bool folded;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => AnimatedRotation(
        turns: folded ? (Directionality.of(context) == TextDirection.rtl ? .25 : -.25) : 0,
        duration: Pace.time(context),
        curve: Pace.arrive,
        child: AppIcon(Lucide.chevronDown, size: size, color: color),
      );
}
