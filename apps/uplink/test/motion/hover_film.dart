// One hover for everything that can be pressed, five ways: the same controls, the same hand, on film. A concept each,
// to choose from; the app has none of them yet.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/sms.dart' show Person;
import 'package:ghost_messaging/ui/common.dart' show Avatar;
import 'package:ghost_messaging/ui/motion/motion.dart';
import 'package:glacier/glacier.dart';

import '../studio/fixtures.dart';
import 'film.dart';
import 'more_film.dart' show Stage;

enum Hover {
  /// One ground, carried by the pointer from a control to its neighbour.
  carry,

  /// Light under the pointer, and on the rim nearest it.
  light,

  /// The control's edge, drawn from where the pointer came in.
  edge,

  /// The ground opens from where the pointer came in, and closes where it left.
  open,

  /// The control comes up a little, with light on its top edge.
  lift,
}

/// What a control has under it at rest: nothing, a ground of its own, or the ink itself.
enum Ground { none, own, ink }

const _in = 240, _out = 170;

class _Way extends InheritedWidget {
  const _Way(this.way, {required super.child});
  final Hover way;
  static Hover of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Way>()!.way;
  @override
  bool updateShouldNotify(_Way old) => old.way != way;
}

/// Controls side by side, which share the carried ground.
class Neighbours extends StatefulWidget {
  const Neighbours({super.key, required this.child});
  final Widget child;
  @override
  State<Neighbours> createState() => NeighboursState();
}

class NeighboursState extends State<Neighbours> with TickerProviderStateMixin {
  late final _go = AnimationController(vsync: this, duration: const Duration(milliseconds: 300), value: 1);
  late final _here = AnimationController(vsync: this, duration: const Duration(milliseconds: _in), reverseDuration: const Duration(milliseconds: _out));
  Rect _from = Rect.zero, _to = Rect.zero;
  double _fromR = 0, _toR = 0, _fromInk = 0, _toInk = 0;
  Object? _on;
  Timer? _leaving;

  Rect get _now {
    double edge(double a, double b, bool leads) => ui.lerpDouble(a, b, (leads ? Pace.arrive : Pace.follow).transform(_go.value))!;
    return Rect.fromLTRB(
      edge(_from.left, _to.left, _to.left < _from.left), edge(_from.top, _to.top, _to.top < _from.top),
      edge(_from.right, _to.right, _to.right > _from.right), edge(_from.bottom, _to.bottom, _to.bottom > _from.bottom),
    );
  }

  double _mid(double a, double b) => ui.lerpDouble(a, b, Curves.easeOut.transform(_go.value))!;

  void enter(HoverSpotState spot) {
    _leaving?.cancel();
    final box = spot.context.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(Offset.zero, ancestor: context.findRenderObject()) & box.size;
    final r = math.min(spot.widget.corner, at.shortestSide / 2), ink = spot.widget.ground == Ground.ink ? 1.0 : 0.0;
    if (_here.value < .15) {
      // Nobody was here: it comes up in its place.
      _from = _to = at;
      _fromR = _toR = r;
      _fromInk = _toInk = ink;
      _go.value = 1;
    } else {
      final now = _now, nowR = _mid(_fromR, _toR), nowInk = _mid(_fromInk, _toInk);
      _from = now;
      _fromR = nowR;
      _fromInk = nowInk;
      _to = at;
      _toR = r;
      _toInk = ink;
      _go.forward(from: 0);
    }
    _on = spot;
    _here.forward();
  }

  void leave(HoverSpotState spot) {
    if (_on != spot) return;
    _leaving?.cancel();
    _leaving = Timer(const Duration(milliseconds: 80), () => _here.reverse());
  }

  @override
  void dispose() {
    _leaving?.cancel();
    _go.dispose();
    _here.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(foregroundPainter: _Carried(this, context.tokens.color('app-ink'), context.tokens.color('app-paper')), child: widget.child);
}

class _Carried extends CustomPainter {
  _Carried(this.s, this.ink, this.paper) : super(repaint: Listenable.merge([s._go, s._here]));
  final NeighboursState s;
  final Color ink, paper;

  @override
  void paint(Canvas canvas, Size size) {
    final v = s._here.value;
    if (v == 0) return;
    final up = Pace.arrive.transform(v), k = s._mid(s._fromInk, s._toInk);
    final at = s._now;
    final r = RRect.fromRectAndRadius(at.deflate((1 - up) * math.min(4, at.shortestSide * .08)), Radius.circular(s._mid(s._fromR, s._toR)));
    canvas.drawRRect(r, Paint()..color = Color.lerp(ink.withValues(alpha: .1), paper.withValues(alpha: .2), k)!.withValues(alpha: ui.lerpDouble(.1, .2, k)! * up));
  }

  @override
  bool shouldRepaint(_Carried old) => true;
}

/// Anything that can be pressed.
class HoverSpot extends StatefulWidget {
  const HoverSpot({super.key, this.corner = 999, this.ground = Ground.none, required this.builder});
  final double corner;
  final Ground ground;

  /// Drawn with [on] going from 0 to 1 as it is pointed at: what it says comes from the quieter ink to the full one.
  final Widget Function(BuildContext context, double on) builder;
  @override
  State<HoverSpot> createState() => HoverSpotState();
}

class HoverSpotState extends State<HoverSpot> with SingleTickerProviderStateMixin {
  late final _v = AnimationController(vsync: this, duration: const Duration(milliseconds: _in), reverseDuration: const Duration(milliseconds: _out));
  final _at = ValueNotifier(Offset.zero);
  Offset _door = Offset.zero;

  double get _amount => _v.status == AnimationStatus.reverse ? Curves.easeOut.transform(_v.value) : Pace.arrive.transform(_v.value);

  @override
  void dispose() {
    _v.dispose();
    _at.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final way = _Way.of(context), t = context.tokens;
    final group = way == Hover.carry ? context.findAncestorStateOfType<NeighboursState>() : null;
    final body = AnimatedBuilder(animation: _v, builder: (context, _) => widget.builder(context, Curves.easeOut.transform(_v.value)));
    final paint = _Mark(this, way, t.color('app-ink'), t.color('app-paper'), widget.corner, widget.ground);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (e) {
        _at.value = e.localPosition;
        if (_v.value == 0) _door = e.localPosition;
        _v.forward();
        group?.enter(this);
      },
      onHover: (e) => _at.value = e.localPosition,
      onExit: (e) {
        if (_v.value == 1) _door = e.localPosition;
        _v.reverse();
        group?.leave(this);
      },
      child: switch (way) {
        Hover.carry => body,
        Hover.lift => AnimatedBuilder(
          animation: _v,
          child: CustomPaint(painter: paint, foregroundPainter: widget.ground == Ground.none ? null : _Rim(this, t.color('app-ink'), widget.corner, widget.ground), child: body),
          builder: (context, child) => Transform.translate(offset: Offset(0, -2 * _amount), child: child),
        ),
        _ => CustomPaint(painter: widget.ground == Ground.none ? paint : null, foregroundPainter: widget.ground == Ground.none ? null : paint, child: body),
      },
    );
  }
}

RRect _shape(Size size, double corner, [double by = 0]) {
  final r = math.min(corner, size.shortestSide / 2);
  return RRect.fromRectAndRadius((Offset.zero & size).inflate(by), Radius.circular(math.max(0, r + by)));
}

class _Mark extends CustomPainter {
  _Mark(this.s, this.way, this.ink, this.paper, this.corner, this.ground) : super(repaint: Listenable.merge([s._v, if (way == Hover.light) s._at]));
  final HoverSpotState s;
  final Hover way;
  final Color ink, paper;
  final double corner;
  final Ground ground;

  @override
  void paint(Canvas canvas, Size size) {
    final v = s._amount;
    if (v <= 0) return;
    final shape = _shape(size, corner), solid = ground == Ground.ink;
    switch (way) {
      case Hover.carry:
        break;
      case Hover.light:
        final p = s._at.value, r = math.max(64.0, math.min(150.0, size.longestSide * .55));
        if (solid) {
          // On a light ground the light is what is left: it dims away from the pointer.
          canvas.drawRRect(shape, Paint()..shader = ui.Gradient.radial(p, r * 1.1, [paper.withValues(alpha: .03 * v), paper.withValues(alpha: .26 * v)]));
          return;
        }
        canvas.drawRRect(shape, Paint()..color = ink.withValues(alpha: .045 * v));
        canvas.drawRRect(shape, Paint()..shader = ui.Gradient.radial(p, r, [ink.withValues(alpha: .15 * v), ink.withValues(alpha: 0)]));
        canvas.drawRRect(_shape(size, corner, -.5), Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..shader = ui.Gradient.radial(p, r, [ink.withValues(alpha: .6 * v), ink.withValues(alpha: .04 * v)]));
      case Hover.edge:
        if (!solid) canvas.drawRRect(shape, Paint()..color = ink.withValues(alpha: .04 * v));
        final line = (Path()..addRRect(_shape(size, corner, solid ? 3 : -.75))).computeMetrics().first;
        var near = 0.0, best = double.infinity;
        for (var i = 0; i < 48; i++) {
          final d = line.length * i / 48, far = (line.getTangentForOffset(d)!.position - s._door).distanceSquared;
          if (far < best) (best, near) = (far, d);
        }
        final reach = line.length / 2 * v, a = near - reach, b = near + reach;
        final brush = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 1.25
          ..color = ink.withValues(alpha: .46 * math.min(1, v * 3));
        if (v > .999) {
          canvas.drawPath(line.extractPath(0, line.length)..close(), brush);
          return;
        }
        canvas.drawPath(line.extractPath(math.max(0, a), math.min(line.length, b)), brush);
        if (a < 0) canvas.drawPath(line.extractPath(line.length + a, line.length), brush);
        if (b > line.length) canvas.drawPath(line.extractPath(0, b - line.length), brush);
      case Hover.open:
        final far = [Offset.zero, Offset(size.width, 0), Offset(0, size.height), size.bottomRight(Offset.zero)].map((c) => (c - s._door).distance).reduce(math.max);
        final c = solid ? paper.withValues(alpha: .2) : ink.withValues(alpha: .11);
        if (v > .999) {
          canvas.drawRRect(shape, Paint()..color = c);
          return;
        }
        final r = math.max(1.0, far * 1.35 * v);
        canvas.drawRRect(shape, Paint()..shader = ui.Gradient.radial(s._door, r, [c, c, c.withValues(alpha: 0)], [0, .72, 1]));
      case Hover.lift:
        canvas.drawRRect(shape.shift(Offset(0, 5 * v)), Paint()
          ..color = const Color(0xFF000000).withValues(alpha: .5 * v)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 7 * v));
        if (ground != Ground.none) return;
        canvas.drawRRect(shape, Paint()..color = Color.lerp(paper, ink, .11)!.withValues(alpha: v));
        _Rim(s, ink, corner, ground).paint(canvas, size);
    }
  }

  @override
  bool shouldRepaint(_Mark old) => true;
}

/// Light on the top edge of what has come up.
class _Rim extends CustomPainter {
  _Rim(this.s, this.ink, this.corner, this.ground) : super(repaint: s._v);
  final HoverSpotState s;
  final Color ink;
  final double corner;
  final Ground ground;

  @override
  void paint(Canvas canvas, Size size) {
    final v = s._amount;
    if (v <= 0 || ground == Ground.ink) return;
    if (ground == Ground.own) canvas.drawRRect(_shape(size, corner), Paint()..color = ink.withValues(alpha: .05 * v));
    canvas.drawRRect(_shape(size, corner, -.5), Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..shader = ui.Gradient.linear(Offset.zero, Offset(0, size.height), [ink.withValues(alpha: .42 * v), ink.withValues(alpha: .05 * v)], [0, 1]));
  }

  @override
  bool shouldRepaint(_Rim old) => true;
}

/// Every kind of control the app has, once.
class _Board extends StatelessWidget {
  const _Board();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = t.color('app-ink'), soft = t.color('app-ink-2'), quiet = t.color('app-ink-3'), paper = t.color('app-paper'), raised = t.color('app-paper-2');
    Color tone(double on) => Color.lerp(soft, ink, on)!;
    TextStyle words(double size, Color color, [FontWeight w = FontWeight.w500]) => TextStyle(fontFamily: 'Inter Variable', fontSize: size, height: 1.3, color: color, fontWeight: w, fontVariations: [ui.FontVariation('wght', w.value.toDouble())]);
    Widget tool(String k, LucideIcon icon) => HoverSpot(key: ValueKey(k), builder: (_, on) => SizedBox.square(dimension: 36, child: Center(child: AppIcon(icon, size: 19, color: tone(on)))));
    Widget row(int i, String said, String when) => HoverSpot(key: ValueKey('row-$i'), corner: 12, builder: (_, on) => Padding(
      padding: const EdgeInsets.all(10),
      child: Row(children: [
        Avatar(people: [Person(name: names[i], address: number(i), photo: photo(i))], size: 38, presence: false),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Text(names[i], style: words(14, ink, FontWeight.w600))), Text(when, style: words(12, quiet))]),
          const SizedBox(height: 1),
          Text(said, maxLines: 1, overflow: TextOverflow.ellipsis, style: words(13, tone(on), FontWeight.w400)),
        ])),
      ]),
    ));
    Widget button(String k, String label, Ground g, {LucideIcon? icon}) => HoverSpot(key: ValueKey(k), ground: g, builder: (_, on) {
      final c = g == Ground.ink ? paper : g == Ground.own ? ink : tone(on);
      return Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: g == Ground.none ? null : BoxDecoration(color: g == Ground.ink ? ink : t.color('app-paper-3'), borderRadius: BorderRadius.circular(99)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [if (icon != null) ...[AppIcon(icon, size: 16, color: c, wash: false), const SizedBox(width: 8)], Text(label, style: words(14, c, FontWeight.w600))]),
      );
    });
    Widget choice(String k, String label, LucideIcon icon) => HoverSpot(key: ValueKey(k), corner: 8, builder: (_, on) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(children: [AppIcon(icon, size: 16, color: tone(on)), const SizedBox(width: 10), Text(label, style: words(13.5, tone(on)))]),
    ));
    Widget tile(String k, String name, String kind, Color hue, LucideIcon icon) => Expanded(child: HoverSpot(key: ValueKey(k), corner: 12, ground: Ground.own, builder: (_, on) => Container(
      height: 104,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: raised, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(width: 34, height: 34, decoration: BoxDecoration(color: hue.withValues(alpha: .18), borderRadius: BorderRadius.circular(9)), child: Center(child: AppIcon(icon, size: 18, color: hue, wash: false))),
        const Spacer(),
        Text(name, style: words(13, ink, FontWeight.w600)),
        Text(kind, style: words(11.5, quiet)),
      ]),
    )));
    return ColoredBox(
      color: paper,
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 316, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const SizedBox(width: 10),
              Expanded(child: Text('Messages', style: words(19, ink, FontWeight.w700))),
              Neighbours(child: Row(children: [tool('search', Lucide.search), const SizedBox(width: 4), tool('phone', Lucide.phone), const SizedBox(width: 4), tool('folder', Lucide.folder), const SizedBox(width: 4), tool('pen', Lucide.squarePen)])),
            ]),
            const SizedBox(height: 14),
            Neighbours(child: Column(children: [
              row(0, 'The desktop version is ready.', '1:28 PM'), const SizedBox(height: 2),
              row(1, 'I booked the room for Friday.', '1:19 PM'), const SizedBox(height: 2),
              row(2, 'Can we try a tighter crop?', '1:14 PM'), const SizedBox(height: 2),
              row(4, 'Both sizes are in the launch folder.', '1:01 PM'), const SizedBox(height: 2),
              row(5, 'I added my notes.', '12:54 PM'),
            ])),
          ])),
          const SizedBox(width: 36),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Neighbours(child: Row(children: [
              button('join', 'Join call', Ground.ink, icon: Lucide.phone), const SizedBox(width: 10),
              button('invite', 'Invite', Ground.own), const SizedBox(width: 10),
              button('later', 'Not now', Ground.none),
            ])),
            const SizedBox(height: 26),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 188,
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(color: raised, borderRadius: BorderRadius.circular(13), border: Border.all(color: t.color('app-rule'))),
                child: Neighbours(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  choice('c0', 'Reply', LucideMore.reply), choice('c1', 'Copy text', Lucide.copy), choice('c2', 'Pin to top', Lucide.pin), choice('c3', 'Archive', Lucide.archive),
                ])),
              ),
            ]),
            const SizedBox(height: 26),
            Neighbours(child: Row(children: [
              tile('t0', 'Release plan.pdf', '1.2 MB', const Color(0xFFFF8A5C), Lucide.fileText), const SizedBox(width: 12),
              tile('t1', 'Cover, wide.jpg', '3.2 MB', const Color(0xFFB58CFF), Lucide.image),
            ])),
          ])),
        ]),
      ),
    );
  }
}

void main() {
  late StudioData data;
  setUpAll(() async => data = await filmSet());

  Future<void> concept(Film f, Hover way) async {
    await f.open(size: const Size(760, 440), screen: Stage(child: (_) => _Way(way, child: const _Board())));
    Offset at(String k, [Offset by = Offset.zero]) => f.tester.getCenter(find.byKey(ValueKey(k))) + by;
    f.place(at('search', const Offset(-70, 6)));
    await f.shoot('hover-${way.name}', const Rect.fromLTWH(0, 0, 760, 396), () async {
      Future<void> go(String k, {Offset by = Offset.zero, int ms = 260, int stay = 200}) async {
        await f.moveTo(at(k, by), ms: ms);
        await f.roll(stay);
      }

      await f.roll(160);
      await go('search', ms: 240, stay: 180);
      await go('phone', ms: 180, stay: 140);
      await go('folder', ms: 180, stay: 140);
      await go('pen', ms: 180, stay: 220);
      await go('row-0', by: const Offset(60, 4), ms: 260);
      await go('row-1', by: const Offset(20, 2), stay: 140);
      await go('row-2', by: const Offset(-30, 0), stay: 260);
      await go('later', by: const Offset(6, 4), ms: 460);
      await go('invite', stay: 220);
      await go('join', stay: 320);
      await go('c0', by: const Offset(-20, 0), ms: 300, stay: 140);
      await go('c1', by: const Offset(-10, 0), ms: 180, stay: 120);
      await go('c2', ms: 180, stay: 120);
      await go('c3', by: const Offset(10, 0), ms: 180, stay: 200);
      await go('t0', by: const Offset(0, 10), ms: 300, stay: 260);
      await go('t1', by: const Offset(20, 0), ms: 320, stay: 380);
      await f.moveTo(at('t1', const Offset(40, -98)), ms: 320);
      await f.roll(420);
    });
  }

  film('hover-carry', 'Travel: one ground, carried along', (f) => concept(f, Hover.carry), () => data);
  film('hover-light', 'Light: under the pointer', (f) => concept(f, Hover.light), () => data);
  film('hover-edge', 'Trace: the edge is drawn', (f) => concept(f, Hover.edge), () => data);
  film('hover-open', 'Unfold: opened from where you came in', (f) => concept(f, Hover.open), () => data);
  film('hover-lift', 'Settle: it comes up to meet you', (f) => concept(f, Hover.lift), () => data);
}
