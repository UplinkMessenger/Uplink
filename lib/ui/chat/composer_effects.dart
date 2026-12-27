import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../plugins/pack/pack.dart';
import '../../plugins/registry.dart';
import '../look/interaction_motion.dart';

/// One effect per window, below its title bar. Only message fields opt in.
class ComposerEffects extends StatelessWidget {
  const ComposerEffects({super.key, required this.child}) : preview = null;
  const ComposerEffects.preview({super.key, required PluginPack pack, required this.child}) : preview = pack;

  final PluginPack? preview;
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
  Widget build(BuildContext context) {
    final registry = PluginRegistry.instance;
    final app = AppState.maybeOf(context);
    return ListenableBuilder(
      listenable: registry,
      builder: (context, _) {
        final store = app == null ? null : AppStore(app);
        final active = <EffectOperation, _Effect>{};
        if (UiMotion.of(context) != UiMotion.off && !MediaQuery.disableAnimationsOf(context)) {
          // A preview runs inside a clipped sample field with default settings.
          if (preview case final pack?) {
            _resolve(context, pack, null, null, active);
          } else if (store != null) {
            for (final p in registry.plugins.whereType<PackPlugin>()) {
              if (p.pack.effects == null || p.paused || !registry.isOn(p, store)) continue;
              _resolve(context, p.pack, p, registry.prefsOf(p, store).get, active);
            }
          }
        }
        return _Surface(particles: active[EffectOperation.particles], shake: active[EffectOperation.shake], store: store, child: child);
      },
    );
  }
}

typedef _Effect = ({PackPlugin? owner, TypingEffect spec, double scale, Color? color});

// At most one active plan per operation, in registry order. Effects never
// multiply the maximum displacement or frame work by the number installed.
void _resolve(
  BuildContext context,
  PluginPack pack,
  PackPlugin? owner,
  String? Function(String)? read,
  Map<EffectOperation, _Effect> active,
) {
  final plan = pack.effects!;
  String? value(String? key) {
    if (key == null) return null;
    final setting = pack.settings.firstWhere((s) => s.key == key);
    return read?.call(key) ?? setting.choice ?? (setting.fallback ? 'on' : 'off');
  }

  final chosen = core.chatEditorEffects(
    [for (final op in active.keys) op.index],
    [for (final e in plan.effects) (operation: e.operation.index, enabled: value(e.enabledBy), key: e.enabledBy != null)],
  );
  for (final i in chosen) {
    final e = plan.effects[i];
    active[e.operation] = (
      owner: owner,
      spec: e,
      scale: switch (value(e.intensity)) {
        'subtle' => .5,
        'extreme' => 2.0,
        _ => 1.0,
      },
      color: plan.accent && value(e.palette) == 'accent' ? context.tokens.color('app-accent') : null,
    );
  }
}

class _Surface extends StatefulWidget {
  const _Surface({required this.child, this.particles, this.shake, this.store});
  final Widget child;
  final _Effect? particles, shake;
  final PluginStore? store;

  @override
  State<_Surface> createState() => _SurfaceState();
}

class _PasteAction extends Action<PasteTextIntent> {
  @override
  Object? invoke(PasteTextIntent intent) => ComposerEffects.pasting(() => callingAction?.invoke(intent));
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
  return after.text.length - before.text.length + replaced == end - start && after.text.substring(start, end).characters.length == 1;
}

class _TypingScope extends InheritedWidget {
  const _TypingScope(this.layer, {required super.child});
  final _SurfaceState? layer;

  @override
  bool updateShouldNotify(_TypingScope oldWidget) => oldWidget.layer != layer;
}

const _rainbow = [Color(0xffff5678), Color(0xffff9933), Color(0xff13c99d), Color(0xff27baff), Color(0xff8966ff), Color(0xfff252cf)];
typedef _Spark = ({Duration born, Duration life, int gravity, Offset origin, Offset velocity, Color color});

class _SurfaceState extends State<_Surface> with SingleTickerProviderStateMixin {
  final _random = math.Random();
  final _surface = GlobalKey();
  final _sparks = <_Spark>[];
  Ticker? _ticker;
  Duration _now = Duration.zero;
  Duration _shakeTime = Duration.zero;
  FocusNode? _focus;
  GlobalKey<EditableTextState>? _pending;
  Duration? _start;
  Offset _impulse = Offset.zero;
  Offset _offset = Offset.zero;
  bool get _enabled => widget.shake != null || widget.particles != null;
  bool Function()? _authorized;

  @override
  void didUpdateWidget(_Surface old) {
    super.didUpdateWidget(old);
    if (old.shake != widget.shake || old.particles != widget.particles) _clear();
  }

  bool Function() _guard() {
    final checks = [
      for (final effect in [widget.shake, widget.particles])
        if (effect?.owner case final owner?) PluginRegistry.instance.authorize(owner, widget.store!),
    ];
    return () => checks.every((check) => check()) && widget.shake?.owner?.paused != true && widget.particles?.owner?.paused != true;
  }

  void queue(GlobalKey<EditableTextState> field) {
    if (!_enabled) return;
    final scheduled = _pending != null;
    _pending = field;
    if (scheduled) return;
    final allowed = _guard();
    WidgetsBinding.instance.addPostFrameCallback((now) {
      final editor = _pending?.currentState;
      _pending = null;
      if (!mounted ||
          editor == null ||
          !allowed() ||
          ModalRoute.of(editor.context)?.isCurrent == false ||
          !editor.widget.focusNode.hasFocus ||
          editor.widget.readOnly) {
        return;
      }
      if (_focus != editor.widget.focusNode) {
        _clear();
        _focus = editor.widget.focusNode..addListener(_focusChanged);
      }
      // The new line breaks and scroll position are known after layout.
      // Measure inside the moving surface so recoil isn't added twice.
      _authorized = allowed;
      if (widget.particles case final effect?) _burst(editor, now, effect);
      if (widget.shake case final effect? when _start == null || now - _start! >= _shakeTime) {
        _shakeTime = Duration(milliseconds: effect.spec.durationMs);
        _start = now;
        double impulse(int v) => (_random.nextBool() ? v : -v) * effect.scale;
        _impulse = Offset(impulse(effect.spec.amplitudeX), impulse(effect.spec.amplitudeY));
      }
      final ticker = _ticker ??= createTicker(_tick);
      if (!ticker.isActive) ticker.start();
    });
  }

  void _burst(EditableTextState editor, Duration now, _Effect effect) {
    final selection = editor.widget.controller.selection;
    final surface = _surface.currentContext?.findRenderObject();
    if (!selection.isValid || surface is! RenderBox) return;
    final render = editor.renderEditable;
    final caret = render.getLocalRectForCaret(selection.extent);
    if (!caret.overlaps(Offset.zero & render.size)) return;
    final origin = render.localToGlobal(caret.center, ancestor: surface);
    if (!(Offset.zero & surface.size).contains(origin)) return;
    final count = (effect.spec.count * effect.scale).round();
    final discard = _sparks.length + count - 144;
    if (discard > 0) _sparks.removeRange(0, discard);
    for (var i = 0; i < count; i++) {
      final fraction = (i + _random.nextDouble()) / count;
      _sparks.add((
        born: now,
        life: Duration(milliseconds: effect.spec.durationMs),
        gravity: effect.spec.gravity,
        origin: origin,
        velocity: Offset(190 * fraction - 95, -85 - 90 * _random.nextDouble()),
        color: effect.color ?? _rainbow[_random.nextInt(_rainbow.length)],
      ));
    }
  }

  void _tick(Duration _) {
    if (_authorized?.call() != true) return setState(_clear);
    _now = SchedulerBinding.instance.currentFrameTimeStamp;
    _sparks.removeWhere((spark) => _now - spark.born >= spark.life);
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
    _authorized = null;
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
          transformHitTests: false,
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
      final fade = 1 - age / spark.life.inMicroseconds;
      final center = spark.origin + spark.velocity * t + Offset(0, spark.gravity * .5 * t * t);
      final side = 1 + 2 * fade;
      paint.color = spark.color.withValues(alpha: fade);
      final rect = Rect.fromCenter(center: center, width: side, height: side);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(.6)), paint);
    }
  }

  @override
  bool shouldRepaint(_SparkPainter oldDelegate) => oldDelegate.now != now;
}
