import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart' show BoxHitTestEntry, BoxHitTestResult, PaintingContext, PipelineOwner, RenderBox, RenderLeaderLayer, RenderProxyBox;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'interaction_motion.dart';

import '../art/app_icon.dart' show AppIcon, LucideIcon;
import '../art/lucide.g.dart';
import '../art/lucide_more.dart';
import '../kit/settings_type.dart' show pageText;
import 'common.dart' show MessageMenuScope, MenuTarget;
import '../l10n/words.dart';

/// A small bar at a message's top corner while the mouse is over it (GMFB-127, tintin, Windows 0.13.7: "mby add
/// actions on the right top corner of the message instead of only being at right click (same actions as when you right
/// click the message)"; Matt: a small bar): a few quick reactions, Reply, Reply in thread, and … for the whole menu the
/// right click opens. Only a pointer that hovers brings it up, so a phone's touch never does; it takes no room of its
/// own and sits over the message's corner, as Discord and Slack put theirs.
///
/// Where the message has a bubble, the screen wraps it in a [MessageHoverAnchor] and the bar goes by the bubble rather
/// than the row's far corner: at the top right of a message received and the top left of one sent, out beside the
/// bubble where the row has room for it, over the bubble's corner where it has not (Matt, 2026-12-04: "hovering over a
/// left aligned message shows the message reaction on the right of the screen it should hover on the top right of
/// messages received and top left of messages sent").
class MessageHoverBar extends StatefulWidget {
  const MessageHoverBar({super.key, required this.child, required this.onMore, this.quick = const [], this.onReact, this.onMoreReactions, this.onReply, this.onThread, this.onEdit, this.enabled = true});

  final Widget child;

  /// The whole menu, as a right click opens it.
  final VoidCallback onMore;

  /// The emoji offered at once, and what pressing one does; none where [onReact] is null.
  final List<String> quick;
  final ValueChanged<String>? onReact;

  /// The + after [quick]: the emoji picker, for any other reaction (GMFB-175). None where null, or where [onReact] is.
  final VoidCallback? onMoreReactions;

  final VoidCallback? onReply;
  final VoidCallback? onThread;

  /// Its words put in the box to change, on this person's own message (GMFB-137, tintin: "edit message feature?"):
  /// a pencil, where Edit was only in the menu and went unfound.
  final VoidCallback? onEdit;

  /// Off, the message is drawn alone (a message being written, one not sent yet).
  final bool enabled;

  /// How long the mouse rests on a message before its bar comes up (Matt, 2026-12-05: "make it so you have to hover a
  /// message for a half second before the reaction and actions bar shows up"), so a mouse passing over the chat on its
  /// way elsewhere brings up nothing. Once up, the bar stays while the mouse is on the message or on it.
  static const showAfter = Duration(milliseconds: 500);

  @override
  State<MessageHoverBar> createState() => _MessageHoverBarState();
}

class _MessageHoverBarState extends State<MessageHoverBar> {
  /// Drawn over everything, following the message: a bar inside the message's own box could not stand past a short
  /// one's edge and still be pressed there, nor be moved onto without the message counting the mouse as gone.
  final _portal = OverlayPortalController();
  final _link = LayerLink();

  /// The bubble's, where a [MessageHoverAnchor] in the message holds one, and whether it is the person's own.
  final _bubbleLink = LayerLink();
  BuildContext? _bubble;
  bool _mine = false;

  /// Whether the bar is up. The two links' leaders composite only then: a leader is a layer of its own, so one round
  /// every message cut the chat's drawing into a picture per bubble on every frame, a phone's included, where no mouse
  /// ever brings the bar up (Matt, 2026-12-04: "Scrolling on the general chat ... is incredibly laggy").
  final _shown = ValueNotifier(false);

  void _show() {
    if (!_portal.isShowing) _portal.show();
    _shown.value = true;
  }

  void _hideBar() {
    if (_portal.isShowing) _portal.hide();
    _shown.value = false;
  }

  /// Whether the mouse is over the message, and over the bar.
  bool _overMessage = false, _overBar = false;
  Timer? _hide, _wait;

  void _update() {
    _hide?.cancel();
    if (_overMessage || _overBar) {
      if (_shown.value) return;
      _wait ??= Timer(MessageHoverBar.showAfter, () {
        _wait = null;
        if (mounted && (_overMessage || _overBar)) _show();
      });
      return;
    }
    _wait?.cancel();
    _wait = null;
    // A moment's grace, for the mouse on its way from the message to the bar.
    _hide = Timer(const Duration(milliseconds: 120), () {
      if (mounted && !_overMessage && !_overBar) _hideBar();
    });
  }

  void _close() {
    _hide?.cancel();
    _wait?.cancel();
    _wait = null;
    _overMessage = _overBar = false;
    _hideBar();
  }

  @override
  void dispose() {
    _hide?.cancel();
    _wait?.cancel();
    _shown.dispose();
    super.dispose();
  }

  // A portal or a sliver can temporarily have no laid-out box during a list update.
  RenderBox? _box(BuildContext? element) {
    if (element == null || !element.mounted) return null;
    final render = element.findRenderObject();
    return render is RenderBox && render.attached && render.hasSize ? render : null;
  }

  /// Prefer the outside corner of the bubble, then turn inward. If neither
  /// side fits, slide the bar inside the row and let its actions wrap.
  ({bool bubble, Alignment target, Alignment follower, Offset offset, double width}) _placement(BuildContext context, Tokens t) {
    final row = _box(this.context);
    final bubble = _box(_bubble);
    final over = _box(Overlay.maybeOf(context)?.context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final right = (bubble == null || !_mine) != rtl;
    final inset = t.space(3);
    final buttons = 1 + (widget.onReact == null ? 0 : widget.quick.length + (widget.onMoreReactions == null ? 0 : 1))
        + (widget.onReply == null ? 0 : 1) + (widget.onThread == null ? 0 : 1) + (widget.onEdit == null ? 0 : 1);
    final side = t.lenOf('1.75rem');
    final surround = t.space(1) + 2;
    var width = buttons * side + surround;
    var dx = right ? -inset : inset;
    var alignLeft = !right;
    if (over != null && row != null) {
      final bounds = Offset.zero & over.size;
      final visible = (row.localToGlobal(Offset.zero, ancestor: over) & row.size).intersect(bounds);
      final margin = t.space(2);
      final within = (visible.width >= side + surround + 2 * margin ? visible : bounds).deflate(margin);
      // Balance wrapped lines so the last action doesn't sit alone. For
      // eight buttons this gives four reactions above four message tools.
      final capacity = math.max(1, ((within.width - surround) / side).floor());
      final lines = (buttons / capacity).ceil();
      width = (buttons / lines).ceil() * side + surround;
      final anchor = bubble ?? row;
      final at = anchor.localToGlobal(Offset.zero, ancestor: over) & anchor.size;
      final edge = right ? at.right : at.left;
      if (bubble != null && (right ? edge + dx + width <= within.right : edge + dx - width >= within.left)) {
        alignLeft = right;
      }
      final left = edge + dx - (alignLeft ? 0 : width);
      dx += left.clamp(within.left, math.max(within.left, within.right - width)) - left;
    }
    return (
      bubble: bubble != null,
      target: right ? Alignment.topRight : Alignment.topLeft,
      follower: alignLeft ? Alignment.centerLeft : Alignment.centerRight,
      offset: Offset(dx, 0),
      width: width,
    );
  }

  /// The list the message scrolls in, up and down; found without depending on it, as it is asked for while painting.
  ScrollableState? _list() {
    var at = context;
    while (at.mounted) {
      final list = at.findAncestorStateOfType<ScrollableState>();
      if (list == null) return null;
      if (axisDirectionToAxis(list.axisDirection) == Axis.vertical) return list;
      at = list.context;
    }
    return null;
  }

  /// Where on the screen the bar may stand: the list the message scrolls in, so it never covers the chat's header
  /// (its name and face) above the list nor a phone's status bar; with no list round the message, the overlay below
  /// the status bar.
  Rect? _area(RenderBox on, double statusBar) {
    if (!mounted) return null;
    final list = _box(_list()?.context);
    final bounds = list ?? _box(context.findAncestorStateOfType<OverlayState>()?.context);
    if (bounds == null) return null;
    // Measure relative to the message, in the same units as the bar's size.
    final at = -on.localToGlobal(Offset.zero, ancestor: bounds) & bounds.size;
    return list != null ? at : Rect.fromLTRB(at.left, at.top + statusBar, at.right, at.bottom);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final t = context.tokens;
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (context) {
        final by = _placement(context, t);
        final statusBar = MediaQuery.maybeViewPaddingOf(context)?.top ?? 0;
        return Positioned(
        left: 0,
        top: 0,
        child: CompositedTransformFollower(
          link: by.bubble ? _bubbleLink : _link,
          showWhenUnlinked: false,
          targetAnchor: by.target,
          followerAnchor: by.follower,
          offset: by.offset,
          child: _KeepInView(
            area: () {
              final on = _box(by.bubble ? _bubble : this.context);
              return on == null ? null : _area(on, statusBar);
            },
            position: _list()?.position,
            margin: t.space(1),
            child: MouseRegion(
              onEnter: (_) {
                _overBar = true;
                _update();
              },
              onExit: (_) {
                _overBar = false;
                _update();
              },
              child: MotionCue(
                ms: 150,
                origin: by.follower,
                child: _Bar(
                  width: by.width,
                  quick: widget.onReact == null ? const [] : widget.quick,
                  onMoreReactions: widget.onReact == null || widget.onMoreReactions == null
                      ? null
                      : () {
                          _close();
                          widget.onMoreReactions!();
                        },
                  onReact: (emoji) {
                    _close();
                    widget.onReact?.call(emoji);
                  },
                  onReply: widget.onReply == null ? null : () {
                    _close();
                    widget.onReply!();
                  },
                  onThread: widget.onThread == null ? null : () {
                    _close();
                    widget.onThread!();
                  },
                  onEdit: widget.onEdit == null ? null : () {
                    _close();
                    widget.onEdit!();
                  },
                  onMore: () {
                    _close();
                    widget.onMore();
                  },
                ),
              ),
            ),
          ),
        ),
      );
      },
      child: ValueListenableBuilder<bool>(
        valueListenable: _shown,
        builder: (context, shown, child) => _Leader(link: _link, on: shown, child: child),
        child: MouseRegion(
          onEnter: (e) {
            _overMessage = e.kind == PointerDeviceKind.mouse;
            _update();
          },
          onExit: (_) {
            _overMessage = false;
            _update();
          },
          child: _HoverScope(state: this, child: MessageMenuScope(open: widget.onMore,
            child: MenuTarget(open: widget.onMore, focusable: true, child: widget.child))),
        ),
      ),
    );
  }
}

/// The bar kept within [area] up and down (Matt, 2026-12-10: "hovering messages can sometimes show the mesasge edit /
/// react etc popup over top the top of the chat window overlapping the chat name avatar etc, even over top the android
/// titlebar sometimes"). It stands over its message's top edge, half above it; for a message at the list's top, or
/// scrolled partly up under the header, that half stood over the header, or past the window's top. Where it would, it
/// is moved down to stand just inside the list, over the message.
///
/// Worked out as it is painted, when the list's layout is done, and painted again as the list scrolls: the follower
/// moves with the message with no build, so a place worked out in a build would trail the scrolling by a frame.
class _KeepInView extends SingleChildRenderObjectWidget {
  const _KeepInView({required this.area, required this.position, required this.margin, super.child});

  /// The allowed area relative to the top edge of the message.
  final Rect? Function() area;
  final ScrollPosition? position;
  final double margin;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderKeepInView(area: area, position: position, margin: margin);

  @override
  void updateRenderObject(BuildContext context, _RenderKeepInView renderObject) => renderObject
    ..area = area
    ..position = position
    ..margin = margin;
}

class _RenderKeepInView extends RenderProxyBox {
  _RenderKeepInView({required this.area, ScrollPosition? position, required this.margin}) : _position = position;

  Rect? Function() area;
  double margin;

  ScrollPosition? _position;
  set position(ScrollPosition? value) {
    if (value == _position) return;
    if (attached) _position?.removeListener(markNeedsPaint);
    _position = value;
    if (attached) _position?.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  /// How far down the bar was moved, the last time it was painted.
  Offset _shift = Offset.zero;

  @override
  void attach(covariant PipelineOwner owner) {
    super.attach(owner);
    _position?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _position?.removeListener(markNeedsPaint);
    super.detach();
  }

  double _down() {
    final within = area();
    if (within == null || !hasSize) return 0;
    final top = -size.height / 2;
    final highest = within.top + margin, lowest = within.bottom - margin - size.height;
    if (top < highest) return highest - top;
    if (top > lowest && lowest >= highest) return lowest - top;
    return 0;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _shift = Offset(0, _down());
    super.paint(context, offset + _shift);
  }

  /// Pressed where it is drawn, not where it was laid out.
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!(_shift & size).contains(position)) return false;
    if (hitTestChildren(result, position: position) || hitTestSelf(position)) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    return false;
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    return result.addWithPaintOffset(offset: _shift, position: position, hitTest: (result, at) => child.hitTest(result, position: at));
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) => transform.translateByDouble(_shift.dx, _shift.dy, 0, 1);
}

class _HoverScope extends InheritedWidget {
  const _HoverScope({required this.state, required super.child});
  final _MessageHoverBarState state;

  @override
  bool updateShouldNotify(_HoverScope old) => old.state != state;
}

/// The bubble inside a [MessageHoverBar]'s message that its bar goes by, [mine] where it is the person's own: the bar
/// at its top left then, else at its top right. Outside a bar it draws [child] alone.
class MessageHoverAnchor extends StatelessWidget {
  const MessageHoverAnchor({super.key, required this.mine, required this.child});
  final bool mine;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bar = context.getInheritedWidgetOfExactType<_HoverScope>()?.state;
    if (bar == null || !bar.widget.enabled) return child;
    bar
      .._mine = mine
      .._bubble = context;
    return ValueListenableBuilder<bool>(valueListenable: bar._shown, builder: (context, shown, child) => _Leader(link: bar._bubbleLink, on: shown, child: child), child: child);
  }
}

/// A [CompositedTransformTarget] that is a layer of its own only while [on]: off, it draws its child into its parent's
/// picture as any box does, and a follower of [link] shows nothing (the bar's follower is set not to show unlinked).
class _Leader extends SingleChildRenderObjectWidget {
  const _Leader({required this.link, required this.on, super.child});
  final LayerLink link;
  final bool on;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderLeader(link: link, on: on);

  @override
  void updateRenderObject(BuildContext context, _RenderLeader renderObject) => renderObject
    ..link = link
    ..on = on;
}

class _RenderLeader extends RenderLeaderLayer {
  _RenderLeader({required super.link, required bool on}) : _on = on;
  bool _on;
  set on(bool value) {
    if (value == _on) return;
    _on = value;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => _on;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_on) return super.paint(context, offset);
    layer = null;
    if (child != null) context.paintChild(child!, offset);
  }
}

class _Bar extends StatelessWidget {
  final double width;
  const _Bar({required this.width, required this.quick, required this.onReact, this.onMoreReactions, required this.onReply, required this.onThread, required this.onEdit, required this.onMore});
  final List<String> quick;
  final ValueChanged<String> onReact;
  final VoidCallback? onMoreReactions;
  final VoidCallback? onReply;
  final VoidCallback? onThread;
  final VoidCallback? onEdit;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final side = t.lenOf('1.75rem');
    final radius = t.lenOf('0.375rem');
    Widget action(Key key, String label, VoidCallback onPressed, Widget child) => GlacierPressable(
          key: key,
          onPressed: onPressed,
          semanticLabel: label,
          builder: (context, state) => SizedBox.square(
            dimension: side,
            child: Padding(
              padding: const EdgeInsets.all(1),
              child: GlacierFocusRing(
                visible: state.focused, radius: radius, offset: -2,
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: state.hovered || state.pressed ? t.color('app-paper-3') : null, borderRadius: BorderRadius.circular(radius)),
                  child: child,
                ),
              ),
            ),
          ),
        );
    Widget emojiButton(String emoji) => action(ValueKey('hover-react-$emoji'), 'React $emoji', () => onReact(emoji),
        Text(emoji, style: pageText(t, t.lenOf('1rem'), height: 1.15), textScaler: TextScaler.noScaling));
    Widget iconButton(Key key, LucideIcon icon, String label, VoidCallback onPressed) =>
        action(key, label.t, onPressed, AppIcon(icon, size: t.lenOf('1rem'), color: t.color('app-ink')));
    return Container(
      key: const ValueKey('message-hover-bar'),
      width: width,
      padding: EdgeInsets.all(t.space(1) / 2),
      decoration: BoxDecoration(
        color: t.color('app-paper-2'),
        borderRadius: BorderRadius.circular(t.lenOf('0.5rem')),
        border: Border.all(color: t.color('app-rule')),
        boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 8, offset: Offset(0, 2))],
      ),
      child: Wrap(alignment: WrapAlignment.center, children: [
        for (final emoji in quick) emojiButton(emoji),
        if (onMoreReactions != null) iconButton(const ValueKey('hover-react-more'), Lucide.plus, 'More reactions', onMoreReactions!),
        if (onReply != null) iconButton(const ValueKey('hover-reply'), LucideMore.reply, 'Reply', onReply!),
        if (onThread != null) iconButton(const ValueKey('hover-thread'), Lucide.messageSquare, 'Reply in thread', onThread!),
        if (onEdit != null) iconButton(const ValueKey('hover-edit'), Lucide.pencil, 'Edit', onEdit!),
        iconButton(const ValueKey('hover-more'), Lucide.ellipsis, 'More', onMore),
      ]),
    );
  }
}
