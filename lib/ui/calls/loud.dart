/// Words said louder. Send held down makes them grow, from as they were written to large and heavy, for as long as it
/// is held; let go, they are sent as loud as they got, and stand that large in the chat on both sides.
///
/// They go as an iPhone's Loud and Slam do ("(sent with Loud effect)", lib/chat/effects.dart), which every Uplink since the
/// first reads: one from before this plays the effect and draws the words as it draws any.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../chat/effects.dart' show BubbleEffect;
import '../../kit/settings_type.dart' show bigText;
import '../../l10n/words.dart';
import '../motion/motion.dart';

/// How loud each is, of 1; nothing for the ones that are not about loudness.
double loudness(BubbleEffect? e) => switch (e) { BubbleEffect.slam => 1, BubbleEffect.loud => .5, _ => 0 };

/// What is sent for words held to [v]. A press held a moment too long is still only a press.
BubbleEffect? loudAs(double v) => v < .2 ? null : v < .75 ? BubbleEffect.loud : BubbleEffect.slam;

String loudWords(String words, BubbleEffect? e) => switch (e) {
  BubbleEffect.loud => '$words (sent with Loud effect)',
  BubbleEffect.slam => '$words (sent with Slam effect)',
  _ => words,
};

/// How many times larger than written [words] are at [v]: a few of them a great deal, a paragraph hardly at all.
double loudScale(String words, double v) => 1 + 1.9 * v / (1 + math.max(0, words.length - 18) / 28);

/// [words] at [v], [px] being their ordinary size. Over a page as in a bubble.
TextStyle loudStyle(Tokens t, String words, double v, double px, Color ink) => bigText(t, px * loudScale(words, v), 400 + 460 * v, ink, height: 1.35 - .27 * v);

/// Send, which can be held. [later] is what holding it does where this is not (Send later), and is kept: while it is
/// held its mark stands over Send, to slide onto. Slid away from both and let go, nothing is sent.
class LoudSend extends StatefulWidget {
  const LoudSend({super.key, required this.words, required this.onSend, this.later, required this.child});
  final String Function() words;
  final ValueChanged<BubbleEffect?> onSend;
  final VoidCallback? later;
  final Widget child;

  /// How long it is held before it starts, and from there until it can get no louder.
  static const wait = Duration(milliseconds: 260), grow = Duration(milliseconds: 1400);

  @override
  State<LoudSend> createState() => _LoudSendState();
}

enum _Over { send, later, away }

class _LoudSendState extends State<LoudSend> with SingleTickerProviderStateMixin {
  // It measures how long Send is held, so Reduce motion, which hurries a clock, leaves this one be.
  late final _hold = AnimationController(vsync: this, duration: LoudSend.grow, animationBehavior: AnimationBehavior.preserve)..addListener(_step);
  final _over = ValueNotifier(_Over.send);
  final _page = OverlayPortalController();
  BubbleEffect? _at;

  /// Where the words come up, in the page's own points: over the composer; and where Send is.
  double _foot = 0;
  Rect _send = Rect.zero;

  static const _mark = 40.0, _reach = 84.0;
  Rect get _later => Rect.fromCenter(center: _send.topCenter - const Offset(0, _mark / 2 + 18), width: _mark, height: _mark);

  @override
  void dispose() {
    _hold.dispose();
    _over.dispose();
    super.dispose();
  }

  void _step() {
    final at = loudAs(_hold.value);
    if (at == _at) return;
    _at = at;
    if (at != null) unawaited(HapticFeedback.selectionClick());
  }

  void _start(LongPressStartDetails d) {
    final box = context.findRenderObject(), page = Overlay.of(context).context.findRenderObject();
    if (box is! RenderBox || page is! RenderBox || !box.hasSize) return;
    _send = box.localToGlobal(Offset.zero, ancestor: page) & box.size;
    // The composer stands on the page's foot, as tall as what is written in it.
    var top = _send.top;
    context.visitAncestorElements((e) {
      if (e.widget is! LoudGround) return true;
      if (e.findRenderObject() case final RenderBox ground when ground.hasSize) top = ground.localToGlobal(Offset.zero, ancestor: page).dy;
      return false;
    });
    _foot = page.size.height - top;
    _over.value = _Over.send;
    _at = null;
    _page.show();
    unawaited(HapticFeedback.lightImpact());
    _hold.forward(from: 0);
  }

  void _move(LongPressMoveUpdateDetails d) {
    final page = Overlay.of(context).context.findRenderObject();
    if (page is! RenderBox) return;
    final at = page.globalToLocal(d.globalPosition);
    final over = widget.later != null && _later.inflate(12).contains(at) ? _Over.later : (at - _send.center).distance < _reach ? _Over.send : _Over.away;
    if (over == _over.value) return;
    if (over == _Over.later) unawaited(HapticFeedback.selectionClick());
    _over.value = over;
  }

  void _end({required bool sent}) {
    if (!_page.isShowing) return;
    final over = _over.value, loud = loudAs(_hold.value);
    _hold.stop();
    _page.hide();
    if (!sent || over == _Over.away) return;
    over == _Over.later ? widget.later?.call() : widget.onSend(loud);
  }

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _page,
    overlayChildBuilder: _above,
    child: Semantics(
      onLongPress: widget.later,
      child: RawGestureDetector(
        key: const ValueKey('composer-send-hold'),
        excludeFromSemantics: true,
        gestures: {
          LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(duration: LoudSend.wait),
            (r) => r
              ..onLongPressStart = _start
              ..onLongPressMoveUpdate = _move
              ..onLongPressEnd = ((_) => _end(sent: true))
              ..onLongPressCancel = () => _end(sent: false),
          ),
        },
        child: widget.child,
      ),
    ),
  );

  Widget _above(BuildContext context) {
    final t = context.tokens, ground = t.color('app-paper'), ink = t.color('app-ink'), words = widget.words(), still = Pace.still(context);
    return IgnorePointer(
      child: Stack(children: [
        Positioned(left: 0, right: 0, top: 0, bottom: _foot, child: ClipRect(child: Align(
          alignment: Alignment.bottomCenter,
          child: AnimatedBuilder(
            animation: Listenable.merge([_hold, _over]),
            builder: (context, _) {
              // Where nothing is to move it goes by its three steps.
              final v = still ? loudness(loudAs(_hold.value)) : Curves.easeOutSine.transform(_hold.value);
              return Opacity(
                opacity: still ? 1 : (_hold.value / .08).clamp(0, 1),
                child: DecoratedBox(
                  decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [ground, ground.withValues(alpha: .95), ground.withValues(alpha: 0)], stops: const [0, .62, 1])),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(24, 110, 68, 18),
                    child: Align(
                      alignment: AlignmentDirectional.bottomEnd,
                      heightFactor: 1,
                      child: AnimatedOpacity(
                        opacity: _over.value == _Over.send ? 1 : .28,
                        duration: Pace.time(context, Pace.touch),
                        child: Text(words, key: const ValueKey('loud-words'), textAlign: TextAlign.end, maxLines: 8, overflow: TextOverflow.fade, style: loudStyle(t, words, v, 15, ink)),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ))),
        if (widget.later != null)
          Positioned.fromRect(rect: _later, child: ValueListenableBuilder(
            valueListenable: _over,
            builder: (context, over, _) => ToneBox(
              on: over == _Over.later,
              child: AppIcon(Lucide.clock, size: 17, color: over == _Over.later ? ground : ink, wash: false, semanticLabel: 'Send later'.t),
            ),
          )),
      ]),
    );
  }
}

/// The round mark to slide onto: filled while it is the one that will be done.
class ToneBox extends StatelessWidget {
  const ToneBox({super.key, required this.on, required this.child});
  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return AnimatedContainer(
      duration: Pace.time(context, Pace.touch),
      alignment: Alignment.center,
      decoration: BoxDecoration(shape: BoxShape.circle, color: on ? t.color('app-ink') : t.color('app-paper-2'), border: Border.all(color: t.color('app-rule'))),
      child: child,
    );
  }
}

/// Round a composer, for [LoudSend] to know how tall it stands.
class LoudGround extends StatelessWidget {
  const LoudGround({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
