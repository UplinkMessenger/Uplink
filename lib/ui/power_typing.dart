import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../app_state.dart';
import '../plugins/power_typing.dart';
import '../plugins/registry.dart';
import 'interaction_motion.dart';

/// One effect per window, below its title bar. Only message fields opt in.
class PowerTypingLayer extends StatefulWidget {
  const PowerTypingLayer({super.key, required this.child});
  final Widget child;

  // The formatter cannot tell a one-character paste from typing. Mark
  // only the paste's async call chain, never other input while it waits.
  static final _paste = Object();
  static T pasting<T>(T Function() paste) => runZoned(paste, zoneValues: {_paste: true});

  static Widget composer(BuildContext context, Widget child) => Actions(
    actions: {if (context.dependOnInheritedWidgetOfExactType<_TypingScope>()?.layer != null) PasteTextIntent: _PasteAction()},
    child: child,
  );

  // EditableText runs formatters on user edits, including IME commits, but
  // skips them when the app loads a draft or clears the composer after send.
  static List<TextInputFormatter>? formatters(BuildContext context, GlobalKey<EditableTextState> field) {
    final layer = context.dependOnInheritedWidgetOfExactType<_TypingScope>()?.layer;
    if (layer == null) return null;
    return [
      TextInputFormatter.withFunction((before, after) {
        if (Zone.current[_paste] != true && _typed(before, after)) layer.queue(field);
        return after;
      }),
    ];
  }

  @override
  State<PowerTypingLayer> createState() => _PowerTypingLayerState();
}

class _PasteAction extends Action<PasteTextIntent> {
  @override
  Object? invoke(PasteTextIntent intent) => PowerTypingLayer.pasting(() => callingAction?.invoke(intent));
}

bool _typed(TextEditingValue before, TextEditingValue after) {
  if (!after.selection.isValid || !after.selection.isCollapsed || !after.composing.isCollapsed) return false;
  final composing = before.composing;
  if (composing.isValid && !composing.isCollapsed) {
    return after.text.length > before.text.length - (composing.end - composing.start);
  }
  final start = before.selection.isValid ? before.selection.start : 0;
  final end = after.selection.end;
  if (end <= start || end > after.text.length) return false;
  final replaced = before.selection.end - before.selection.start;
  return after.text.length - before.text.length + replaced == end - start &&
      after.text.substring(start, end).characters.length == 1;
}

class _TypingScope extends InheritedWidget {
  const _TypingScope(this.layer, {required super.child});
  final _PowerTypingLayerState? layer;

  @override
  bool updateShouldNotify(_TypingScope oldWidget) => oldWidget.layer != layer;
}

const _shakeTime = Duration(milliseconds: 90);

const _life = Duration(milliseconds: 520);
const _rainbow = [
  Color(0xffff5678),
  Color(0xffff9933),
  Color(0xff13c99d),
  Color(0xff27baff),
  Color(0xff8966ff),
  Color(0xfff252cf),
];
typedef _Spark = ({Duration born, Offset origin, Offset velocity, Color color});

class _PowerTypingLayerState extends State<PowerTypingLayer> with SingleTickerProviderStateMixin {
  final _random = math.Random();
  final _surface = GlobalKey();
  final _sparks = <_Spark>[];
  Ticker? _ticker;
  Duration _now = Duration.zero;
  bool _shake = false;
  bool _emit = false;
  Color? _accent;
  FocusNode? _focus;
  GlobalKey<EditableTextState>? _pending;
  Duration? _start;
  Offset _impulse = Offset.zero;
  Offset _offset = Offset.zero;
  double _scale = 1;

  bool get _enabled => _shake || _emit;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppState.maybeOf(context);
    const plugin = PowerTypingPlugin();
    final registry = PluginRegistry.instance;
    final store = app == null ? null : AppStore(app);
    final prefs = store != null && registry.isOn(plugin, store) && UiMotion.of(context) != UiMotion.off
        ? registry.prefsOf(plugin, store)
        : null;
    _shake = prefs?.flag('shake') ?? false;
    _emit = prefs?.flag('sparks') ?? false;
    _accent = prefs?.get('palette') == 'accent' ? context.tokens.color('app-accent') : null;
    if (!_emit) _sparks.clear();
    if (!_shake) {
      _start = null;
      _offset = Offset.zero;
    }
    _scale = switch (prefs?.get('intensity')) {
      'subtle' => .5,
      'extreme' => 2,
      _ => 1,
    };
    if (!_enabled) _clear();
  }

  void queue(GlobalKey<EditableTextState> field) {
    if (!_enabled) return;
    final scheduled = _pending != null;
    _pending = field;
    if (scheduled) return;
    WidgetsBinding.instance.addPostFrameCallback((now) {
      final editor = _pending?.currentState;
      _pending = null;
      if (!mounted || editor == null || !editor.widget.focusNode.hasFocus || editor.widget.readOnly) return;
      if (_focus != editor.widget.focusNode) {
        _clear();
        _focus = editor.widget.focusNode..addListener(_focusChanged);
      }
      // The new line breaks and scroll position are known after layout.
      // Measure inside the moving surface so recoil isn't added twice.
      if (_emit) _burst(editor, now);
      if (_shake && (_start == null || now - _start! >= _shakeTime)) {
        _start = now;
        _impulse = Offset(_random.nextBool() ? 3 : -3, _random.nextBool() ? 2 : -2) * _scale;
      }
      final ticker = _ticker ??= createTicker(_tick);
      if (!ticker.isActive) ticker.start();
    });
  }

  void _burst(EditableTextState editor, Duration now) {
    final selection = editor.widget.controller.selection;
    final surface = _surface.currentContext?.findRenderObject();
    if (!selection.isValid || surface is! RenderBox) return;
    final render = editor.renderEditable;
    final caret = render.getLocalRectForCaret(selection.extent);
    if (!caret.overlaps(Offset.zero & render.size)) return;
    final origin = render.localToGlobal(caret.center, ancestor: surface);
    if (!(Offset.zero & surface.size).contains(origin)) return;
    final count = (9 * _scale).round();
    final discard = _sparks.length + count - 144;
    if (discard > 0) _sparks.removeRange(0, discard);
    for (var i = 0; i < count; i++) {
      final fraction = (i + _random.nextDouble()) / count;
      _sparks.add((
        born: now,
        origin: origin,
        velocity: Offset(190 * fraction - 95, -85 - 90 * _random.nextDouble()),
        color: _accent ?? _rainbow[_random.nextInt(_rainbow.length)],
      ));
    }
  }

  void _tick(Duration _) {
    _now = SchedulerBinding.instance.currentFrameTimeStamp;
    _sparks.removeWhere((spark) => _now - spark.born >= _life);
    final start = _start;
    if (start != null) {
      final progress = (_now - start).inMicroseconds / _shakeTime.inMicroseconds;
      if (progress >= 1) {
        _start = null;
        _offset = Offset.zero;
      } else {
        _offset = _impulse * (math.cos(2 * math.pi * progress) * (1 - progress));
      }
    }
    // A new edit can be waiting for layout in the very frame that settles the previous one.
    if (_start == null && _sparks.isEmpty && _pending == null) _clear();
    setState(() {});
  }

  void _focusChanged() {
    if (!_focus!.hasFocus) setState(_clear);
  }

  void _clear() {
    _pending = null;
    _focus?.removeListener(_focusChanged);
    _focus = null;
    _start = null;
    _offset = Offset.zero;
    _sparks.clear();
    _ticker?.stop();
  }

  @override
  void dispose() {
    _clear();
    _ticker?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _TypingScope(
    _enabled ? this : null,
    // Contain recoil below the title bar and fill exposed edges with the theme background.
    child: ClipRect(
      clipBehavior: _offset == Offset.zero && _sparks.isEmpty ? Clip.none : Clip.hardEdge,
      child: DecoratedBox(
        decoration: BoxDecoration(color: _offset == Offset.zero ? null : context.tokens.color('app-paper')),
        child: Transform.translate(
          offset: _offset,
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              RepaintBoundary(key: _surface, child: widget.child),
              if (_sparks.isNotEmpty)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(key: const ValueKey('typing-sparks'), painter: _SparkPainter(_sparks, _now)),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _SparkPainter extends CustomPainter {
  const _SparkPainter(this.sparks, this.now);
  final List<_Spark> sparks;
  final Duration now;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (final spark in sparks) {
      final age = (now - spark.born).inMicroseconds;
      final t = age / Duration.microsecondsPerSecond;
      final fade = 1 - age / _life.inMicroseconds;
      final center = spark.origin + spark.velocity * t + Offset(0, 300 * t * t);
      final side = 1 + 2 * fade;
      paint.color = spark.color.withValues(alpha: fade);
      final rect = Rect.fromCenter(center: center, width: side, height: side);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(.6)), paint);
    }
  }

  @override
  bool shouldRepaint(_SparkPainter oldDelegate) => oldDelegate.now != now;
}
