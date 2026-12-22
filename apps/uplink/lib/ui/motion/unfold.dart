import 'package:flutter/widgets.dart';

import 'motion.dart';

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

  @override
  State<Unfold> createState() => _UnfoldState();
}

class _UnfoldState extends State<Unfold> with SingleTickerProviderStateMixin {
  AnimationController? _clock;
  Widget? _held;
  bool _first = true;

  AnimationController get _c => _clock ??= AnimationController(vsync: this, value: widget.child == null ? 0 : 1)
    ..addStatusListener((s) {
      if (s == AnimationStatus.dismissed && mounted) setState(() => _held = null);
    });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_first) {
      if (Pace.still(context) && (_clock?.isAnimating ?? false)) _clock!.value = widget.child == null ? 0 : 1;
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
    final time = Pace.time(context, widget.ms);
    if (time == Duration.zero) {
      _clock?.value = on ? 1 : 0;
      if (!on) _held = null;
      return;
    }
    final c = _c;
    if (from != null) {
      c.value = from;
    } else if (on && !c.isAnimating) {
      c.value = 0;
    } else if (!on && !c.isAnimating) {
      c.value = 1;
    }
    on ? c.animateTo(1, duration: time) : c.animateBack(0, duration: time * Pace.leaving);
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
    final going = widget.child == null;
    final clock = _clock;
    final body = IgnorePointer(ignoring: going, child: ExcludeSemantics(excluding: going, child: ExcludeFocus(excluding: going, child: held)));
    // One tree throughout, so what is inside keeps its state as it opens and closes.
    return AnimatedBuilder(
      animation: clock ?? kAlwaysCompleteAnimation,
      child: body,
      builder: (context, child) {
        final raw = clock?.value ?? 1;
        // Leaving runs the clock back, so its curve is turned round to start gently and go.
        final double p = going ? 1 - Pace.leave.transform(1 - raw) : Pace.arrive.transform(raw);
        final still = raw == 1;
        final away = Offset(widget.from.x, widget.from.y) * widget.rise * (1.0 - p);
        final small = widget.scale + (1 - widget.scale) * p;
        Widget out = Opacity(
          opacity: p,
          child: Transform(
            alignment: widget.from,
            transform: still ? Matrix4.identity() : (Matrix4.translationValues(away.dx, away.dy, 0)..scaleByDouble(small, small, 1, 1)),
            child: child,
          ),
        );
        if (widget.room) {
          final vertical = widget.axis == Axis.vertical;
          out = ClipRect(
            clipBehavior: still ? Clip.none : Clip.hardEdge,
            child: Align(
              // Pinned to the far edge, so it comes out from behind the one it opens from.
              alignment: vertical ? Alignment(-1, -widget.from.y) : Alignment(-widget.from.x, -1),
              heightFactor: vertical ? p : null,
              widthFactor: vertical ? null : p,
              child: out,
            ),
          );
        }
        return out;
      },
    );
  }
}
