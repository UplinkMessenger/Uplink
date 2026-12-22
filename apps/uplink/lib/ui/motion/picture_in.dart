import 'package:flutter/widgets.dart';

import 'motion.dart';

/// A picture that was waited for comes up out of the shape that kept its place. One that was there at once, from
/// memory, is simply there: a list scrolled back is not lit up again.
///
/// Give it to an image's frameBuilder: [here] once there is a frame, [sync] where it was no wait.
class PictureIn extends StatefulWidget {
  const PictureIn({super.key, required this.here, required this.sync, required this.waiting, required this.child, this.under, this.radius = 0});
  final bool here, sync;
  final Widget waiting, child;

  /// The colour of the shape it comes out of, which goes as the picture comes.
  final Color? under;
  final double radius;

  @override
  State<PictureIn> createState() => _PictureInState();
}

class _PictureInState extends State<PictureIn> with SingleTickerProviderStateMixin {
  AnimationController? _clock;

  @override
  void didUpdateWidget(PictureIn old) {
    super.didUpdateWidget(old);
    if (!widget.here || old.here || widget.sync) return;
    final time = Pace.time(context, Pace.medium);
    if (time > Duration.zero) (_clock ??= AnimationController(vsync: this)).land(time, from: 0, at: 1);
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }

  static double _light(double t) => Curves.easeOut.transform(t);

  @override
  Widget build(BuildContext context) {
    if (!widget.here) return widget.waiting;
    final clock = _clock, under = widget.under;
    return ApartPaint(
      clock: clock,
      painter: clock == null || under == null ? null : _Going(clock, under, widget.radius),
      child: Posed(clock: clock, way: (t) => Pose(light: _light(t)), child: widget.child),
    );
  }
}

class _Going extends CustomPainter {
  _Going(this.clock, this.color, this.radius) : super(repaint: clock);
  final Animation<double> clock;
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final left = 1 - _PictureInState._light(clock.value);
    if (left <= 0) return;
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)), Paint()..color = color.withValues(alpha: color.a * left));
  }

  @override
  bool shouldRepaint(_Going old) => old.clock != clock || old.color != color || old.radius != radius;
}
