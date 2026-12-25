/// A friend has this chat open too: a little of each one's light falls on it, theirs from the side their messages stand
/// on and yours, lower, from yours, and theirs is a shade nearer while they write. It comes too
/// slowly to be seen arriving, lies still once it is there, and is under everything.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../chat/here.dart';
import '../../chat/typing.dart';
import '../../me/me.dart';
import '../../sms.dart' show Person;
import '../motion/motion.dart';
import '../people/person_light.dart';

class BothHere extends StatelessWidget {
  const BothHere({super.key, required this.chat, required this.person});
  final String chat;
  final Person person;

  /// How long it takes to come, to go, and to answer their writing. Longer than anything else in the app moves
  /// (docs/app/motion.md): it is a change of light in the room, not something that happens.
  static const comes = 1800, goes = 900, writes = 1200;

  @override
  Widget build(BuildContext context) {
    final app = AppState.of(context);
    return IgnorePointer(child: ListenableBuilder(
      listenable: Listenable.merge([Here.open, Typing.instance, Me.instance]),
      builder: (context, _) {
        final here = Here.shared(app) && Here.open.inChat(chat).isNotEmpty;
        final writing = here && Typing.instance.inChat(chat).isNotEmpty;
        return TweenAnimationBuilder<double>(
          tween: Tween(end: here ? 1 : 0),
          duration: Pace.time(context, here ? comes : goes),
          curve: Curves.easeInOutSine,
          builder: (context, here, _) => here == 0 ? const SizedBox.shrink() : TweenAnimationBuilder<double>(
            tween: Tween(end: writing ? 1 : 0),
            duration: Pace.time(context, writes),
            curve: Curves.easeInOutSine,
            builder: (context, writing, _) => LitByPerson(person: person, builder: (context, them) => LitByPerson(builder: (context, me) => RepaintBoundary(
              child: CustomPaint(
                key: const ValueKey('both-here'),
                painter: BothHereLight(them, me, here, writing, ground: context.tokens.color('app-paper'), mirrored: Directionality.of(context) == TextDirection.rtl),
                child: const SizedBox.expand(),
              ),
            ))),
          ),
        );
      },
    ));
  }
}

class BothHereLight extends CustomPainter {
  const BothHereLight(this.them, this.me, this.here, this.writing, {required this.ground, required this.mirrored});
  final PersonLight them, me;
  final double here, writing;
  final Color ground;
  final bool mirrored;

  @override
  void paint(Canvas canvas, Size size) {
    final dark = ground.computeLuminance() < .35;
    canvas.clipRect(Offset.zero & size);
    // Each is out before the page's head and foot, so neither is cut off by them.
    void light(PersonLight who, bool start, double y, double strength, double near) {
      final wide = math.min(size.width * .85, size.longestSide * .5) * near, tall = math.min(y, size.height - y), color = who.on(ground);
      if (tall <= 0) return;
      canvas.save();
      canvas.translate(start != mirrored ? 0 : size.width, y);
      canvas.scale(1, tall / wide);
      canvas.drawCircle(Offset.zero, wide, Paint()
        ..blendMode = dark ? BlendMode.plus : BlendMode.srcOver
        ..shader = ui.Gradient.radial(Offset.zero, wide, [for (final a in const [1.0, .62, .24, .06, 0.0]) color.withValues(alpha: strength * here * a)], const [0, .25, .5, .75, 1]));
      canvas.restore();
    }

    light(them, true, size.height * .38, .12 + .05 * writing, .92 + .08 * writing);
    light(me, false, size.height * .64, .08, .8);
  }

  @override
  bool shouldRepaint(BothHereLight old) => old.here != here || old.writing != writing || old.them != them || old.me != me || old.ground != ground || old.mirrored != mirrored;
}
