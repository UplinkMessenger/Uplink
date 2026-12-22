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
