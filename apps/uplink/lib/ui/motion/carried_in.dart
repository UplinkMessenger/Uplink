import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'motion.dart';

/// Where things stand that may be carried to another page, and where they stood on one that is being left. A place that
/// was left is kept for the two frames in which the next page is built, and is gone after: nothing comes from a page left
/// a minute ago.
abstract final class Places {
  static final _left = <Object, Rect>{};
  static final _here = <Object, List<_RenderLeaving>>{};

  /// A friend on their way into a call with them: from their chat, or from the card that rang.
  static Object friend(String id) => (friend: id);

  /// A picture in a call ([CallPicture.key]) on the call's page, and floating over the app: each comes out of the other.
  static Object shown(String picture) => (shown: picture);
  static Object floating(String picture) => (floating: picture);

  /// What is being sent, on the page it is sent from; and the card that says so, by its own id.
  static const sending = 'sending';
  static Object money(String id) => (money: id);

  /// What Stardust is spent from, where it is seen (the balance, or a button with the price on it); and a piece of the
  /// shop it goes into.
  static const purse = 'purse';
  static Object piece(String shopId) => (piece: shopId);

  /// A circle on its invite, by its seed; and where it lives once it is joined: on the rail, or at the head of its own
  /// page where there is none.
  static Object invite(String seed) => (invite: seed);
  static Object circle(String seed) => (circle: seed);

  /// What a call is come into with, on the page of who is in it; what it is left with; and what brings its picture back.
  static const join = 'join', leave = 'leave', popOut = 'popOut';

  /// What is on its way to a place ([sendOver]), and when each last set out for one: the frame's own time.
  static final coming = ValueNotifier<Set<Object>>(const {});
  static final _setOut = <Object, Duration>{};

  static void expect(Object id) {
    _setOut[id] = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    coming.value = {...coming.value, id};
  }

  static void here(Object id) => coming.value = {...coming.value}..remove(id);

  /// Whether [id] is on its way or has only just come: what it brings with it comes in too ([Rises.after]).
  static bool newly(Object id) {
    final at = _setOut[id];
    return at != null && SchedulerBinding.instance.currentSystemFrameTimeStamp - at < const Duration(seconds: 3);
  }

  /// Where [id] stands now, measured now; null where it is on no page.
  static Rect? standing(Object id) {
    final at = _here[id]?.last;
    return at == null || !at.hasSize || at.size.isEmpty ? null : at.localToGlobal(Offset.zero) & at.size;
  }

  static void _leave(Object id, Rect at) {
    if (at.isEmpty || !at.isFinite) return;
    _left[id] = at;
    final binding = SchedulerBinding.instance;
    void forget() {
      if (_left[id] == at) _left.remove(id);
    }

    binding
      ..addPostFrameCallback((_) => binding
        ..addPostFrameCallback((_) => forget())
        ..scheduleFrame())
      ..ensureVisualUpdate();
  }

  /// Where [id] comes from: where it was on the page just left, or else where it still stands.
  static Rect? take(Object id) => _left.remove(id) ?? _here[id]?.last._at;
}

/// What is known by [id] and may be carried to another page ([CarriedIn]).
class Leaving extends SingleChildRenderObjectWidget {
  const Leaving({super.key, required this.id, required super.child});
  final Object id;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderLeaving(id);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) => (renderObject as _RenderLeaving).id = id;
}

class _RenderLeaving extends RenderProxyBox {
  _RenderLeaving(this._id);
  Object _id;
  Rect? _at;

  set id(Object to) {
    if (to == _id) return;
    if (attached) _off();
    _id = to;
    _at = null;
    if (attached) _on();
    markNeedsPaint();
  }

  void _on() => (Places._here[_id] ??= []).add(this);
  void _off() {
    final here = Places._here[_id]?..remove(this);
    if (here?.isEmpty ?? false) Places._here.remove(_id);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _on();
  }

  @override
  void detach() {
    _off();
    if (_at case final at?) Places._leave(_id, at);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    // Measured while it stands: as it goes there is nothing left to measure it by.
    _at = localToGlobal(Offset.zero) & size;
  }
}

/// **Travel**, from page to page: one thing carried from the page it was on to its place on the page that opens: a
/// friend's face out of their chat into the call, a call into its small picture. It opens to its size as one finished
/// picture and goes along a slight bend, across first and then up or down. Where nothing was left under its [id],
/// [orElse] says where from; else it is simply there, or, where [arrives], comes up in its place.
class CarriedIn extends StatefulWidget {
  const CarriedIn({super.key, required this.id, required this.child, this.ms = 520, this.orElse, this.arrives = false});
  final Object id;
  final bool arrives;
  final Widget child;
  final int ms;
  final Rect? Function()? orElse;

  @override
  State<CarriedIn> createState() => _CarriedInState();
}

class _CarriedInState extends State<CarriedIn> with SingleTickerProviderStateMixin {
  AnimationController? _clock;
  Rect? _from;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final time = Pace.time(context, widget.ms);
    if (_asked) return;
    _asked = true;
    _from = Places.take(widget.id) ?? widget.orElse?.call();
    if (_from == null && !widget.arrives || time == Duration.zero) return;
    _clock = AnimationController(vsync: this, duration: time)..forward();
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Carriage(clock: _clock, from: _from, child: widget.child);
}

class _Carriage extends SingleChildRenderObjectWidget {
  const _Carriage({required this.clock, required this.from, required super.child});
  final AnimationController? clock;
  final Rect? from;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCarriedIn(clock, from);
}

class _RenderCarriedIn extends RenderProxyBox with Layered, Carried {
  _RenderCarriedIn(this.clock, this.from);
  final AnimationController? clock;
  final Rect? from;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    clock?.addListener(_move);
    lifted = clock?.isAnimating ?? false;
  }

  @override
  void detach() {
    clock?.removeListener(_move);
    super.detach();
  }

  void _move() {
    lifted = clock!.isAnimating;
    if (lifted) carried();
  }

  @override
  (Matrix4, double?) carry() {
    final from = this.from, t = clock?.value ?? 1;
    if (t >= 1 || size.isEmpty) return (Matrix4.identity(), null);
    if (from == null) {
      final k = .9 + .1 * Pace.arrive.transform(t), at = size.center(Offset.zero) * (1 - k);
      return (Matrix4.translationValues(at.dx, at.dy, 0)..scaleByDouble(k, k, 1, 1), Curves.easeOut.transform(math.min(1, t * 2.4)));
    }
    final home = localToGlobal(Offset.zero) & size;
    final ahead = Pace.arrive.transform(t), after = Pace.follow.transform(t);
    final first = from.shortestSide / size.shortestSide, k = first + (1 - first) * after;
    final centre = Offset(from.center.dx + (home.center.dx - from.center.dx) * ahead, from.center.dy + (home.center.dy - from.center.dy) * after);
    final at = centre - home.topLeft - size.center(Offset.zero) * k;
    return (Matrix4.translationValues(at.dx, at.dy, 0)..scaleByDouble(k, k, 1, 1), null);
  }

  @override
  void paint(PaintingContext context, Offset offset) => lifted ? paintCarried(context, offset) : super.paint(context, offset);

  // Where it is seen: what is measured inside it on its way is measured there.
  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) => transform.multiply(carry().$1);
}

/// **Settle**, for one part of a page that has just opened: it comes up into its place once whatever leads has set out,
/// [wait] milliseconds in. Later parts wait longer.
class Rises extends StatefulWidget {
  const Rises({super.key, this.after, this.wait = 0, this.far = 14, this.ms = Pace.large, required this.child});

  /// Only where this has just come ([Places.newly]) as the part is first there; at any time where null.
  final Object? after;
  final int wait, ms;
  final double far;
  final Widget child;

  @override
  State<Rises> createState() => _RisesState();
}

class _RisesState extends State<Rises> with SingleTickerProviderStateMixin {
  AnimationController? _clock;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final time = Pace.time(context, widget.wait + widget.ms);
    if (_asked) return;
    _asked = true;
    if (widget.after != null && !Places.newly(widget.after!)) return;
    if (time > Duration.zero) _clock = AnimationController(vsync: this, duration: time)..forward();
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }

  Pose _way(double t) {
    final own = ((t * (widget.wait + widget.ms) - widget.wait) / widget.ms).clamp(0.0, 1.0);
    return Pose(by: Offset(0, widget.far * (1 - Pace.arrive.transform(own))), light: Curves.easeOut.transform((own * 1.8).clamp(0.0, 1.0)));
  }

  @override
  Widget build(BuildContext context) => Posed(clock: _clock, way: _way, child: widget.child);
}
