import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/settings_type.dart';
import '../../kit/semantic_colors.dart';
import '../../voice/channels.dart';
import '../../voice/voice.dart';
import '../motion/motion.dart';

/// Inside the tile's normal tap target. A tap and a secondary click still
/// open its menu. Only the primary pointer that reserved the mic can send.
class WhisperTarget extends StatefulWidget {
  const WhisperTarget({super.key, required this.whispers, required this.id, required this.name, required this.child});
  final Whispers whispers;
  final String id, name;
  final Widget child;

  @override
  State<WhisperTarget> createState() => _WhisperTargetState();
}

class _WhisperTargetState extends State<WhisperTarget> {
  int? _pointer, _token;

  void _down(PointerDownEvent event) {
    if (event.buttons != kPrimaryButton) return;
    if (_pointer != null) {
      if (_token != null) widget.whispers.cancel(_token!);
      return;
    }
    _pointer = event.pointer;
    _token = widget.whispers.press(widget.id);
  }

  void _finish(PointerEvent event) {
    if (event.pointer != _pointer) return;
    final token = _token;
    _pointer = _token = null;
    if (token != null) {
      if (event is PointerCancelEvent) {
        widget.whispers.cancel(token);
      } else {
        widget.whispers.release(token);
      }
    }
  }

  void _detach(WhisperTarget owner) {
    final token = _token;
    _token = _pointer = null;
    // An avatar can go away during build (layout change, departure).
    // Run before the next timer tick, outside the locked widget tree.
    if (token != null) scheduleMicrotask(() => owner.whispers.cancel(token));
  }

  @override
  void didUpdateWidget(WhisperTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id || oldWidget.whispers != widget.whispers) _detach(oldWidget);
  }

  @override
  void dispose() {
    _detach(widget);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    hint: 'Hold to whisper to ${widget.name}',
    customSemanticsActions: {CustomSemanticsAction(label: 'Start or stop whispering to ${widget.name}'): () => widget.whispers.toggle(widget.id)},
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _down,
      onPointerUp: _finish,
      onPointerCancel: _finish,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onLongPressStart: (_) {
          final token = _token;
          if (token == null) return;
          widget.whispers.hold(token);
        },
        child: widget.child,
      ),
    ),
  );
}

/// Above the navigator, including the person sheet, so an accessible
/// toggle always has a visible stop control even after leaving that page.
class WhisperLayer extends StatelessWidget {
  const WhisperLayer({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      child,
      PositionedDirectional(
        top: (MediaQuery.maybeViewPaddingOf(context)?.top ?? 0) + 10,
        start: 12,
        end: 12,
        child: ListenableBuilder(
          listenable: Voice.instance,
          builder: (context, _) {
            final session = Voice.instance.session;
            return session == null ? const SizedBox.shrink() : WhisperCue(session: session);
          },
        ),
      ),
    ],
  );
}

class WhisperCue extends StatelessWidget {
  const WhisperCue({super.key, required this.session});
  final VoiceSession session;

  String _name(String id) {
    final name = session.members[id]?.name;
    return name == null || name.isEmpty ? Voice.instance.nameOf(id) : name;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.whispers,
    builder: (context, _) {
      final w = session.whispers;
      if (!w.blocked && !w.returned) return const Unfold(room: false, from: Alignment.topCenter, rise: 14, child: null);
      final t = context.tokens;
      final peer = w.target;
      final from = w.listening;
      final off = session.roomMicOff;
      final label = w.interrupted
          ? 'Whisper stopped · Room mic off'
          : w.failed
          ? 'Whisper unavailable · Room mic off'
          : peer != null
          ? w.talking
                ? 'Mic to ${_name(peer)} only'
                : 'Room mic off · Connecting to ${_name(peer)}'
          : from != null
          ? '${_name(from)} is whispering · Room mic off'
          : off
          ? 'Mic off'
          : 'Mic to room';
      final detail = w.failed && (session.muted || session.locked || session.deafened)
          ? 'Your microphone is muted'
          : w.talking && !w.handsFree
          ? 'Release to stop'
          : from != null && peer == null
          ? 'Hold their avatar to reply'
          : null;
      final action = w.interrupted
          ? 'Return'
          : w.handsFree
          ? 'Stop'
          : null;
      final ink = t.color('app-ink');
      return Unfold(room: false, from: Alignment.topCenter, rise: 14, onInsert: true, child: Align(
        heightFactor: 1,
        alignment: Alignment.topCenter,
        child: Semantics(
          liveRegion: true,
          container: true,
          // The edge closes round it in green once the microphone goes to them alone.
          child: TraceBorder(state: w.talking ? Trace.done : peer != null && !w.failed && !w.interrupted ? Trace.busy : Trace.none, color: t.online, radius: t.radius('xl'), child: AnimatedContainer(
            duration: Pace.time(context, Pace.small),
            constraints: const BoxConstraints(maxWidth: 420),
            padding: const EdgeInsetsDirectional.fromSTEB(14, 9, 14, 9),
            decoration: BoxDecoration(
              color: t.color('app-paper-2'),
              border: Border.all(color: w.talking ? t.online : t.color('app-rule')),
              borderRadius: BorderRadius.circular(t.radius('xl')),
              boxShadow: const [BoxShadow(color: Color(0x42000000), blurRadius: 12, offset: Offset(0, 3))],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(
                  w.talking
                      ? Lucide.lock
                      : off
                      ? LucideMore.micOff
                      : Lucide.mic,
                  size: 19,
                  color: w.talking ? t.online : ink,
                  wash: false,
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink),
                      ),
                      if (detail != null) Text(detail, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
                    ],
                  ),
                ),
                if (action != null) ...[
                  const SizedBox(width: 12),
                  GlacierPressable(
                    semanticLabel: action == 'Stop' ? 'Stop whispering' : 'Return to room mic',
                    onPressed: w.resumeRoom,
                    builder: (context, state) => Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(t.radius('full'))),
                      child: Text(
                        action,
                        style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-paper')),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          )),
        ),
      ));
    },
  );
}
