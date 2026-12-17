import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:ghost_messaging/ui/interaction_motion.dart';

import 'package:ghost_messaging/ui/motion_preview.dart' show MotionTarget;

typedef Target = MotionTarget;

class Study {
  const Study(this.target, this.scene, this.title, this.hint, this.ms, this.icon, {this.limit = 1});
  final Target target;
  final String scene, title, hint;
  final int ms, limit;
  final IconData icon;
  int get duration => ms + (limit - 1) * stagger;
}

const stagger = 65;
const studies = [
  Study(
    Target.metrics,
    'TL;DR',
    'Daily sweep',
    'Watch the three rings draw in. Select a source to replay its ring.',
    560,
    Icons.donut_large,
    limit: 3,
  ),
  Study(
    Target.deck,
    'TL;DR',
    'Card handoff',
    'Pick another conversation and watch the top card settle onto the stack.',
    390,
    Icons.layers_outlined,
  ),
  Study(
    Target.replies,
    'TL;DR',
    'Reply prompt',
    'Watch the reply action rise into place underneath the summary.',
    290,
    Icons.short_text,
    limit: 3,
  ),
  Study(
    Target.markRead,
    'TL;DR',
    'Read receipt',
    'Watch the blue checks draw across the read threads on the right.',
    350,
    Icons.done_all,
    limit: 2,
  ),
  Study(
    Target.rail,
    'Messages',
    'Navigation landing',
    'Switch destinations and watch the active icon on the left rail.',
    340,
    Icons.view_sidebar_outlined,
  ),
  Study(Target.search, 'Messages', 'Search focus', 'Move over Search messages. The lens tilts into focus.', 340, Icons.search),
  Study(
    Target.network,
    'Messages',
    'Inbox switch',
    'Choose a network below Search. The new icon lifts and settles.',
    320,
    Icons.swap_horiz_rounded,
  ),
  Study(
    Target.unread,
    'Messages',
    'Unread arrival',
    'Watch the unread dots beside the conversation timestamps.',
    360,
    Icons.fiber_manual_record_outlined,
    limit: 3,
  ),
  Study(
    Target.suggestions,
    'Messages',
    'Quick replies',
    'Watch the suggested replies above the composer rise in sequence.',
    285,
    Icons.quickreply_outlined,
    limit: 3,
  ),
  Study(
    Target.attachment,
    'Messages',
    'Attachment turn',
    'Press the plus at the left of the composer. The text stays still.',
    320,
    Icons.add_circle_outline,
  ),
  Study(
    Target.emoji,
    'Messages',
    'Emoji tilt',
    'Watch the smile and sticker buttons at the right of the composer.',
    360,
    Icons.sentiment_satisfied_alt,
    limit: 2,
  ),
  Study(
    Target.send,
    'Messages',
    'Send flick',
    'The paper plane lifts diagonally and returns to its starting point.',
    340,
    Icons.near_me_outlined,
  ),
  Study(Target.circle, 'Circle roster', 'Room selection', 'Switch rooms and watch the selected icon next to its name.', 350, Icons.tag),
  Study(
    Target.member,
    'Circle roster',
    'Presence signal',
    'Watch the online faces at the top of the members list.',
    530,
    Icons.group_outlined,
    limit: 3,
  ),
  Study(
    Target.identity,
    'New circle',
    'Circle identity',
    'Pick a colour or symbol and watch the large circle icon respond.',
    380,
    Icons.palette_outlined,
  ),
  Study(
    Target.channel,
    'Orbit Labs',
    'Channel markers',
    'Look for the channel symbols in the workspace sidebar.',
    320,
    Icons.forum_outlined,
    limit: 4,
  ),
  Study(
    Target.pins,
    'Pins beside chat',
    'Pins settle',
    'Watch the pinned messages land in the right panel.',
    400,
    Icons.push_pin_outlined,
    limit: 3,
  ),
  Study(
    Target.microphone,
    'Voice call',
    'Mic toggle',
    'Mute and unmute. Watch the mic symbol turn and spring back.',
    330,
    Icons.mic_none_rounded,
  ),
  Study(
    Target.callTools,
    'Voice call',
    'Call controls',
    'Try Video, Deafen or Chat. The selected glyph dips and returns.',
    310,
    Icons.videocam_outlined,
    limit: 3,
  ),
  Study(
    Target.speaker,
    'Voice call',
    'Speaker focus',
    'Watch the active speaker’s portrait ease forward inside its frame.',
    490,
    Icons.graphic_eq,
  ),
  Study(
    Target.fileMode,
    'Files & folders',
    'View selector',
    'Switch file views. The icon settles into the selected segment.',
    320,
    Icons.view_column_outlined,
  ),
  Study(
    Target.folder,
    'Files & folders',
    'Folder lift',
    'The folder marks tip forward from their bottom edge.',
    380,
    Icons.folder_open_outlined,
    limit: 2,
  ),
  Study(
    Target.document,
    'Files & folders',
    'File selection',
    'Click another file. Its thumbnail turns like a sheet of paper.',
    350,
    Icons.insert_drive_file_outlined,
  ),
  Study(
    Target.inspector,
    'Files & folders',
    'Preview focus',
    'Pick a file and watch the inspector image sharpen into place.',
    365,
    Icons.image_outlined,
  ),
  Study(
    Target.upload,
    'Files & folders',
    'Upload cue',
    'Watch the arrow rise in the Upload button at the top right.',
    380,
    Icons.file_upload_outlined,
  ),
  Study(Target.note, 'Notes', 'History rewind', 'Watch the history clock above the note turn back and settle.', 430, Icons.history),
  Study(
    Target.contact,
    'People',
    'Contact focus',
    'Move over a person in the contact list to lift their portrait.',
    310,
    Icons.contacts_outlined,
    limit: 3,
  ),
  Study(
    Target.profile,
    'Profile',
    'Portrait reveal',
    'Watch the photo inside the profile banner come into focus.',
    460,
    Icons.account_circle_outlined,
  ),
  Study(
    Target.wallet,
    'Wallet',
    'Asset pair',
    'Watch the two asset symbols above Connect a wallet.',
    440,
    Icons.account_balance_wallet_outlined,
    limit: 2,
  ),
  Study(
    Target.plugin,
    'Plugins',
    'Featured plugins',
    'Watch the featured tiles appear in sequence at the top of the catalog.',
    410,
    Icons.extension_outlined,
    limit: 3,
  ),
  Study(
    Target.feedback,
    'Feedback',
    'Feedback type',
    'Change the category and watch the small icon beside the question.',
    350,
    Icons.rate_review_outlined,
  ),
  Study(
    Target.settings,
    'Settings',
    'Section change',
    'Choose a settings section and watch its icon settle beside the label.',
    320,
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
    final matches = _anchors.where((a) => a.widget.target == study.target && a.widget.selected && a.visible).toList()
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
      if (widget.value == false && const {Target.contact, Target.settings, Target.channel, Target.search}.contains(widget.target)) return;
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
    final strength = style == UiMotion.playful ? 1.25 : 1.0;
    final arc = t == 1 ? 0.0 : math.sin(math.pi * t) * strength;
    final spring = t == 1 ? 0.0 : math.sin(2 * math.pi * t) * (1 - t) * strength;
    final enter = Curves.easeOutCubic.transform(t);
    final rem = 1 - enter;
    double dx = 0, dy = 0, tilt = 0, width = 1, height = 1, opacity = 1;
    Alignment origin = Alignment.center;
    Widget child = widget.child;
    switch (kind) {
      case Target.metrics:
        child = ClipPath(clipper: _RingSweep(enter), child: child);
        width = height = 1 - .10 * rem;
      case Target.deck:
        dy = 12 * rem;
        width = height = 1 - .025 * rem;
        opacity = .62 + .38 * enter;
        origin = Alignment.bottomCenter;
      case Target.replies:
        dy = 8 * rem;
        opacity = enter;
        width = height = 1 - .08 * rem;
      case Target.markRead:
        child = ClipRect(clipper: _CheckSweep(enter, Directionality.of(context)), child: child);
        width = height = 1 + .1 * arc;
      case Target.search:
        tilt = -.3 * arc;
        width = height = 1 + .18 * arc;
      case Target.suggestions:
        dy = 10 * rem;
        opacity = enter;
        origin = Alignment.bottomCenter;
        height = 1 - .18 * rem;
      case Target.identity:
        tilt = .17 * spring;
        width = height = 1 - .17 * spring;
      case Target.callTools:
        dy = 3 * spring;
        width = height = 1 - .18 * spring;
      case Target.fileMode:
        dy = -2 * arc;
        width = 1 - .32 * spring;
        height = 1 + .12 * spring;
      case Target.inspector:
        width = height = 1 - .05 * rem;
        opacity = .5 + .5 * enter;
      case Target.feedback:
        tilt = .28 * spring;
        width = 1 - .38 * rem;
        dy = 4 * rem;
      case Target.rail:
        width = 1 + .13 * spring;
        height = 1 - .20 * spring;
        dy = -3 * arc;
      case Target.network:
        dy = -4 * arc;
        tilt = -.18 * spring;
        width = height = 1 + .12 * arc;
      case Target.unread:
        width = height = 1 - .88 * rem + .35 * arc;
        dy = -2 * arc;
      case Target.attachment:
        tilt = math.pi / 4 * spring;
        width = height = 1 + .14 * arc;
      case Target.emoji:
        tilt = .38 * spring;
        dy = -2.5 * arc;
      case Target.send:
        dx = 5 * spring;
        dy = -7 * spring;
        width = height = 1 - .14 * arc;
        tilt = -.14 * arc;
      case Target.circle:
        tilt = -.36 * spring;
        width = height = 1 + .22 * arc;
      case Target.channel:
        dx = 4 * spring;
        tilt = .24 * spring;
      case Target.pins:
        origin = Alignment.topCenter;
        dy = -10 * rem;
        tilt = .022 * spring;
        opacity = enter;
      case Target.microphone:
        width = height = 1 - .35 * spring;
        tilt = -.38 * spring;
      case Target.member:
      case Target.speaker:
      case Target.profile:
        width = height = kind == Target.profile ? 1 - .2 * rem + .035 * arc : 1 + .095 * arc;
      case Target.folder:
        origin = Alignment.bottomLeft;
        tilt = -.17 * arc;
        height = 1 - .18 * spring;
        width = 1 + .08 * arc;
      case Target.document:
        origin = Alignment.bottomCenter;
        tilt = -.25 * spring;
        dy = -3 * arc;
      case Target.upload:
        dy = -5 * arc;
        height = 1 - .23 * spring;
      case Target.note:
        tilt = -.88 * arc;
      case Target.contact:
        dy = -2 * arc;
        width = height = 1 + .09 * arc;
      case Target.wallet:
        width = 1 - .68 * rem;
        dy = 9 * rem - 2 * arc;
        tilt = -.21 * spring;
      case Target.plugin:
        dy = 9 * rem;
        opacity = .4 + .6 * enter;
      case Target.settings:
        dx = 3 * arc;
        tilt = .3 * spring;
    }
    final press = const {Target.attachment, Target.send, Target.emoji, Target.upload, Target.note}.contains(kind);
    return Listener(
      onPointerDown: press ? (_) => play() : null,
      child: CustomPaint(
        foregroundPainter: _Accent(t, _locate, kind),
        child: Transform(
          alignment: origin,
          transformHitTests: false,
          transform: Matrix4.identity()
            ..translateByDouble(dx, dy, 0, 1)
            ..rotateZ(tilt)
            ..scaleByDouble(width, height, 1, 1),
          child: Opacity(opacity: opacity, child: child),
        ),
      ),
    );
  }
}

/// Keep the existing metric glyph visible while revealing only its outer track.
class _RingSweep extends CustomClipper<Path> {
  const _RingSweep(this.progress);
  final double progress;
  @override
  Path getClip(Size size) {
    final bounds = Offset.zero & size;
    if (progress == 1) return Path()..addRect(bounds);
    return Path()
      ..addOval(bounds.deflate(4))
      ..moveTo(bounds.center.dx, bounds.center.dy)
      ..arcTo(bounds.inflate(1), -math.pi / 2, math.pi * 2 * progress, false)
      ..close();
  }

  @override
  bool shouldReclip(_RingSweep old) => old.progress != progress;
}

class _CheckSweep extends CustomClipper<Rect> {
  const _CheckSweep(this.progress, this.direction);
  final double progress;
  final TextDirection direction;
  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(direction == TextDirection.rtl ? size.width * (1 - progress) : 0, 0, size.width * progress, size.height);
  @override
  bool shouldReclip(_CheckSweep old) => old.progress != progress || old.direction != direction;
}

class _Accent extends CustomPainter {
  const _Accent(this.t, this.locate, this.kind);
  final double t;
  final bool locate;
  final Target kind;

  @override
  void paint(Canvas canvas, Size size) {
    if (t >= 1) return;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final bounds = Offset.zero & size;
    if (kind == Target.member || kind == Target.speaker) {
      pen.color = const Color(0xff56d699).withValues(alpha: .75 * (1 - t));
      canvas.drawCircle(bounds.center, size.shortestSide / 2 + 2 + 7 * t, pen);
    }
    if (locate) {
      pen.color = const Color(0xff7ce8be).withValues(alpha: .95 * (1 - t * t));
      canvas.drawRRect(RRect.fromRectAndRadius(bounds.inflate(5), const Radius.circular(10)), pen);
    }
  }

  @override
  bool shouldRepaint(_Accent old) => old.t != t || old.kind != kind || old.locate != locate;
}
