import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'motion.dart';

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
