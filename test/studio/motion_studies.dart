// The list of animations Uplink Studio can replay, each with its scene, name and what to look for. One entry per
// ControlEffect in lib/ui/look/interaction_motion.dart; test/studio/motion_preview_test.dart checks none is missing.
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:ghost_messaging/ui/look/interaction_motion.dart';

typedef Target = ControlEffect;

class Study {
  const Study(this.number, this.target, this.scene, this.title, this.hint, this.icon, {this.limit = 1});
  final Target target;
  final String scene, title, hint;
  final int number, limit;
  int get ms => target.ms;
  final IconData icon;
  int get duration => ms + (limit - 1) * stagger;
}

const stagger = ControlEffect.stagger;
const studies = [
  Study(
    1,
    Target.metrics,
    'TL;DR',
    'Daily sweep',
    'Watch the three rings draw in. Select a source to replay its ring.',
    Icons.donut_large,
    limit: 3,
  ),
  Study(
    2,
    Target.deck,
    'TL;DR',
    'Card handoff',
    'Pick another conversation and watch the top card settle onto the stack.',
    Icons.layers_outlined,
  ),
  Study(
    4,
    Target.markRead,
    'TL;DR',
    'Read receipt',
    'Watch the blue checks draw across the read threads on the right.',
    Icons.done_all,
    limit: 2,
  ),
  Study(6, Target.search, 'Messages', 'Search focus', 'Move over Search messages. The lens tilts into focus.', Icons.search),
  Study(
    7,
    Target.network,
    'Messages',
    'Inbox switch',
    'Choose a network below Search. The highlight slides between the icons.',
    Icons.swap_horiz_rounded,
  ),
  Study(
    8,
    Target.unread,
    'Messages',
    'Unread arrival',
    'Watch the unread dots beside the conversation timestamps.',
    Icons.fiber_manual_record_outlined,
    limit: 3,
  ),
  Study(
    9,
    Target.suggestions,
    'Messages',
    'Quick replies',
    'Watch the suggested replies above the composer rise in sequence.',
    Icons.quickreply_outlined,
    limit: 3,
  ),
  Study(
    10,
    Target.attachment,
    'Messages',
    'Attachment turn',
    'Press the plus at the left of the composer. The text stays still.',
    Icons.add_circle_outline,
  ),
  Study(13, Target.circle, 'Circle roster', 'Room selection', 'Switch rooms and watch the selected icon next to its name.', Icons.tag),
  Study(
    15,
    Target.identity,
    'New circle',
    'Circle identity',
    'Pick a colour or symbol and watch the large circle icon respond.',
    Icons.palette_outlined,
  ),
  Study(
    17,
    Target.pins,
    'Pins beside chat',
    'Pins settle',
    'Watch the pinned messages land in the right panel.',
    Icons.push_pin_outlined,
    limit: 3,
  ),
  Study(
    18,
    Target.microphone,
    'Voice call',
    'Mic toggle',
    'Mute and unmute. Watch the mic symbol turn and spring back.',
    Icons.mic_none_rounded,
  ),
  Study(
    19,
    Target.callTools,
    'Voice call',
    'Call controls',
    'Try Video, Deafen or Chat. The selected glyph dips and returns.',
    Icons.videocam_outlined,
    limit: 3,
  ),
  Study(
    20,
    Target.speaker,
    'Voice call',
    'Speaker focus',
    'Watch the active speaker’s portrait ease forward inside its frame.',
    Icons.graphic_eq,
  ),
  Study(
    21,
    Target.fileMode,
    'Files & folders',
    'View selector',
    'Switch file views. The icon settles into the selected segment.',
    Icons.view_column_outlined,
  ),
  Study(26, Target.note, 'Notes', 'History rewind', 'Watch the history clock above the note turn back and settle.', Icons.history),
  Study(
    27,
    Target.contact,
    'People',
    'Contact focus',
    'Move over a person in the contact list to lift their portrait.',
    Icons.contacts_outlined,
    limit: 3,
  ),
  Study(
    29,
    Target.wallet,
    'Wallet',
    'Asset pair',
    'Watch the two asset symbols above Connect a wallet.',
    Icons.account_balance_wallet_outlined,
    limit: 2,
  ),
  Study(
    30,
    Target.plugin,
    'Plugins',
    'Featured plugins',
    'Watch the featured tiles appear in sequence at the top of the catalog.',
    Icons.extension_outlined,
    limit: 3,
  ),
  Study(
    31,
    Target.feedback,
    'Feedback',
    'Feedback type',
    'Change the category and watch the small icon beside the question.',
    Icons.rate_review_outlined,
  ),
  Study(
    32,
    Target.settings,
    'Settings',
    'Section change',
    'Choose a settings section and watch its icon settle beside the label.',
    Icons.tune,
    limit: 4,
  ),
];

Study studyFor(Target target) => studies.firstWhere((s) => s.target == target);

/// Owned by Studio. Play against mounted elements, preserving navigation,
/// scroll offsets, editor selection, focus and the real hit test geometry.
class MotionDirector {
  final _anchors = <_AnchorState>{};
  double speed = 1;
  bool enabled = true;
  bool locate = false;

  Widget wrap(Target target, Widget child, Object? value, bool selected, int? order) =>
      _Anchor(director: this, target: target, value: value, selected: selected, order: order, child: child);

  int replay(Study study) {
    stop();
    if (!enabled) return 0;
    final matches =
        _anchors
            .where(
              (a) =>
                  a.widget.target == study.target &&
                  (a.widget.selected || const {Target.search, Target.contact, Target.settings}.contains(study.target)) &&
                  a.visible,
            )
            .toList()
          ..sort((a, b) {
            final delta = a.position.dy - b.position.dy;
            return delta.abs() > 1 ? delta.sign.toInt() : a.position.dx.compareTo(b.position.dx);
          });
    for (final (i, anchor) in matches.take(study.limit).indexed) {
      anchor.play(order: i, locate: locate);
    }
    return math.min(study.limit, matches.length);
  }

  void stop() {
    for (final anchor in _anchors) {
      anchor.stop();
    }
  }
}

class _Anchor extends StatefulWidget {
  const _Anchor({
    required this.director,
    required this.target,
    required this.value,
    required this.selected,
    required this.order,
    required this.child,
  });
  final MotionDirector director;
  final Target target;
  final Object? value;
  final bool selected;
  final int? order;
  final Widget child;

  @override
  State<_Anchor> createState() => _AnchorState();
}

class _AnchorState extends State<_Anchor> with SingleTickerProviderStateMixin {
  AnimationController? _clock;
  UiMotion style = UiMotion.off;
  bool _locate = false;
  double _delay = 0;
  bool _active = false;

  Offset get position => (context.findRenderObject() as RenderBox).localToGlobal(Offset.zero);
  bool get visible {
    if (!_active || !TickerMode.valuesOf(context).enabled) return false;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize || box.size.isEmpty) return false;
    final screen = View.of(context);
    return (position & box.size).overlaps(Offset.zero & (screen.physicalSize / screen.devicePixelRatio));
  }

  @override
  void initState() {
    super.initState();
    widget.director._anchors.add(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    style = UiMotion.of(context);
    _active = TickerMode.valuesOf(context).enabled;
    if (style == UiMotion.off || !_active) stop();
  }

  @override
  void didUpdateWidget(_Anchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.director != widget.director) {
      oldWidget.director._anchors.remove(this);
      widget.director._anchors.add(this);
    }
    if (oldWidget.target != widget.target || !widget.selected) {
      stop();
    } else if (widget.value != oldWidget.value) {
      if (widget.target == Target.network) return;
      play(order: widget.order ?? 0);
    }
  }

  void stop() {
    if (_clock?.isAnimating ?? false) _clock!.value = 1;
  }

  void play({int order = 0, bool locate = false}) {
    if (style == UiMotion.off || !widget.director.enabled || !_active) return;
    final clock = _clock ??= AnimationController(vsync: this)..addListener(() => setState(() {}));
    final ms = studyFor(widget.target).ms;
    final wait = order * stagger;
    _delay = wait / (ms + wait);
    _locate = locate;
    clock.duration = Duration(milliseconds: ((ms + wait) / widget.director.speed).round());
    clock.forward(from: 0);
  }

  @override
  void dispose() {
    widget.director._anchors.remove(this);
    _clock?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final kind = widget.target;
    final raw = _clock?.value ?? 1;
    final t = ((raw - _delay) / (1 - _delay)).clamp(0.0, 1.0);
    final frame = kind == Target.network && widget.value is double
        ? Transform.translate(offset: Offset((widget.value as double) * (1 - Curves.easeOutCubic.transform(t)), 0), child: widget.child)
        : kind.frame(context, style, AlwaysStoppedAnimation(t), widget.child);
    return CustomPaint(foregroundPainter: _Outline(t, _locate), child: frame);
  }
}

class _Outline extends CustomPainter {
  const _Outline(this.t, this.locate);
  final double t;
  final bool locate;

  @override
  void paint(Canvas canvas, Size size) {
    if (!locate || t >= 1) return;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = const Color(0xff7ce8be).withValues(alpha: .95 * (1 - t * t));
    canvas.drawRRect(RRect.fromRectAndRadius((Offset.zero & size).inflate(5), const Radius.circular(10)), pen);
  }

  @override
  bool shouldRepaint(_Outline old) => old.t != t || old.locate != locate;
}
