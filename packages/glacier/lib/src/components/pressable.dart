import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/rendering.dart' show BoxHitTestEntry, BoxHitTestResult, RenderMouseRegion;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../haptics/haptics.dart';
import '../motion/motion.dart';
import '../tokens/theme.dart';
import 'hover.dart';

/// What a pressable control is doing, for the styles a stylesheet would hang on `:hover`, `:active`,
/// `:focus-visible` and `:disabled`.
class PressState {
  const PressState({this.hovered = false, this.pressed = false, this.focused = false, this.disabled = false});
  final bool hovered;
  final bool pressed;

  /// Focused from the keyboard: `:focus-visible`, not the focus a tap leaves behind.
  final bool focused;
  final bool disabled;
}

/// The one way a kit control is pressed: tap, Enter and Space, hover and focus for its styles, the press-in scale of
/// `@glacier/motion` (`pressTap`), the mark the haptics listener looks for, and a button's semantics. What a pointer over
/// it looks like is [HoverGround], the same everywhere: a builder has nothing of its own for `hovered`. Every ported
/// component that the web kit built on `<button>` builds on this, so they all press alike.
class GlacierPressable extends StatefulWidget {
  const GlacierPressable({
    super.key,
    required this.onPressed,
    required this.builder,
    this.onLongPress,
    this.haptic = HapticKind.light,
    this.pressScale,
    this.semanticLabel,
    this.button = true,
    this.toggled,
    this.selected,
    this.focusNode,
    this.autofocus = false,
    this.canRequestFocus = true,
    this.behavior = HitTestBehavior.opaque,
    this.onHover,
    this.onFocusChange,
    this.excludeSemantics = false,
  });

  /// Null disables the control.
  final VoidCallback? onPressed;

  /// A finger held on it, and a mouse's other button pressed on it: the one thing, a control's menu.
  final VoidCallback? onLongPress;
  final Widget Function(BuildContext context, PressState state) builder;

  /// The feedback a touch gives (`data-haptic`); null is none.
  final HapticKind? haptic;

  /// How far it dips while pressed; null and it does not move.
  final PressScale? pressScale;
  final String? semanticLabel;
  final bool button;

  /// `aria-checked` / `aria-pressed`, where the control has one.
  final bool? toggled;
  final bool? selected;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool canRequestFocus;
  final HitTestBehavior behavior;
  final ValueChanged<bool>? onHover;
  final ValueChanged<bool>? onFocusChange;
  final bool excludeSemantics;

  /// Told of every press of every pressable control, a tap or a long press, as it happens: the app's usage events
  /// (lib/analytics). Given the control's own context, never what it says.
  static void Function(BuildContext context, {required bool long})? onAnyPress;

  /// The control running its primary action, for menus opened indirectly by
  /// that action. Only valid during the synchronous part of the callback.
  static BuildContext? get activating => _activating;
  static BuildContext? _activating;

  @override
  State<GlacierPressable> createState() => _GlacierPressableState();
}

class _GlacierPressableState extends State<GlacierPressable> {
  bool _hovered = false, _pressed = false, _focusVisible = false;

  bool get _disabled => widget.onPressed == null;

  void _activate() {
    if (_disabled) return;
    GlacierPressable.onAnyPress?.call(context, long: false);
    final previous = GlacierPressable._activating;
    GlacierPressable._activating = context;
    try {
      widget.onPressed!();
    } finally {
      GlacierPressable._activating = previous;
    }
  }

  void _set(VoidCallback change) {
    if (mounted) setState(change);
  }

  /// Takes a pointer's coming or going. A disabled control tells its listener only of the going.
  void _hover(bool on) {
    if (on == _hovered) return;
    _set(() => _hovered = on);
    if (!_disabled || !on) widget.onHover?.call(on);
  }

  // On a phone's page a finger held on a button is the browser's long press: it asks for a context menu, and no
  // click follows when the finger lifts (a 0.9 s hold on a note's More button opens nothing, and a held row in the
  // sidebar opens no note). The button looks pressed all the while. A mouse's button held is still a click, and a
  // button with a long press of its own has its own recogniser for it.
  static bool get _touch => defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;
  Timer? _hold;
  bool _held = false;

  /// Starts timing a finger's hold: past the long-press time it is marked held, and its lift is no tap.
  void _watchHold() {
    _endHold();
    if (!_touch || widget.onLongPress != null) return;
    _hold = Timer(kLongPressTimeout, () => _held = true);
  }

  void _endHold() {
    _hold?.cancel();
    _hold = null;
    _held = false;
  }

  @override
  void dispose() {
    _hold?.cancel();
    super.dispose();
  }

  /// A finger held, or a mouse's other button: the control's menu.
  void _longPressed() {
    GlacierPressable.onAnyPress?.call(context, long: true);
    widget.onLongPress?.call();
  }

  /// The gesture's tap: the press, unless the finger was held too long.
  void _tapped() {
    final held = _held;
    _endHold();
    if (!held) _activate();
  }

  @override
  Widget build(BuildContext context) {
    final state = PressState(hovered: _hovered && !_disabled, pressed: _pressed && !_disabled, focused: _focusVisible && !_disabled, disabled: _disabled);
    Widget child = HoverGround(on: state.hovered, child: widget.builder(context, state));
    final dip = widget.pressScale;
    if (dip != null) {
      final tokens = GlacierTheme.of(context);
      child = AnimatedScale(
        scale: state.pressed && !tokens.reducedMotion ? dip.scale : 1,
        duration: tokens.duration('glacier-duration-fast'),
        curve: tokens.curve('glacier-ease-out'),
        child: child,
      );
    }
    child = GestureDetector(
      behavior: widget.behavior,
      // The Semantics below carries the tap, and a second one from here would be a second node; a caller that
      // writes its own semantics (a radio in its group) takes the tap from here instead.
      excludeFromSemantics: !widget.excludeSemantics,
      onTapDown: _disabled
          ? null
          : (_) {
              _watchHold();
              _set(() => _pressed = true);
            },
      onTapUp: _disabled ? null : (_) => _set(() => _pressed = false),
      onTapCancel: _disabled
          ? null
          : () {
              _endHold();
              _set(() => _pressed = false);
            },
      onTap: _disabled ? null : _tapped,
      onLongPress: _disabled || widget.onLongPress == null ? null : _longPressed,
      // A press with a mouse's other button is a finger's long press: what a control brings up when held, it
      // brings up on a right click, so no menu in an app is a phone's only.
      onSecondaryTap: _disabled || widget.onLongPress == null ? null : _longPressed,
      child: child,
    );
    child = HapticTarget(kind: widget.haptic, enabled: !_disabled, child: child);
    child = FocusableActionDetector(
      enabled: !_disabled && widget.canRequestFocus,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      mouseCursor: _disabled ? SystemMouseCursors.basic : SystemMouseCursors.click,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => _activate()),
      },
      onShowFocusHighlight: (on) => _set(() => _focusVisible = on),
      onFocusChange: widget.onFocusChange,
      child: child,
    );
    // `:hover` is a pointer over the element, whatever was last pressed. The detector above only says so in the
    // keyboard-and-mouse highlight mode, which a phone is not in until a key has been pressed: a mouse on a folding
    // phone's desktop mode, or a trackpad on a tablet, lit nothing. A mouse region hears every pointer that hovers
    // (a finger never does), in either mode.
    child = _PressRegion(
      onEnter: _disabled ? null : (_) => _hover(true),
      onExit: (_) => _hover(false),
      child: child,
    );
    if (widget.excludeSemantics) return child;
    return Semantics(
      button: widget.button,
      enabled: !_disabled,
      label: widget.semanticLabel,
      toggled: widget.toggled,
      selected: widget.selected,
      onTap: _disabled ? null : _activate,
      child: child,
    );
  }
}

// A button inside another target (e.g. Join inside a channel row) owns the
// hover until the pointer returns to the row. Keep every gesture detector
// in the path so taps, holds and the surrounding menus work as before.
class _PressRegion extends MouseRegion {
  const _PressRegion({required super.onEnter, required super.onExit, super.cursor, required super.child})
      : super(hitTestBehavior: HitTestBehavior.deferToChild);

  @override
  RenderMouseRegion createRenderObject(BuildContext context) => _RenderPressRegion(onEnter: onEnter, onExit: onExit, cursor: cursor);
}

class _RenderPressRegion extends RenderMouseRegion {
  _RenderPressRegion({super.onEnter, super.onExit, super.cursor}) : super(hitTestBehavior: HitTestBehavior.deferToChild);

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position) || !hitTestChildren(result, position: position)) return false;
    if (onEnter != null && !result.path.any((entry) => entry.target is _RenderPressRegion)) {
      result.add(BoxHitTestEntry(this, position));
    }
    return true;
  }
}

/// Something pressed that is no [GlacierPressable] (a face, a chip with gestures of its own), pointed at as one is: the
/// pressing cursor and [HoverGround]. Inside a pressable row it owns the pointer while that is over it; [whole] is a row
/// that keeps it while the pointer is over a button in it. [writing] is what has the keyboard in a box that is written in:
/// the cursor is that for words, and once they are being written there is no ground.
class HoverTarget extends StatefulWidget {
  const HoverTarget({super.key, this.enabled = true, this.cursor = SystemMouseCursors.click, this.whole = false, this.writing, required this.child});

  /// Whether it can be pressed: where not, a pointer passes over it as over anything else.
  final bool enabled;
  final MouseCursor cursor;
  final bool whole;
  final FocusNode? writing;
  final Widget child;

  @override
  State<HoverTarget> createState() => _HoverTargetState();
}

class _HoverTargetState extends State<HoverTarget> {
  bool _on = false;
  void _set(bool on) {
    if (mounted && on != _on) setState(() => _on = on);
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.enabled, writing = widget.writing;
    final child = writing == null
        ? HoverGround(on: _on && on, child: widget.child)
        : ListenableBuilder(listenable: writing, builder: (_, child) => HoverGround(on: _on && on && !writing.hasFocus, child: child!), child: widget.child);
    final cursor = !on ? MouseCursor.defer : (writing == null ? widget.cursor : SystemMouseCursors.text);
    return widget.whole
        ? MouseRegion(cursor: cursor, onEnter: (_) => _set(true), onExit: (_) => _set(false), child: child)
        : _PressRegion(cursor: cursor, onEnter: on ? (_) => _set(true) : null, onExit: (_) => _set(false), child: child);
  }
}

/// `outline: 2px solid var(--glacier-focus-ring); outline-offset: 2px` on `:focus-visible`: a ring drawn outside the
/// child's own box, which takes no room in the layout.
class GlacierFocusRing extends StatefulWidget {
  const GlacierFocusRing({super.key, required this.visible, this.radius, this.offset = 2, this.width = 2, this.color, required this.child});

  final bool visible;

  /// The child's own corner radius; the ring's is this plus [offset]. Null is the full pill.
  final double? radius;
  final double offset;
  final double width;

  /// The ring's colour; the focus-ring token unless a rule asks for another (`outline-color: currentColor`).
  final Color? color;
  final Widget child;

  @override
  State<GlacierFocusRing> createState() => _GlacierFocusRingState();
}

class _GlacierFocusRingState extends State<GlacierFocusRing> {
  // The ring is a painter put round the child only while it shows; the key carries the child's state across.
  final GlobalKey _child = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final child = KeyedSubtree(key: _child, child: widget.child);
    if (!widget.visible) return child;
    final color = widget.color ?? GlacierTheme.of(context).color('glacier-focus-ring');
    return CustomPaint(foregroundPainter: _RingPainter(color, widget.radius, widget.offset, widget.width), child: child);
  }
}

/// Strokes the ring [offset] outside the child's box, its corners rounded to match.
class _RingPainter extends CustomPainter {
  _RingPainter(this.color, this.radius, this.offset, this.width);
  final Color color;
  final double? radius;
  final double offset, width;

  @override
  void paint(Canvas canvas, Size size) {
    final grow = offset + width / 2;
    final rect = (Offset.zero & size).inflate(grow);
    final r = radius == null ? rect.shortestSide / 2 : radius! + grow;
    canvas.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(r)), Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = color);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.color != color || old.radius != radius || old.offset != offset || old.width != width;
}
