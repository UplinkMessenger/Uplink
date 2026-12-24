import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'lifted.dart';
import 'pace.dart';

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

  /// The two stars of an invite pass, on the pass that was pressed and on the page it opens.
  static const pass = 'pass';

  /// A circle on its invite, by its seed; and where it lives once it is joined: on the rail, or at the head of its own
  /// page where there is none.
  static Object invite(String seed) => (invite: seed);
  static Object circle(String seed) => (circle: seed);

  /// What a call is come into with, on the page of who is in it; and what it is left with.
  static const join = 'join', leave = 'leave';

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
/// picture and goes along a slight bend, across first and then up or down. Where nothing was left under its [id]
/// it is simply there, or, where [arrives], comes up in its place.
class CarriedIn extends StatefulWidget {
  const CarriedIn({super.key, required this.id, required this.child, this.ms = 520, this.arrives = false});
  final Object id;
  final bool arrives;
  final Widget child;
  final int ms;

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
    _from = Places.take(widget.id);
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

/// **Travel**, into something and out of it again in the same place on the screen: a call. As it opens, a ring grows out
/// of what was pressed ([from]) and the call is what is inside it; as it ends, it closes the same way into what ended it
/// ([into]), and what was there before is there already. Where neither is on the page it is the middle of it.
///
/// Turned round on its way, it goes back from where it had got to. One inside another leaves it to the outer.
class Door extends StatefulWidget {
  const Door({super.key, required this.open, required this.from, required this.into, required this.child});
  final bool open;
  final Object from, into;
  final Widget child;

  /// Milliseconds.
  static const ms = 560;

  @override
  State<Door> createState() => _DoorState();
}

class _DoorState extends State<Door> with TickerProviderStateMixin {
  final _page = GlobalKey();
  bool _within = false;
  SteadyClock? _clock;
  _Ring? _ring;
  ui.Image? _before;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _within = context.findAncestorStateOfType<_DoorState>() != null;
  }

  @override
  void didUpdateWidget(Door old) {
    super.didUpdateWidget(old);
    if (old.open == widget.open || _within) return;
    final had = _ring?.reach;
    _over();
    final box = context.findRenderObject();
    // Under another page nobody sees it, and it is not kept for when they come back.
    if (Pace.still(context) || !TickerMode.valuesOf(context).enabled || box is! RenderBox || !box.hasSize) return;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final before = _before = lastSeen(_page, ratio);
    if (before == null) return;
    final place = Places.standing(widget.open ? widget.from : widget.into);
    final at = place == null ? null : box.globalToLocal(place.center);
    final clock = _clock = SteadyClock(this, Door.ms, () => setState(_over));
    _ring = _Ring(clock.way, before, ratio, at, opens: widget.open, had: had ?? (widget.open ? 0 : 1));
  }

  void _over() {
    _clock?.dispose();
    _before?.dispose();
    _clock = null;
    _ring = null;
    _before = null;
  }

  @override
  void dispose() {
    _over();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _within
      ? widget.child
      : ApartPaint(on: _ring != null, foregroundPainter: _ring, child: RepaintBoundary(key: _page, child: widget.child));
}

class _Ring extends CustomPainter {
  _Ring(this.way, this.before, this.ratio, this.from, {required this.opens, required this.had}) : super(repaint: way);
  final Animation<double> way;
  final ui.Image before;
  final double ratio;
  final Offset? from;
  final bool opens;

  /// How far open it was as it set out.
  final double had;

  static const _opening = Cubic(.5, .05, .2, 1), _closing = Cubic(.55, .06, .25, 1);

  /// How far open it is now, of all the way.
  double get reach => opens ? had + (1 - had) * _opening.transform(way.value) : had * (1 - _closing.transform(way.value));

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    final at = from == null || !box.contains(from!) ? box.center : from!;
    final far = [box.topLeft, box.topRight, box.bottomLeft, box.bottomRight].map((c) => (c - at).distance).reduce(math.max);
    final open = far * reach;
    final all = Offset.zero & Size(before.width.toDouble(), before.height.toDouble());
    canvas
      ..save()
      ..clipRect(box)
      ..save();
    if (opens) {
      canvas
        ..clipPath(Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(box)
          ..addOval(Rect.fromCircle(center: at, radius: open)))
        ..drawImageRect(before, all, Offset.zero & all.size / ratio, Paint());
    } else {
      // In its place to the end, so what both pages have is not seen twice; the last of it, what it was ended with, goes
      // out as the ring gets there.
      canvas
        ..clipPath(Path()..addOval(Rect.fromCircle(center: at, radius: open)))
        ..drawImageRect(before, all, Offset.zero & all.size / ratio, Paint()..color = Color.fromRGBO(0, 0, 0, (open / 22).clamp(0.0, 1.0)));
    }
    canvas.restore();
    // The ring's own light, and a fainter one it has left behind it.
    final light = math.sin(math.pi * math.sqrt(opens ? reach : 1 - reach).clamp(0.0, 1.0));
    for (final (i, r) in [open, opens ? open * .84 : open * 1.14].indexed) {
      if (light <= .01 || r < 1) continue;
      final line = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = i == 0 ? 2 : 1.1
        ..color = Color.fromRGBO(255, 255, 255, light * (i == 0 ? .8 : .28));
      canvas.drawCircle(at, r, line);
      // Its own edge, for where it goes over a light page.
      if (i == 0) canvas.drawCircle(at, r + 1.5, line..strokeWidth = 1..color = Color.fromRGBO(0, 0, 0, light * .3));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Ring old) => old.before != before || old.way != way;
}

/// The clock of something that has left a picture of itself over what comes next ([Door]). It
/// starts once what comes next is drawn, and never makes up for a frame that took long: a page built for the first time
/// or a microphone let go of holds it, and does not eat the way it was to go.
class SteadyClock {
  SteadyClock(TickerProvider by, this.ms, this.over) : _way = AnimationController(vsync: by) {
    _ticker = by.createTicker(_on);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_gone) _ticker.start();
    });
  }

  /// The most it goes on in one frame: milliseconds.
  static const step = 34;

  final int ms;
  final VoidCallback over;
  final AnimationController _way;
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  bool _gone = false;

  Animation<double> get way => _way;

  void _on(Duration now) {
    final by = math.min((now - _last).inMicroseconds, step * 1000);
    _last = now;
    _way.value += by / (ms * 1000);
    if (_way.value >= 1) over();
  }

  void dispose() {
    _gone = true;
    _ticker.dispose();
    _way.dispose();
  }
}

/// What [boundary] last showed, as a picture; null where there is none to be had. Asked for while its new contents are
/// being built, so it is what was on the screen a moment ago. Whoever asks puts it away.
ui.Image? lastSeen(GlobalKey boundary, double ratio) {
  final box = boundary.currentContext?.findRenderObject();
  if (box is! RenderRepaintBoundary || !box.hasSize || box.size.isEmpty) return null;
  var ready = true;
  assert(() {
    ready = !box.debugNeedsPaint;
    return true;
  }());
  if (!ready) return null;
  try {
    return box.toImageSync(pixelRatio: ratio);
  } catch (_) {
    // Nothing drawn yet, or a picture this device can't take. The new page still arrives.
    return null;
  }
}

/// **Travel**, for a page. When [place] changes, what is shown goes out the way it lies and the new page comes from the
/// way you went: [at] is where a place stands on its line, so a folder inside this one comes from the end, and the way
/// back from the start. What leaves is a picture of itself, so nothing is ever built twice.
class Passage extends StatefulWidget {
  const Passage({super.key, required this.place, required this.child, this.at = 0, this.axis = Axis.horizontal, this.reach = 20, this.ms = Pace.medium, this.dissolve = false, this.toward = 0});
  final Object? place;
  final num at;
  final Axis axis;

  /// How far a page comes, in points.
  final double reach;
  final int ms;

  /// The new page is whole from its first frame, and the old one fades from over it.
  final bool dissolve;

  /// Which side what leaves closes up toward, where something there took it: -1 its start, 1 its end.
  final int toward;
  final Widget child;

  @override
  State<Passage> createState() => _PassageState();
}

class _PassageState extends State<Passage> with SingleTickerProviderStateMixin {
  final _page = GlobalKey();
  AnimationController? _clock;
  ui.Image? _last;
  double _ratio = 1, _way = 0;

  @override
  void didUpdateWidget(Passage old) {
    super.didUpdateWidget(old);
    if (widget.place == old.place) return;
    final time = Pace.time(context, widget.ms);
    _drop();
    if (time == Duration.zero) {
      _clock?.value = 1;
      return;
    }
    _ratio = MediaQuery.devicePixelRatioOf(context);
    _last = lastSeen(_page, _ratio);
    _way = (widget.at - old.at).sign.toDouble();
    (_clock ??= AnimationController(vsync: this)
          ..addStatusListener((s) {
            if (s == AnimationStatus.completed && mounted) setState(_drop);
          }))
        .land(time, from: 0, at: widget.dissolve ? 1 : math.max(.62, Pace.landing(Pace.arrive, widget.reach)));
  }

  void _drop() {
    _last?.dispose();
    _last = null;
  }

  @override
  void dispose() {
    _drop();
    _clock?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clock = _clock;
    final sign = widget.axis == Axis.horizontal && Directionality.of(context) == TextDirection.rtl ? -_way : _way;
    return ApartPaint(
      on: _last != null,
      foregroundPainter: _last == null || clock == null ? null : _Leaving(clock, _last!, _ratio, widget.axis, sign * widget.reach, widget.dissolve, Directionality.of(context) == TextDirection.rtl ? -widget.toward : widget.toward),
      child: RepaintBoundary(
        key: _page,
        child: Posed(
          clock: widget.dissolve ? null : clock,
          way: (t) {
            final off = sign * widget.reach * (1 - Pace.arrive.transform(t));
            return Pose(by: widget.axis == Axis.horizontal ? Offset(off, 0) : Offset(0, off), light: Curves.easeOut.transform((t / .6).clamp(0.0, 1.0)));
          },
          child: widget.child,
        ),
      ),
    );
  }
}

class _Leaving extends CustomPainter {
  _Leaving(this.clock, this.last, this.ratio, this.axis, this.reach, this.slow, this.toward) : super(repaint: clock);
  final int toward;
  final bool slow;
  final Animation<double> clock;
  final ui.Image last;
  final double ratio, reach;
  final Axis axis;

  @override
  void paint(Canvas canvas, Size size) {
    // Gone in the first third, so the two are never read together; bones take as long as there is.
    final p = slow ? Curves.easeOut.transform(clock.value) : (clock.value / .36).clamp(0.0, 1.0);
    if (p >= 1) return;
    final off = -reach * .5 * Pace.leave.transform(p);
    canvas.save();
    if (toward == 0) {
      canvas.clipRect(Offset.zero & size);
    } else {
      final wide = size.width * (1 - Pace.arrive.transform(clock.value));
      canvas.clipRect(Rect.fromLTWH(toward < 0 ? 0 : size.width - wide, 0, wide, size.height));
    }
    paintImage(
      canvas: canvas,
      rect: (axis == Axis.horizontal ? Offset(off, 0) : Offset(0, off)) & Size(last.width / ratio, last.height / ratio),
      image: last,
      fit: BoxFit.fill,
      opacity: toward == 0 ? 1 - p : 1 - Pace.leave.transform(clock.value),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Leaving old) => old.last != last || old.clock != clock;
}

/// Bones giving way to what they stood for: while [waiting] it is only its child; once the wait is over the bones fade
/// from over the real thing, which is in its place from the first frame.
class Arrived extends StatelessWidget {
  const Arrived({super.key, required this.waiting, required this.child});
  final bool waiting;
  final Widget child;

  @override
  Widget build(BuildContext context) => Passage(place: waiting, reach: 0, ms: Pace.medium, dissolve: true, child: child);
}
