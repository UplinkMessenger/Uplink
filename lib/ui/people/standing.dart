/// People standing in a line: their faces, one a little over the next, each where they came. Someone new comes up in
/// their place, and when one leaves the rest close up.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../kit/settings_type.dart' show pageText;
import '../../voice/channels.dart';
import '../../voice/hangout.dart';
import '../calls/hangout_screen.dart' show SpaceFace, SpacePicture;
import '../motion/motion.dart';
import 'person_light.dart';

/// How far apart, and how many fit in [width].
double _step(double face) => face * .72;
int standingIn(double width, double face) => math.max(1, ((width - face) / _step(face)).floor() + 1);
double standingWide(int people, double face) => people == 0 ? 0 : face + _step(face) * (people - 1);

class Standing extends StatefulWidget {
  const Standing({super.key, required this.room, required this.ids, required this.face, required this.ring, this.most = 12, this.lit = 0, this.keyOf, this.away});
  final HangoutRoom room;

  /// Who, in the order they came. Past [most] of them the last place says how many more.
  final List<String> ids;
  final double face;

  /// The ground they stand on, which parts one face from the next.
  final Color ring;
  final int most;

  /// How strongly each lights the ground round them.
  final double lit;

  /// Where someone stands, for whoever has to know; and whether they are still on their way there.
  final Key Function(String id)? keyOf;
  final bool Function(String id)? away;

  @override
  State<Standing> createState() => _StandingState();
}

class _StandingState extends State<Standing> {
  /// Who was here as the line was first drawn: they are simply there.
  late final _first = widget.ids.toSet();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens, face = widget.face, step = _step(face), slide = Pace.time(context, Pace.medium);
    final over = widget.ids.length > widget.most;
    var shown = over ? widget.ids.take(math.max(1, widget.most - 1)).toList() : widget.ids;
    // You always see yourself.
    if (over && widget.ids.contains(widget.room.me) && !shown.contains(widget.room.me)) shown = [...shown.take(shown.length - 1), widget.room.me];
    return SizedBox(
      width: standingWide(shown.length + (over ? 1 : 0), face),
      height: face,
      child: Stack(clipBehavior: Clip.none, children: [
        if (widget.lit > 0)
          for (final (i, id) in shown.indexed)
            AnimatedPositionedDirectional(
              key: ValueKey('light-$id'), duration: slide, curve: Pace.arrive,
              start: step * i - face, top: -8, bottom: -8, width: face * 3,
              child: _Coming(come: !_first.contains(id), grow: false, child: SpacePicture(room: widget.room, id: id, builder: (context, picture) => LitBy(picture: picture, builder: (context, light) {
                final c = light.heard(widget.ring, t.color('app-ink-3'));
                return DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: [c.withValues(alpha: 0), c.withValues(alpha: widget.lit), c.withValues(alpha: 0)])));
              }))),
            ),
        for (final (i, id) in shown.indexed)
          AnimatedPositionedDirectional(
            key: ValueKey(id), duration: slide, curve: Pace.arrive,
            start: step * i, top: 0,
            child: Opacity(
              key: widget.keyOf?.call(id),
              opacity: widget.away?.call(id) ?? false ? 0 : 1,
              child: _Coming(come: !_first.contains(id), child: StandingFace(room: widget.room, id: id, size: face, ring: widget.ring)),
            ),
          ),
        if (over)
          PositionedDirectional(start: step * shown.length, top: 0, child: Container(
            width: face, height: face, alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: t.color('app-paper-3'), border: Border.all(color: widget.ring, width: 1.5)),
            child: Text('+${widget.ids.length - shown.length}', textScaler: TextScaler.noScaling, style: pageText(t, face * .34, weight: 'semibold', color: t.color('app-ink-2'))),
          )),
      ]),
    );
  }
}

/// One of them, with the ground's own colour round them.
class StandingFace extends StatelessWidget {
  const StandingFace({super.key, required this.room, required this.id, required this.size, required this.ring});
  final HangoutRoom room;
  final String id;
  final double size;
  final Color ring;

  @override
  Widget build(BuildContext context) => Container(
    width: size, height: size, padding: const EdgeInsets.all(1.5),
    decoration: BoxDecoration(shape: BoxShape.circle, color: ring),
    child: SpaceFace(room: room, id: id, name: Voice.instance.nameOf(id), size: size - 3),
  );
}

class _Coming extends StatelessWidget {
  const _Coming({required this.come, required this.child, this.grow = true});
  final bool come, grow;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: come ? 0 : 1, end: 1),
    duration: Pace.time(context, Pace.medium),
    curve: Pace.arrive,
    builder: (_, v, child) => Opacity(opacity: v, child: grow ? Transform.scale(scale: .7 + .3 * v, child: child) : child),
    child: child,
  );
}

/// Hands [builder] the colour of each of [ids] on [ground], [plain] for one with no picture to take it from. [most] is
/// how many there can be, and stays as it is: what is built keeps its place, and its motion, as people come.
class LightsOf extends StatelessWidget {
  const LightsOf({super.key, required this.room, required this.ids, required this.most, required this.ground, required this.plain, required this.builder});
  final HangoutRoom room;
  final List<String> ids;
  final int most;
  final Color ground, plain;
  final Widget Function(BuildContext context, List<Color> lights) builder;

  @override
  Widget build(BuildContext context) => _from(context, 0, const []);

  Widget _from(BuildContext context, int i, List<Color> got) => i == most
      ? builder(context, got)
      : SpacePicture(room: room, id: i < ids.length ? ids[i] : '', builder: (context, picture) => LitBy(picture: picture, builder: (context, light) => _from(context, i + 1, [...got, if (i < ids.length) light.heard(ground, plain)])));
}
