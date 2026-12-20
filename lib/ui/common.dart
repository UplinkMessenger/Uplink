import 'dart:math' as math;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show GestureBinding, PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart' show LogicalKeyboardKey, KeyDownEvent, KeyUpEvent, HardwareKeyboard, KeyRepeatEvent, Clipboard, ClipboardData;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'interaction_motion.dart';

import 'boned.dart';
import 'skeleton.dart' show SkeletonPicture;
import '../kit/graphite.dart';
import '../kit/message_menu.dart';
import '../analytics/analytics.dart';
import '../art/app_icon.dart';
import '../art/lucide.g.dart';
import '../art/lucide_more.dart';
import '../kit/settings_kit.dart';
import '../kit/settings_type.dart';
import '../inbox/inbox.dart' show InboxPresence;
import '../presence.dart';
import '../platform_info.dart';
import '../sms.dart';
import '../kit/semantic_colors.dart';
import 'dialup/dialup.dart';
import 'window_chrome.dart';
import '../kit/picture_decode.dart';
import '../friends/buddies.dart' show Buddies;
import '../standalone/chats.dart' show UsernameChats;
import '../l10n/words.dart';
import '../site.dart';
import '../claude/assistant.dart';
import '../claude/claude_network.dart' show ClaudeNetwork;
import 'claude_ui.dart' show ClaudeFace;

/// The page under every screen: the ground, a bar with the way back (or a big title), its actions, and the body.
class GhostPage extends StatelessWidget implements UsagePage {
  const GhostPage({super.key, required this.title, required this.body, this.loadingLabel, this.back = true, this.actions = const [], this.titleWidget, this.footer, this.top, this.subtitle, this.onTitle, this.titleLeading, this.onBack, this.bigTitle, this.headerBackground, this.headerExtra = 0, this.headerInk, this.headerStart, this.noBar = false, this.noBarStep = true, this.rule = false});

  final String title;
  final Widget? titleWidget;

  /// Under Dial-Up, where [titleWidget] is not drawn (its words were styled for the page's ground, and would be black
  /// on the title bar's navy): the line under the name on the bar ("Telegram · People Here: 4"), a press on the
  /// name ([onTitle]: a conversation's settings), and a small picture before it ([titleLeading], 16 to 20 across).
  /// Every other look draws [titleWidget] and ignores these.
  final String? subtitle;
  final VoidCallback? onTitle;
  final Widget? titleLeading;
  final Widget body;

  /// While set, paint the body's layout as one non-interactive skeleton.
  /// Use data-free stand-ins for missing content. Keep navigation available
  /// in both title bar layouts. For partial loads, wrap only the missing part.
  final String? loadingLabel;
  Widget get _content => loadingLabel == null ? body : Boned(label: loadingLabel, child: body);

  final bool back;

  /// Where the back arrow goes, where that is not the page under this one: a page that took another's place in the
  /// pane (Contacts › Blocked goes back to Contacts). Given, the arrow is there beside the list too.
  final VoidCallback? onBack;

  /// The big title with a back arrow too, level with a page beside it (Settings' list beside a section's page); by
  /// default a page with the way back has the bar's smaller title.
  final bool? bigTitle;
  final List<Widget> actions;

  /// Kept above the keyboard: a conversation's composer.
  final Widget? footer;

  /// Above the title, under the status bar: the list's update card (lib/ui/update_banner.dart).
  final Widget? top;

  /// Drawn behind the top of the page under the status bar, the header row in it, and [headerExtra] further down (Matt,
  /// 2026-11-19, of a circle's banner: "needs to be taller and the back arrow and other header content should render
  /// inside the background image not above it"). Not under Dial-Up, whose title bar is its own.
  final Widget? headerBackground;
  final double headerExtra;

  /// The back arrow's colour over [headerBackground]; the page's ink where null.
  final Color? headerInk;

  /// Leading inset when the title supplies its own button in place of Back.
  final double? headerStart;

  /// No top bar at all, only a step under the status bar: for a page whose bar would be empty (the conversations with
  /// nothing to mark read and no plugin's button; Matt, 2026-11-19: "if there is no mark as read or cleaner icons
  /// rendered at the top remove the extra space above the searchbar too").
  final bool noBar;

  /// With [noBar], whether the step under the status bar is kept: not on the wallet's page, whose sidebar of its own
  /// tone goes up to the window's top edge (lib/ui/wallet/wallet_home.dart).
  final bool noBarStep;

  /// A hairline across the page under its header: a conversation's, parting its header from its messages (GMFB-138,
  /// Matt: "Missing hairline border below the chat header when talking in a conversation").
  final bool rule;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => Analytics.instance.named('page', title, bare: false);

  /// How tall a page's top bar is, under what is cut into the screen's top: Dial-Up's title bar, or the row. A head
  /// beside a page is this tall too, so the two line up (ThreadAside, lib/ui/thread_aside.dart).
  static double barOf(Tokens t) => isBevelChrome(t) ? TitleBar.heightOf(t) : t.lenOf('3.5rem');

  @override
  Widget build(BuildContext context) {
    // The page's name in the language drawn (lib/l10n/words.dart).
    final title = this.title.t;
    final t = context.tokens;
    final pad = MediaQuery.paddingOf(context);
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    // Beside the list (lib/ui/shell.dart) there is nowhere to go back to: the list is there to be seen.
    final back = this.back && (onBack != null || !PaneRoot.beside(context));
    final bar = t.lenOf('3.5rem');
    final lights = TopBarLights.roomOf(context);
    if (pad.top == 0) MacChrome.say(height: isBevelChrome(t) ? TitleBar.heightOf(t) : bar, dark: t.color('glacier-bg').computeLuminance() < 0.4);
    if (isBevelChrome(t)) return _dialup(context, t, pad, inset, back);
    // The top bar: on the Mac the window's own strip is gone and this is where it was, dragged to move the window, with
    // the three buttons centred in it at the window's left (lib/ui/window_chrome.dart).
    final row = WindowDragArea(
      child: SizedBox(
        height: bar,
        child: Row(
          children: [
            // Over a background (a circle's banner) the back arrow's round hover and press mark stays inside the picture's
            // rounded edge, as far in as the rest of the header (Matt, 2026-11-19: "when hovering the back arrow the
            // hover state goes over the left edge of the banner").
            // Over a background, almost flush with its left edge: two points in from the picture's left when hovered
            // (Matt, 2026-11-19: "remove the extra padding on the left of the back arrow ... so it sits almost flush when
            // hovered with the border of the background image").
            SizedBox(width: lights + (back ? (headerBackground == null ? t.space(1) : 2) : headerStart ?? t.space(4))),
            // Centred on the row it starts, level with the circle's face and name beside it (Matt, 2026-11-20: "the back
            // arrow should be horizontally centered with the header text on the sidebar"); it was at the top corner.
            if (back && headerBackground != null)
              IconTap(key: const ValueKey('page-back'), icon: Lucide.arrowLeft, label: 'Back', size: 22, color: headerInk, onPressed: onBack ?? () => Navigator.of(context).maybePop())
            else if (back)
              IconTap(icon: Lucide.arrowLeft, label: 'Back', size: 22, onPressed: onBack ?? () => Navigator.of(context).maybePop()),
            Expanded(
              child: titleWidget ??
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: pageText(t, (bigTitle ?? !back) ? t.fontSize('2xl') : t.fontSize('lg'), weight: (bigTitle ?? !back) ? 'bold' : 'semibold', color: t.color('app-ink')),
                  ),
            ),
            ...actions,
            SizedBox(width: t.space(2)),
          ],
        ),
      ),
    );
    return ColoredBox(
      color: t.color('glacier-bg'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (headerBackground == null) ...[SizedBox(height: pad.top), ?top, if (noBar) SizedBox(height: noBarStep ? t.space(3) : 0) else row] else ...[
            // The header inside its background, the background under the phone's status bar (its clock and battery)
            // rather than behind it (Matt, 2026-11-19: "add a safe area above in the app to give room for the top bar
            // on the phone like the settings batteries and clock"); the row where it always is.
            // The row a step down, inside a background set in from its edges (CircleBanner's margin).
            // Inside it with a margin of its own on every side, as the picture's rounded edge has (Matt, 2026-11-19: "the
            // header doesn't line up with the header background image correctly"): the row stood on the picture's top
            // edge and out to the page's sides, so the circle's face touched or crossed the rounded top.
            SizedBox(height: pad.top),
            // Two points into the picture rather than a whole step: the row is taller than the face in it, which leaves
            // room enough above (Matt, 2026-11-20: "remove some of the extra space above the header text and profile
            // picture").
            SizedBox(
              height: t.space(2) + 2 + bar + headerExtra,
              child: Stack(fit: StackFit.expand, children: [
                headerBackground!,
                PositionedDirectional(top: t.space(2) + 2, start: t.space(2), end: t.space(2), height: bar, child: row),
              ]),
            ),
            ?top,
          ],
          if (rule) Container(key: const ValueKey('page-rule'), height: t.len('glacier-hairline'), color: t.color('app-rule')),
          const HeaderEnd(),
          Expanded(child: _content),
          if (footer != null) Padding(padding: EdgeInsets.only(bottom: inset > 0 ? inset : pad.bottom), child: footer!),
        ],
      ),
    );
  }

  /// Dial-Up's page (Matt, 2026-11-16: "base one of them heavily on the old AOL chatrooms"): a window opened full
  /// screen, as the era's maximised windows were, edge to edge with no frame of its own. Its title bar has the
  /// page's name, its own header where it has one, its buttons, and one X as the way back (the system's back gesture
  /// still works: the X is only another way to it). The status bar's strip is the window's silver, and the foot that
  /// holds the composer is a silver panel to the screen's bottom edge.
  Widget _dialup(BuildContext context, Tokens t, EdgeInsets pad, double inset, bool back) {
    final c = DialupColors.of(t);
    return ColoredBox(
      color: t.color('glacier-bg'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(color: c.chrome, child: SizedBox(height: pad.top)),
          ?top,
          // The page's own header ([titleWidget]) is made with the page's tokens before it reaches here, so it cannot
          // be told it is on navy: the bar draws [title] and [subtitle] itself.
          WindowDragArea(
            child: Padding(
            padding: EdgeInsetsDirectional.only(start: TopBarLights.roomOf(context)),
            child: TitleBar(
            title: title,
            subtitle: subtitle,
            leading: titleLeading,
            titleChild: onTitle == null ? null : _PressTitle(title: title, subtitle: subtitle, onPressed: onTitle!),
            actions: actions,
            onClose: back ? (onBack ?? () => Navigator.of(context).maybePop()) : null,
          ),
          ),
          ),
          const HeaderEnd(),
          Expanded(child: _content),
          if (footer != null)
            DialupPanel(
              child: DecoratedBox(
                decoration: BoxDecoration(color: c.chrome, border: Border(top: BorderSide(color: c.hi, width: Bevel.ringOf(context)))),
                child: Padding(padding: EdgeInsets.only(bottom: inset > 0 ? inset : pad.bottom), child: footer!),
              ),
            ),
        ],
      ),
    );
  }
}

/// Dial-Up's title words where a press on them does something (a conversation's settings): the bar's name and its
/// line under it, read aloud as a button.
class _PressTitle extends StatelessWidget {
  const _PressTitle({required this.title, required this.subtitle, required this.onPressed});
  final String title;
  final String? subtitle;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final desk = t.attrs['platform'] == 'desktop';
    final ink = DialupColors.of(t).titlebarInk;
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: subtitle == null ? title : '$title, $subtitle',
      builder: (context, state) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, desk ? 14 : 16, weight: 'bold', color: ink)),
          if (subtitle != null) Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, desk ? 12 : 14, color: ink)),
        ],
      ),
    );
  }
}

/// Something is being fetched: an arc going round, in the page's ink. Still under Android's "Remove animations".
class GhostSpinner extends StatefulWidget {
  const GhostSpinner({super.key, this.size = 22, this.label});
  final double size;

  /// What is being waited for, said under it.
  final String? label;

  @override
  State<GhostSpinner> createState() => _GhostSpinnerState();
}

class _GhostSpinnerState extends State<GhostSpinner> with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.disableAnimationsOf(context) ? _turn.stop() : _turn.repeat();
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    // Painted by itself: its turning does not have what stands round it painted again at every frame.
    final arc = RepaintBoundary(
      child: RotationTransition(
        turns: _turn,
        child: CustomPaint(size: Size.square(widget.size), painter: _ArcPainter(t.color('app-ink-2'), t.color('app-rule'))),
      ),
    );
    return Semantics(
      label: widget.label ?? 'Loading',
      liveRegion: true,
      child: ExcludeSemantics(
        child: widget.label == null
            ? arc
            : Column(mainAxisSize: MainAxisSize.min, children: [
                arc,
                SizedBox(height: t.space(3)),
                Text(widget.label!, textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
              ]),
      ),
    );
  }
}

/// The spinner's picture: a whole ring in [track], and over it an arc of about a third of the way round in [ink],
/// starting at the top. The spinner turns it.
class _ArcPainter extends CustomPainter {
  const _ArcPainter(this.ink, this.track);
  final Color ink;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.12;
    final rect = Offset.zero & size;
    final box = rect.deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(box, 0, 6.2832, false, paint..color = track);
    canvas.drawArc(box, -1.5708, 1.9, false, paint..color = ink);
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.ink != ink || old.track != track;
}

/// Round the page a wide window shows beside the list of conversations (lib/ui/shell.dart): a conversation, a new
/// message, Settings. [beside] is whether the list is there to be seen, in which case the page draws no way back
/// (GhostPage). A page opened from that one is not under this, and keeps its way back.
class PaneRoot extends InheritedWidget {
  const PaneRoot({super.key, required this.isBeside, required super.child});
  final bool isBeside;

  static bool beside(BuildContext context) => context.dependOnInheritedWidgetOfExactType<PaneRoot>()?.isBeside ?? false;

  @override
  bool updateShouldNotify(PaneRoot old) => old.isBeside != isBeside;
}

/// Round a page that another has been laid over without leaving its place: the list of conversations under the
/// one opened on a narrow screen (lib/ui/shell.dart). Its header no longer says where the update banner hangs.
class HeaderCover extends InheritedWidget {
  const HeaderCover({super.key, required this.covered, required super.child});
  final bool covered;

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<HeaderCover>()?.covered ?? false;

  @override
  bool updateShouldNotify(HeaderCover old) => old.covered != covered;
}

/// Round a page that stands in a column of the window, not the whole of it: the list of conversations beside a
/// pane (lib/ui/shell.dart). What hangs under that page's header (the update banner) is as wide as the column.
class HeaderColumn extends InheritedWidget {
  const HeaderColumn({super.key, required this.left, required this.width, required super.child});
  final double left;
  final double width;

  @override
  bool updateShouldNotify(HeaderColumn old) => old.left != left || old.width != width;
}

/// Where a page's header ends: a mark of no size that a page puts under its header (GhostPage puts one under its
/// title; the list of conversations puts another under its search field). The update banner hangs just below the
/// lowest one on the page in front, so it is over the page's content and never over its header.
class HeaderEnd extends StatefulWidget {
  const HeaderEnd({super.key});

  static final _marks = <_HeaderEndState>{};

  /// Told whenever a mark comes, goes, or its page comes to the front or leaves it.
  static final changed = ValueNotifier<int>(0);

  /// Where the header of the page in front ends: the lowest such mark, as a line across the screen at its height.
  /// It runs the window's width (a width without end), unless its page stands in a column of the window
  /// ([HeaderColumn]: the list beside a pane), and then it is that column's. Beside a pane the list's mark is the
  /// lowest, its search field being under its title. Null where no page has said.
  static Rect? lowestRect() {
    Rect? found;
    for (final mark in _marks) {
      if (!mark.mounted || mark._covered || !(mark._route?.isCurrent ?? true)) continue;
      final box = mark.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final y = box.localToGlobal(Offset.zero).dy;
      if (found == null || y > found.top) found = Rect.fromLTWH(mark._column?.left ?? 0, y, mark._column?.width ?? double.infinity, 0);
    }
    return found;
  }

  /// How far down the screen the header of the page in front ends, or null where no page has said.
  static double? lowest() => lowestRect()?.top;

  @override
  State<HeaderEnd> createState() => _HeaderEndState();
}

class _HeaderEndState extends State<HeaderEnd> {
  ModalRoute<dynamic>? _route;
  bool _covered = false;
  HeaderColumn? _column;

  // After the frame: this is called while building and painting, when listeners may not be told to rebuild.
  void _say() => WidgetsBinding.instance.addPostFrameCallback((_) => HeaderEnd.changed.value++);

  @override
  void initState() {
    super.initState();
    HeaderEnd._marks.add(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The page coming to the front or leaving it is a change of this, and so is its arriving.
    _route = ModalRoute.of(context);
    _covered = HeaderCover.of(context);
    _column = context.dependOnInheritedWidgetOfExactType<HeaderColumn>();
    _say();
  }

  @override
  void dispose() {
    HeaderEnd._marks.remove(this);
    _say();
    super.dispose();
  }

  // Told when it has moved up or down the screen (a row of chips came in over it, a line of words went): what
  // hangs under it follows.
  @override
  Widget build(BuildContext context) => _HeaderMark(onMoved: _say);
}

/// A line of no height that says when it has been drawn somewhere else down the screen than last time.
class _HeaderMark extends LeafRenderObjectWidget {
  const _HeaderMark({required this.onMoved});
  final VoidCallback onMoved;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHeaderMark(onMoved);

  @override
  void updateRenderObject(BuildContext context, _RenderHeaderMark mark) => mark.onMoved = onMoved;
}

/// The mark's render box: as wide as it is given and of no height, and it calls [onMoved] from paint when its place
/// down the screen is not what it was at the last paint.
class _RenderHeaderMark extends RenderBox {
  _RenderHeaderMark(this.onMoved);
  VoidCallback onMoved;
  double? _y;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => Size(constraints.hasBoundedWidth ? constraints.maxWidth : 0, 0);

  @override
  void paint(PaintingContext context, Offset offset) {
    // How far down the screen, which a page sliding in from the side does not change.
    final y = localToGlobal(Offset.zero).dy;
    if (y != _y) {
      _y = y;
      onMoved();
    }
  }
}

/// Where the messages not yet read begin, in a group chat (Matt, 2026-11-16: "Add a "new messages" divider like
/// discord has for all group chats across telegram signal and RCS"): a thin red line across, and a small red "New"
/// at its end. It marks where they began as the chat was opened, and stays there while it is open.
class NewMessagesDivider extends StatelessWidget {
  const NewMessagesDivider({super.key});

  static const red = Color(0xFFDD3A30);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      label: 'New messages',
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: t.space(2)),
        // Wavy like a ghost's hem, running on behind the tag (Matt, 2026-11-18: "Make the new chat marker wavy like a
        // ghost"; "make the new message more wavy and make the wave dissaper behind the tag that says new"). The wave is
        // measured from the tag, not from the far edge: it comes to the line's middle exactly at the tag's edge and
        // runs level under it, whatever the width (Matt, 2026-11-19: "the squiggle always ends in the middle of the
        // "new" tag i suggest starting the squiggle from that end so it's always lined up").
        child: Row(children: [
          Expanded(child: SizedBox(height: t.lenOf('1rem'), child: CustomPaint(painter: GhostHem(color: red, stroke: 2, tail: t.space(2))))),
          Container(
            padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: 1),
            decoration: BoxDecoration(color: red, borderRadius: BorderRadius.circular(t.radius('sm'))),
            child: ExcludeSemantics(child: Text('New', style: pageText(t, t.fontSize('xs'), weight: 'bold', color: const Color(0xFFFFFFFF), height: 1.3))),
          ),
        ]),
      ),
    );
  }
}

/// How many are unread, in a pill large enough to read at a glance (Matt, 2026-11-18: "The notification badges are too
/// small"): at least 1.375rem round, the count in 13-point bold, 99+ past ninety-nine; where no count is known, a dot
/// half as large. In [color], its words in whichever of black and white reads on it, or [ink].
class UnreadBadge extends StatelessWidget {
  const UnreadBadge({super.key, this.count, required this.color, this.ink, this.square = false, this.mentioned = false, this.compact = false});
  final bool compact;
  final int? count;
  final Color color;
  final Color? ink;

  /// Square corners, for Dial-Up's rows.
  final bool square;

  /// Something unread mentions the person: an "@" before the count, as other chat apps mark it (Matt, 2026-11-19:
  /// "Add mentions support to spaces and circles with the @user prefix").
  final bool mentioned;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final n = count;
    if ((n == null || n <= 0) && !mentioned) {
      final dot = t.lenOf(compact ? '0.5rem' : '0.75rem');
      return Container(width: dot, height: dot, decoration: BoxDecoration(color: color, shape: square ? BoxShape.rectangle : BoxShape.circle));
    }
    final side = t.lenOf(compact ? '1.0625rem' : '1.375rem');
    final words = ink ?? (color.computeLuminance() > 0.5 ? const Color(0xFF000000) : const Color(0xFFFFFFFF));
    return Container(
      constraints: BoxConstraints(minWidth: side, minHeight: side),
      padding: EdgeInsets.symmetric(horizontal: compact ? 4 : t.space(2) - 1),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, borderRadius: square ? null : BorderRadius.circular(side / 2)),
      child: Text('${mentioned ? '@' : ''}${n == null || n <= 0 ? '' : (n > 99 ? '99+' : '$n')}', semanticsLabel: mentioned ? 'Mentions you${n == null || n <= 0 ? '' : ', $n unread'}' : null, style: t.textAt(compact ? 10 : 13, weight: 'bold', height: 1.15, color: words)),
    );
  }
}

/// A ghost's hem as a line: a wave rising and falling as deep as it is drawn tall, drawn in [color]. It is measured
/// from its right end, so it always meets that end on its middle line, at the start of a wave, however wide it is;
/// whatever is cut short is at the left. [tail] carries it on level past the right edge, under what stands there (the
/// New tag), so the two join with no gap.
class GhostHem extends CustomPainter {
  const GhostHem({required this.color, this.stroke = 1.5, this.tail = 0});
  final Color color;
  final double stroke;
  final double tail;

  /// Half a wave's length for a line drawn [height] tall: as long as the wave is deep, and a little more, which is
  /// round and not a zigzag.
  static double halfWave(double height, double stroke) => math.max(1.5, height / 2 - stroke / 2) * 2.2;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    final depth = math.max(1.5, mid - stroke / 2);
    final half = halfWave(size.height, stroke);
    final path = Path()
      ..moveTo(size.width + tail, mid)
      ..lineTo(size.width, mid);
    var x = size.width;
    var up = true;
    while (x > -half) {
      final peak = up ? mid - depth : mid + depth;
      // A cubic whose handles sit level with the peak gives a sine's soft crest.
      path.cubicTo(x - half * 0.36, peak, x - half * 0.64, peak, x - half, mid);
      x -= half;
      up = !up;
    }
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, 0, size.width + tail, size.height));
    canvas.drawPath(path, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = stroke..strokeCap = StrokeCap.round..strokeJoin = StrokeJoin.round..isAntiAlias = true);
    canvas.restore();
  }

  @override
  bool shouldRepaint(GhostHem old) => old.color != color || old.stroke != stroke || old.tail != tail;
}

/// The app's logo: the white speech bubble with UP LINK cut out of it, on black, as the icon on the home screen has
/// it (assets/art/ghost-mark.png, cut from the icon by tool/app_icon.py, and named for the ghost the mark was until
/// 2026-11-27). Black in either theme, since the mark is white. The mark is wider than it is tall and fills four
/// fifths of the tile, as it does of the icon.
class GhostLogo extends StatelessWidget {
  const GhostLogo({super.key, this.size});

  /// Its side; 2.75rem where not said, which fills the box an empty screen gives its picture.
  final double? size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final side = size ?? t.lenOf('2.75rem');
    // In a look of its own (Sharp, and Uplink's packs Mist and Lamplight) the mark is the look's ink on its paper, in
    // its corners: the black tile was the one pure black on Mist's aqua page.
    // Uplink's, and Dial-Up's on its desktop, are the app's own black tile.
    final own = t.attrs['theme-preset'] != null && t.attrs['theme-preset'] != 'dialup';
    return Container(
      width: side,
      height: side,
      decoration: BoxDecoration(
        color: own ? t.color('app-paper-3') : const Color(0xFF000000),
        borderRadius: BorderRadius.circular(side * 0.27 * (own ? t.number('glacier-radius-scale').clamp(0.0, 1.0) : 1)),
        border: Border.all(color: t.color('app-rule')),
      ),
      alignment: Alignment.center,
      child: Image.asset('assets/art/ghost-mark.png', width: side * 0.8, height: side * 0.8, filterQuality: FilterQuality.medium, color: own ? t.color('app-ink') : null, colorBlendMode: own ? BlendMode.srcIn : null),
    );
  }
}

Widget chatTitleSurface(Tokens t, PressState state, Widget child) => GlacierFocusRing(
  visible: state.focused, radius: 8, offset: -2,
  child: Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(8),
      color: state.hovered || state.pressed ? t.color('app-paper-2') : null,
    ),
    child: child,
  ),
);

/// Solid buttons keep their shape, with a lighter response while pointing
/// than while held. Disabled controls never receive either state.
extension ButtonFeedback on PressState {
  double buttonOpacity([double held = .8]) => pressed ? held : hovered ? .92 : 1;

  Color bannerButton({bool solid = true}) => const Color(0xFFFFFFFF).withValues(
    alpha: solid ? buttonOpacity() : pressed ? .4 : hovered ? .3 : .2,
  );
}

/// Keep the full row clickable. Split the existing page gutter between the
/// highlight and its contents so headings, avatars and labels stay aligned.
Widget insetRow(Tokens t, PressState state, {required double vertical, bool raised = false, required Widget child}) {
  final side = t.space(4);
  final inset = math.min(6.0, side / 2);
  final gap = math.min(2.0, vertical / 2);
  final radius = t.radius('md');
  return Padding(
    padding: EdgeInsets.symmetric(horizontal: inset, vertical: gap),
    child: GlacierFocusRing(
      visible: state.focused, radius: radius, offset: -2,
      child: Container(
        decoration: BoxDecoration(
          color: state.pressed ? t.color('app-paper-3') : state.hovered ? t.color(raised ? 'app-paper-3' : 'glacier-hover') : null,
          borderRadius: BorderRadius.circular(radius),
        ),
        padding: EdgeInsets.symmetric(horizontal: side - inset, vertical: vertical - gap),
        child: child,
      ),
    ),
  );
}

/// A round icon button with the kit's press and focus ring; [label] is what a screen reader says. Under Dial-Up it
/// is that look's own button instead.
class IconTap extends StatelessWidget implements UsageLabeled {
  const IconTap({super.key, required this.icon, required this.label, required this.onPressed, this.mark, this.size = 20, this.color, this.filled = false, this.box});

  final Widget? mark;
  final LucideIcon icon;
  final String label;
  final VoidCallback? onPressed;
  final double size;
  final Color? color;

  /// Ink-filled disc with the icon in paper: the one main action on a screen (Send).
  final bool filled;

  /// The button's side; 2.75rem (a full touch target) by default.
  final double? box;

  /// What a press on it is called in usage events, where these are the app's own words (lib/analytics).
  @override
  String? get usageLabel => label;

  @override
  Widget build(BuildContext context) {
    final label = this.label.t;
    final t = context.tokens;
    final box = this.box ?? t.lenOf('2.75rem');
    // Dial-Up: the one main action (Send) is a raised button with its word on it; the composer's own buttons stand
    // up as raised squares (RetroIcons); every other is a flat tool button that sinks while held.
    if (isBevelChrome(t)) {
      if (filled) return DialupSendButton(onPressed: onPressed, label: DialupSendButton.wordFor(label), semanticLabel: label);
      if (RetroIcons.of(context)) return RetroButton(onPressed: onPressed, icon: mark == null ? icon : null, semanticLabel: label, padding: EdgeInsets.zero, child: mark);
      return DialupTool(icon: icon, mark: mark, label: label, onPressed: onPressed, size: size, color: color, box: box);
    }
    final motion = UiMotion.of(context);
    // A generous tap target can surround a smaller tool. Keep the wash inside
    // that target even in a tight header or at the edge of a banner.
    final side = filled ? box : math.min(box, size + 12);
    final corner = filled && t.graphite && icon != Lucide.send ? 7.0 : null;
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: label,
      builder: (context, state) {
        final off = onPressed == null;
        // A filled disc (Send) wears the app's accent: the bubble colour chosen everywhere (lib/accent.dart).
        // Off, it is grey with a grey icon, no colour at all until there is something to send (Matt, 2026-11-15: "on the
        // send button it should be gray with no colored icon until the message has text").
        final ink = filled ? (off ? t.color('app-ink-3') : t.color('app-on-accent')) : (color ?? t.color(state.pressed ? 'app-ink-3' : 'app-ink'));
        final Color? ground;
        if (filled) {
          final accent = t.color('app-accent');
          ground = off ? t.color('app-paper-3') : state.hovered && !state.pressed ? Color.lerp(accent, ink, .1) : accent;
        } else {
          ground = state.pressed ? t.color('app-paper-3') : state.hovered ? ink.withValues(alpha: .10) : null;
        }
        return SizedBox.square(
          dimension: box,
          child: Center(child: GlacierFocusRing(
            visible: state.focused,
            radius: corner,
            child: AnimatedScale(
              scale: motion != UiMotion.off && state.pressed ? .92 : 1,
              duration: motion.time(state.pressed ? 90 : 155),
              curve: motion.curve,
              child: Container(
                width: side,
                height: side,
                decoration: BoxDecoration(
                  shape: corner == null ? BoxShape.circle : BoxShape.rectangle,
                  borderRadius: corner == null ? null : BorderRadius.circular(corner),
                  color: ground,
                ),
                alignment: Alignment.center,
                child: Opacity(
                  opacity: off && !filled ? 0.4 : 1,
                  child: mark ?? (icon == Lucide.mic || icon == LucideMore.micOff
                      ? MotionCue(cue: Cue.swap, value: icon, ms: 180, child: AppIcon(icon, size: size, color: ink))
                      : AppIcon(icon, size: size, color: ink)),
                ),
              ),
            ),
          )),
        );
      },
    );
  }
}

/// The section colours of settings.css, one per person by their number, so a face keeps its colour everywhere.
const _hues = ['blue', 'purple', 'coral', 'green', 'amber', 'indigo', 'orange', 'cyan', 'rose', 'mint', 'magenta', 'slate'];

/// The colour's name for [address]: hashed from its last ten letters and digits, so a number written with or without
/// its spaces or country code's punctuation gets the same one.
String hueFor(String address) {
  final digits = address.replaceAll(RegExp(r'[^0-9a-zA-Z]'), '');
  final key = digits.length > 10 ? digits.substring(digits.length - 10) : digits;
  var h = 0;
  for (final c in key.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return _hues[h % _hues.length];
}

/// Up to two capitals for a face: the first letters of the first and last words that start with a letter. Empty for
/// a bare number, which gets the person icon.
String initials(String label) {
  final words = label.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty && RegExp(r'[A-Za-z]').hasMatch(w[0])).toList();
  if (words.isEmpty) return '';
  if (words.length == 1) return words[0][0].toUpperCase();
  return (words.first[0] + words.last[0]).toUpperCase();
}

/// A person's face: their contact photo, else their initials on their colour; a group is two faces overlapped.
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.people, this.size = 44, this.presence = true, this.badge, this.badgeRing, this.inSidebar = false});
  final List<Person> people;
  final double size;

  /// A face in the list of conversations (the sidebar), whose mark of how someone is is [dotInSidebarOn], not [dotOn].
  final bool inSidebar;

  /// The mark of the network a conversation is on (inboxMark), at the face's bottom corner. Where the face also wears
  /// how someone is, the mark sits behind that dot, a sliver showing, and slides out beside it while the pointer is on
  /// the face (Matt, 2026-12-04: "stack the logo behind the indicator if it shows and slide them out when hovering").
  final Widget? badge;

  /// The colour round [badge], the ground it sits on (the row's fill); the page's where null.
  final Color? badgeRing;

  /// A dot on its corner while the one person it shows is online on a network that says so (Telegram's), wherever
  /// the face is drawn (Matt, 2026-11-17: "to be able to tell if a friend is online on a given plaform anywhere the
  /// users avatar is shown"). Off for a face that is not someone's (a group's picture).
  final bool presence;

  /// How wide the mark of how someone is (online, away, busy) is on a face [face] across: a third smaller than the
  /// 0.45 of it, from 12 to 24, it was (Matt, 2026-12-04: "make the activity indicators twice as big", "go somewhere in
  /// between", then "too large for status ... decrease the size by 33%"), so 0.3 of it, then a quarter. Both were too
  /// small (Matt, 2026-12-06: "The status dots are too small ... make sure their size is relative to the avatar and
  /// scales on all", then "the dots in that screeshot are two times too small", choosing from pictures of both "B:
  /// everywhere"), so 0.58 of it, with no least or most: the mark grows and shrinks with every face. Your own face at
  /// the rail's foot and on your profile card wear it at the same share (lib/ui/profile_bubble.dart); a circle's
  /// members list a little less ([dotInListOn]).
  static double dotOn(double face) => face * 0.58;

  /// The mark in a circle's members list, a little smaller than [dotOn] (Matt, 2026-12-06: "make them a bit smaller
  /// than standard in the member list"), where a long column of them would otherwise speckle.
  static double dotInListOn(double face) => face * 0.36;

  /// The mark on a face in the list of conversations, smaller than [dotOn] (Matt, 2026-12-06: "the status dots look
  /// great in the member list now but in the sidebar they're just a bit large"): its faces are bigger than the members
  /// list's, so the same share read large there.
  static double dotInSidebarOn(double face) => face * 0.44;

  /// The mark on your own face at the rail's foot (lib/ui/profile_bubble.dart), well under [dotOn] (Matt, 2026-12-06:
  /// "the activity indicator is humungous on profiles and in the navigation rail"): alone at the foot of a narrow
  /// column, the share a list's faces wear read as a second face. Near its own 14 of old on the rail's face.
  static double dotInRailOn(double face) => face * 0.36;

  /// The mark on the big face of a profile card (yours, from the rail's foot), a third of it at most (the same day,
  /// the same words): the share a list's small faces need is a disc half the face on a card's big one.
  static double dotOnProfile(double face) => face * 0.3;

  /// Where a mark of [dot] sits on a face [face] across: at its corner, a sixth of it over the edge.
  static double dotAt(double face, double dot) => face * 0.02 - dot / 6;

  /// How wide the ring of the page's colour round a mark is, so it reads as cut into the face: 0.18 of the mark, never
  /// under a pixel.
  static double dotEdge(double dot) => math.max(1.0, dot * 0.18);

  @override
  Widget build(BuildContext context) {
    final face = _face(context);
    if (!presence || people.length != 1 || people.first.address.isEmpty) {
      return badge == null ? face : _FaceMarks(size: size, face: face, badge: badge, ring: badgeRing, inSidebar: inSidebar);
    }
    final address = people.first.address;
    return ListenableBuilder(
      listenable: Presence.changes,
      builder: (context, _) {
        final p = Presence.of(address);
        final shown = p != null && (p.online || p.busy || p.away);
        if (!shown && badge == null) return face;
        return _FaceMarks(size: size, face: face, presence: shown ? p : null, badge: badge, ring: badgeRing, inSidebar: inSidebar);
      },
    );
  }

  Widget _face(BuildContext context) {
    // Dial-Up: square, set into the page in a ring of the sunken bevel; a group is a picture of people in the first
    // person's colour, since overlapped squares read as a mistake and two halves of initials as one word.
    if (isBevelChrome(context.tokens)) {
      if (people.length > 1) {
        return DialupFace(
          size: size,
          child: GlacierScope(
            attrs: {'hue': hueFor(people.first.address)},
            child: Builder(builder: (context) {
              final t = context.tokens;
              return ColoredBox(color: settingsHueWash(t), child: Center(child: AppIcon(Lucide.users, size: size * 0.55, color: settingsHue(t))));
            }),
          ),
        );
      }
      return DialupFace(size: size, child: _Face(person: people.isEmpty ? const Person(address: '') : people.first, size: size, square: true));
    }
    if (people.length > 1) {
      final small = size * 0.68;
      return SizedBox.square(
        dimension: size,
        child: Stack(children: [
          PositionedDirectional(start: 0, top: 0, child: _Face(person: people[0], size: small)),
          PositionedDirectional(end: 0, bottom: 0, child: _Ringed(size: small, child: _Face(person: people[1], size: small))),
        ]),
      );
    }
    return _Face(person: people.isEmpty ? const Person(address: '') : people.first, size: size);
  }
}

/// A face in a ring of the page's colour, so the second face of a group stands clear of the one it overlaps.
class _Ringed extends StatelessWidget {
  const _Ringed({required this.size, required this.child});
  final double size;
  final Widget child;
  // The page's colour fills the ring too, so a face whose colour is see-through (initials on a hue wash) hides the face it overlaps.
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(shape: BoxShape.circle, color: context.tokens.color('glacier-bg'), border: Border.all(color: context.tokens.color('glacier-bg'), width: 2)),
        child: child,
      );
}

/// One person's face: their photo (a file, a web address, or a contact photo asked of the phone), and until it is
/// there or where there is none, their initials or the person icon on their colour.

/// A face's marks at its bottom corner (the end side: right, or left where the app is drawn right to left): how someone
/// is ([PresenceDot]) and the network a conversation is on ([Avatar.badge]). With both, the network's mark sits behind
/// the dot, a sliver of it showing toward the start, and slides out beside it while the pointer is on the face.
class _FaceMarks extends StatefulWidget {
  const _FaceMarks({required this.size, required this.face, this.presence, this.badge, this.ring, this.inSidebar = false});
  final bool inSidebar;
  final double size;
  final Widget face;
  final InboxPresence? presence;
  final Widget? badge;
  final Color? ring;

  @override
  State<_FaceMarks> createState() => _FaceMarksState();
}

class _FaceMarksState extends State<_FaceMarks> {
  bool _over = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final p = widget.presence;
    // The dot's middle a little in from the face's corner, reaching past it by a sixth of itself.
    final dot = widget.inSidebar ? Avatar.dotInSidebarOn(widget.size) : Avatar.dotOn(widget.size), at = Avatar.dotAt(widget.size, dot);
    final both = p != null && widget.badge != null;
    final logo = widget.badge == null
        ? null
        : Container(
            key: const ValueKey('face-network-mark'),
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(shape: BoxShape.circle, color: widget.ring ?? t.color('glacier-bg')),
            child: widget.badge,
          );
    final stack = Stack(clipBehavior: Clip.none, children: [
      widget.face,
      if (logo != null)
        AnimatedPositionedDirectional(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          // Alone, where it always sat; behind the dot, moved toward the start by a third of the dot, or by all of it
          // and a little more while the pointer is on the face.
          end: both ? at + (_over ? dot + 2 : dot / 3) : -3,
          bottom: both ? at : -3,
          child: logo,
        ),
      if (p != null) PositionedDirectional(end: at, bottom: at, child: PresenceDot(presence: p, size: dot)),
    ]);
    if (!both) return stack;
    return MouseRegion(
      onEnter: (_) => setState(() => _over = true),
      onExit: (_) => setState(() => _over = false),
      child: stack,
    );
  }
}

class _Face extends StatelessWidget {
  const _Face({required this.person, required this.size, this.square = false});
  final Person person;
  final double size;

  /// Dial-Up's: square, to fill its frame (DialupFace).
  final bool square;

  @override
  Widget build(BuildContext context) {
    // The Claude chat's face, and Claude's in it (lib/claude/claude_network.dart): its own mark, not a "C" (Matt,
    // 2026-12-10: "Claude does not show it's correct logo for the avatar image").
    if (person.address == 'local:local') return ClaudeFace(size: size, square: square, assistant: Assistant.local);
    if (person.address == 'codex:codex') return ClaudeFace(size: size, square: square, assistant: Assistant.codex);
    if (person.address == ClaudeNetwork.address) return ClaudeFace(size: size, square: square);
    return GlacierScope(
      attrs: {'hue': hueFor(person.address)},
      child: Builder(builder: (context) {
        final t = context.tokens;
        final letters = initials(person.name ?? '');
        final fallback = Container(
          width: size,
          height: size,
          decoration: BoxDecoration(shape: square ? BoxShape.rectangle : BoxShape.circle, color: settingsHueWash(t)),
          alignment: Alignment.center,
          child: letters.isEmpty
              ? AppIcon(Lucide.userRound, size: size * 0.5, color: settingsHue(t))
              : Text(letters, style: pageText(t, size * 0.38, weight: 'semibold', color: settingsHue(t))),
        );
        if (person.photo == null || Boned.within(context)) return fallback;
        // A picture of a chat on another network (lib/inbox): a file Telegram brought down, or Bluesky's address.
        final photo = person.photo!;
        Widget clip(Widget child) => square ? ClipRect(child: child) : ClipOval(child: child);
        if (photo.startsWith('/') || (PlatformInfo.isWindows && File(photo).isAbsolute)) {
          return clip(Image.file(File(photo), width: size, height: size, fit: BoxFit.cover, frameBuilder: SkeletonPicture.sized(size, size), cacheWidth: faceDecodeWidth(context, size), errorBuilder: (_, _, _) => fallback));
        }
        if (photo.startsWith('https://')) {
          return clip(Image.network(photo, width: size, height: size, fit: BoxFit.cover, frameBuilder: SkeletonPicture.sized(size, size), cacheWidth: faceDecodeWidth(context, size), errorBuilder: (_, _, _) => fallback));
        }
        // A friend's own picture, from their profile (UsernameChats.photos): as they have it now.
        if (photo.startsWith(UsernameChats.photoPrefix)) {
          final picture = Buddies.instance.byId(photo.substring(UsernameChats.photoPrefix.length))?.picture ?? '';
          final bytes = picture.isEmpty ? null : pictureBytes(picture);
          if (bytes == null) return fallback;
          return clip(Image.memory(bytes, width: size, height: size, fit: BoxFit.cover, frameBuilder: SkeletonPicture.sized(size, size), cacheWidth: faceDecodeWidth(context, size), errorBuilder: (_, _, _) => fallback));
        }
        return FutureBuilder<Uint8List?>(
          key: ValueKey(photo),
          future: Sms.instance.photo(photo),
          builder: (context, snap) {
            final bytes = snap.data;
            // Their picture is being read: the face's circle in bones, and their letters only where there is none.
            if (bytes == null) return snap.connectionState == ConnectionState.done ? fallback : clip(SizedBox.square(dimension: size, child: const SkeletonPicture()));
            return clip(Image.memory(bytes, width: size, height: size, fit: BoxFit.cover, frameBuilder: SkeletonPicture.sized(size, size), cacheWidth: faceDecodeWidth(context, size), errorBuilder: (_, _, _) => fallback));
          },
        );
      }),
    );
  }
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// Compact calendar interval for a digest, including both years across New Year.
String shortDateRange(DateTime from, DateTime until) {
  final years = from.year != until.year;
  final start = '${_months[from.month - 1]} ${from.day}';
  final end = '${_months[until.month - 1]} ${until.day}';
  if (years) return '$start, ${from.year} – $end, ${until.year}';
  return '$start – ${from.month == until.month ? until.day : end}';
}

/// The time of day on a twelve-hour clock: 9:05 AM.
String clock(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '$h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
}

/// Keep the message in place and announce its progress without adding a visible status line.
Widget messageOpacity({required bool sending, required Widget child, bool announce = true}) => Semantics(
      label: sending && announce ? 'Sending…'.t : null,
      child: Opacity(opacity: sending ? 0.6 : 1, child: child),
    );

/// A message's time (GMFB-96): the time alone today; from before today, its date beside it, "Dec 2 · 3:59 AM", with the
/// year when it is not this year's.
String messageWhen(DateTime d, [DateTime? now]) {
  now ??= DateTime.now();
  if (d.year == now.year && d.month == now.month && d.day == now.day) return clock(d);
  final date = '${_months[d.month - 1]} ${d.day}${d.year == now.year ? '' : ', ${d.year}'}';
  return '$date · ${clock(d)}';
}

/// A conversation's time in the list: the time today, the weekday this week, else the date.
String listWhen(DateTime d, [DateTime? now]) {
  now ??= DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final ago = today.difference(day).inDays;
  if (ago <= 0) return clock(d);
  if (ago == 1) return 'Yesterday';
  if (ago < 7) return _days[d.weekday - 1];
  if (d.year == now.year) return '${_months[d.month - 1]} ${d.day}';
  return '${d.month}/${d.day}/${d.year % 100}';
}

/// The heading over a day's messages in a conversation.
String dayHeading(DateTime d, [DateTime? now]) {
  now ??= DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final ago = today.difference(day).inDays;
  if (ago <= 0) return 'Today';
  if (ago == 1) return 'Yesterday';
  if (ago < 7) return _weekdays[d.weekday - 1];
  if (d.year == now.year) return '${_days[d.weekday - 1]}, ${_months[d.month - 1]} ${d.day}';
  return '${_months[d.month - 1]} ${d.day}, ${d.year}';
}

/// Opens a page from the right, as Ghost Keyboard's settings pages do. Under Dial-Up it simply appears, as the era's
/// windows did.
Future<T?> push<T>(BuildContext context, WidgetBuilder builder) => pushOn<T>(Navigator.of(context), context, builder);

/// [push], on [navigator]: for what is drawn over the app's pages and so has no navigator above it (the recording's
/// pill, lib/ui/recording_float.dart). [context] is only asked for the look.
Future<T?> pushOn<T>(NavigatorState navigator, BuildContext context, WidgetBuilder builder) {
  final still = isBevelChrome(context.tokens);
  return navigator.push<T>(
      PageRouteBuilder<T>(
        transitionDuration: still ? Duration.zero : const Duration(milliseconds: 260),
        reverseTransitionDuration: still ? Duration.zero : const Duration(milliseconds: 220),
        pageBuilder: (context, _, _) => builder(context),
        transitionsBuilder: (context, animation, _, child) => _PageSlide(animation: animation, child: child),
      ),
    );
}

/// A route has one animation for its lifetime. Own the directional
/// curve here so rebuilding a transition never adds a status listener.
class _PageSlide extends StatefulWidget {
  const _PageSlide({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  State<_PageSlide> createState() => _PageSlideState();
}

class _PageSlideState extends State<_PageSlide> {
  late final _curve = CurvedAnimation(parent: widget.animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
  late final _slide = Tween(begin: const Offset(1, 0), end: Offset.zero).animate(_curve);

  @override
  void dispose() {
    _curve.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SlideTransition(position: _slide, child: widget.child);
}

/// Only the name and subtitle open the header menu. Measure the title at
/// activation so resizing or toggling either sidebar keeps the menu aligned.
class ChatTitleMenu extends StatelessWidget {
  const ChatTitleMenu({super.key, required this.onOpen, this.onMenu, required this.child});
  final VoidCallback? onMenu;
  final ValueChanged<Offset> onOpen;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    void open() {
      final box = context.findRenderObject() as RenderBox;
      final overlay = Navigator.of(context, rootNavigator: true).overlay!.context.findRenderObject() as RenderBox;
      onOpen(overlay.globalToLocal(RightClick.point ?? box.localToGlobal(Offset(0, box.size.height + 4))));
    }
    return MenuTarget(open: onMenu ?? open, child: GlacierPressable(
      onPressed: open,
      builder: (context, state) => GlacierFocusRing(
        visible: state.focused,
        radius: 8,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: state.hovered || state.pressed ? t.color('app-paper-2') : null,
          ),
          child: child,
        ),
      ),
    ));
  }
}

/// Says [message] in a toast, on the toasts nearest above [context].
void toast(BuildContext context, String message, {GlacierToastTone tone = GlacierToastTone.neutral, GlacierToastAction? action}) {
  GlacierToast.of(context).toast(message: Text(message), tone: tone, action: action);
}

/// Desktop actions open at their button or pointer. Touch layouts retain the
/// sheet unless a caller explicitly supplies a position or a secondary click.
Future<void> showChoices(BuildContext context, {List<Choice> selectionExtras = const [], Offset? anchor, bool? anchorRight, bool profile = false, bool stagger = false, String? title, Widget? header, required List<Choice> choices, Widget Function(Widget sheet)? frame}) {
  final selection = RightClick.selected;
  final multiple = RightClick._multiple;
  final clicked = RightClick.take();
  if (selection != null && clicked != null && !profile) {
    choices = [
      copyChoice('Copy selection', selection),
      if (!multiple) ...choices else ...selectionExtras,
    ];
    title = null;
    header = null;
  }
  final desktop = context.tokens.desktopMenus;
  final point = anchor ?? RightClick.inOverlay(context, clicked);
  if (desktop || (point != null && frame == null && !isBevelChrome(context.tokens))) {
    final origin = _MenuOrigin.capture(context, point: point, anchorRight: anchorRight);
    return _pushMenu<void>(context, origin, (context) {
      if (desktop && (profile || frame != null)) {
        return SizedBox(
          width: context.tokens.lenOf('21.5rem'),
          child: _ChoiceSheet(stagger: false, title: title, header: header, choices: choices, frame: frame, anchored: true),
        );
      }
      return _ChoiceMenu(title: title, header: header, choices: choices);
    }, beside: desktop && profile);
  }
  return showPanel<void>(context, (_) => _ChoiceSheet(
    stagger: stagger, title: title, header: header, choices: choices, frame: frame,
  ));
}

/// Only a secondary click or menu key uses the full list. Keep the touch
/// layout and selection-specific commands on the ordinary choices path.
Future<void> showMessageChoices(BuildContext context, {
  String? title,
  MessageReactions? header,
  required List<List<Choice>> sections,
}) {
  final groups = sections.where((section) => section.isNotEmpty).toList();
  final choices = groups.expand((group) => group).toList();
  if (!RightClick.pending || RightClick.selected != null || (!context.tokens.desktopMenus && isBevelChrome(context.tokens))) {
    return showChoices(context, title: title, header: header, choices: choices);
  }
  final origin = _MenuOrigin.capture(context, point: RightClick.inOverlay(context, RightClick.take()));
  return _pushMenu<void>(context, origin, (_) => _ChoiceMenu(header: header, choices: choices, messageGroups: groups));
}

/// Forms need room for editing. Pickers and call controls belong beside their
/// trigger instead. Both use the original bottom sheet on touch layouts.
Future<T?> showPanel<T>(
  BuildContext context,
  WidgetBuilder builder, {
  bool popover = false,
  bool localOnTouch = false,
  bool dismissible = true,
  int slideMs = 220,
  Color? scrim,
}) {
  final touch = !context.tokens.desktopMenus;
  if (!touch && popover) {
    final point = RightClick.inOverlay(context, RightClick.take());
    return _pushMenu<T>(context, _MenuOrigin.capture(context, point: point), builder);
  }

  // Keep dialogs above the navigation pill. Touch pickers can belong to
  // the current chat navigator, which also receives the picker's result.
  final motion = UiMotion.of(context);
  return Navigator.of(context, rootNavigator: !touch || !localOnTouch).push<T>(PageRouteBuilder<T>(
    opaque: false,
    barrierDismissible: dismissible,
    barrierColor: scrim ?? context.tokens.sheetScrim,
    transitionDuration: motion.time(touch ? slideMs : 120),
    reverseTransitionDuration: motion.time(touch ? 180 : 90),
    pageBuilder: (context, _, _) => builder(context),
    transitionsBuilder: (context, a, _, child) {
      if (!touch) return FadeTransition(opacity: a, child: child);
      return SlideTransition(
        position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(a.drive(CurveTween(curve: Curves.easeOutCubic))),
        child: child,
      );
    },
  ));
}

Alignment panelAlignment(BuildContext context) => context.tokens.desktopMenus ? Alignment.center : Alignment.bottomCenter;

/// Pickers with a grid already manage their own scrolling.
class PopoverBody extends StatelessWidget {
  const PopoverBody({super.key, required this.child, this.scroll = false});
  final Widget child;
  final bool scroll;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (!t.desktopMenus) {
      return Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(3), 0, t.space(3), MediaQuery.paddingOf(context).bottom + t.space(3)),
          child: child,
        ),
      );
    }
    return Container(
      key: const ValueKey('action-popover'),
      width: t.lenOf('25rem'),
      clipBehavior: Clip.antiAlias,
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(t.radius('xl')),
        border: Border.all(color: t.color('app-rule'), width: t.len('glacier-hairline')),
      ),
      decoration: BoxDecoration(
        color: t.color('app-paper-2'),
        borderRadius: BorderRadius.circular(t.radius('xl')),
        boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 18, offset: Offset(0, 6))],
      ),
      child: scroll ? SingleChildScrollView(child: child) : child,
    );
  }
}

/// Explicit secondary clicks and ordinary button presses are tracked separately.
abstract final class RightClick {
  static Offset? _at;
  static String? _selectedText;
  static int? _selectedPointer;

  static bool _multiple = false;

  static void selecting(int pointer, String text, {required bool multiple}) {
    _multiple = multiple;
    _selectedPointer = pointer;
    _selectedText = text;
  }

  static Offset? get point => pending ? _at : null;

  /// Pointer positions are in window coordinates. Menus use the navigator's
  /// layout coordinates, below any title strip and inside the app scale.
  static Offset? inOverlay(BuildContext context, Offset? point) {
    if (point == null) return null;
    final overlay = Navigator.of(context, rootNavigator: true).overlay?.context.findRenderObject();
    return overlay is RenderBox ? overlay.globalToLocal(point) : point;
  }

  static String? get selected => pending ? _selectedText : null;
  static bool get pending => _at != null && _when != null &&
      DateTime.now().difference(_when!) <= const Duration(seconds: 2);

  /// Menu key and explicit secondary activations work even in isolated views.
  static void openAt(Offset point, VoidCallback open, {bool keyboard = false}) {
    if (keyboard) _selectedText = null;
    _at = point;
    _when = DateTime.now();
    open();
  }

  static Offset? _primary;
  static DateTime? _primaryWhen;

  /// Desktop popovers can be launched from a row as well as a standalone icon.
  /// A keyboard command must not reuse the previous pointer position.
  static Offset? recentPress(BuildContext context) {
    if (!context.tokens.desktopMenus || _primaryWhen == null ||
        DateTime.now().difference(_primaryWhen!) > const Duration(milliseconds: 850)) {
      return null;
    }
    return inOverlay(context, _primary);
  }

  static DateTime? _when;
  static bool _watching = false;

  /// Starts watching every press in the app; once is enough.
  static void watch() {
    if (_watching) return;
    _watching = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pressed);
    FocusManager.instance.addEarlyKeyEventHandler((event) {
      if (event is KeyDownEvent) {
        _primary = null;
        _at = null;
      }
      return KeyEventResult.ignored;
    });
  }

  static void _pressed(PointerEvent e) {
    if (e is! PointerDownEvent) return;
    if (e.pointer != _selectedPointer || e.buttons & kSecondaryMouseButton == 0) _selectedText = null;
    _selectedPointer = null;
    _primary = e.position;
    _primaryWhen = DateTime.now();
    if (e.kind == PointerDeviceKind.mouse && e.buttons & kSecondaryMouseButton != 0) {
      _at = e.position;
      _when = DateTime.now();
    } else {
      _at = null;
    }
  }

  /// Where the right click a menu is being asked for went down, once; null where the menu wasn't asked for by one just
  /// now.
  static Offset? take() {
    final at = _at, when = _when;
    _at = null;
    _selectedText = null;
    _multiple = false;
    if (at == null || when == null || DateTime.now().difference(when) > const Duration(seconds: 2)) return null;
    return at;
  }
}

Choice? jumpToLatest(ScrollController scroll) {
  if (!scroll.hasClients || scroll.offset <= 1) return null;
  return Choice('Jump to latest', Lucide.arrowDown, () {
    if (scroll.hasClients) scroll.jumpTo(0);
  });
}

Choice copyChoice(String label, String text) => Choice(label, Lucide.copy, () {
  Clipboard.setData(ClipboardData(text: text));
});

/// Embedded targets keep a path back to all the enclosing message's actions.
class MessageMenuScope extends InheritedWidget {
  const MessageMenuScope({super.key, required this.open, required super.child});
  final VoidCallback open;

  static Choice? more(BuildContext context) {
    final menu = context.getInheritedWidgetOfExactType<MessageMenuScope>();
    if (menu == null) return null;
    final anchor = RightClick.point;
    return Choice('Message actions', Lucide.ellipsis, () {
      if (!context.mounted) return;
      if (anchor == null) return menu.open();
      RightClick.openAt(anchor, menu.open);
    });
  }

  @override
  bool updateShouldNotify(MessageMenuScope old) => old.open != open;
}

void linkMenu(BuildContext context, String url, {VoidCallback? open, String? message}) {
  final copy = copyChoice('Copy link address', url);
  showChoices(context, selectionExtras: [copy], choices: [
    Choice('Open link', Lucide.externalLink, open ?? () => Sms.instance.openLink(url)),
    copy,
    if (message != null && message != url) copyChoice('Copy message', message),
    ?MessageMenuScope.more(context),
  ]);
}

bool menuKey(KeyEvent event) => event is KeyDownEvent &&
    (event.logicalKey == LogicalKeyboardKey.contextMenu ||
     (event.logicalKey == LogicalKeyboardKey.f10 && HardwareKeyboard.instance.isShiftPressed));

/// A secondary action independent of the primary click and touch recognizers.
/// A focusable child can use the context key without an extra tab stop.
class MenuTarget extends StatelessWidget {
  const MenuTarget({super.key, required this.child, required this.open, this.focusable = false, this.mouse = true});
  final Widget child;
  final VoidCallback? open;
  final bool focusable, mouse;

  @override
  Widget build(BuildContext context) {
    final action = open;
    if (action == null) return child;
    return Focus(
      skipTraversal: !focusable,
      onKeyEvent: (node, e) {
        if (!menuKey(e)) return KeyEventResult.ignored;
        RightClick.openAt(node.rect.bottomLeft, action, keyboard: true);
        return KeyEventResult.handled;
      },
      child: !mouse ? child : GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapUp: (d) => RightClick.openAt(d.globalPosition, action),
        child: child,
      ),
    );
  }
}

/// Hosted by EditableText's overlay. Its own toolbar owns dismissal.
Widget editingMenu(Offset at, List<Choice> choices, VoidCallback close, List<Choice> formats) =>
    _EditorMenu(at: at, choices: choices, close: close, formats: formats);

/// The editor keeps focus and its selected range while the toolbar is open.
/// Consume navigation before the field can interpret Enter as Send.
class _EditorMenu extends StatefulWidget {
  const _EditorMenu({required this.at, required this.choices, required this.close, required this.formats});
  final List<Choice> formats;
  final Offset at;
  final List<Choice> choices;
  final VoidCallback close;

  @override
  State<_EditorMenu> createState() => _EditorMenuState();
}

class _EditorMenuState extends State<_EditorMenu> {
  int _index = -1;
  bool _formatting = false;

  void _toggleFormat() => setState(() {
    _formatting = !_formatting;
    _index = -1;
  });

  late final _format = Choice('Format', Lucide.chevronRight, _toggleFormat);
  late final _back = Choice('Back', Lucide.chevronLeft, _toggleFormat);
  List<Choice> get _items => _formatting
      ? [...widget.formats, _back]
      : [...widget.choices, if (widget.formats.isNotEmpty) _format];

  void _choose(Choice item) {
    if (item != _format && item != _back) widget.close();
    item.onPress();
  }

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_key);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_key);
    super.dispose();
  }

  KeyEventResult _key(KeyEvent event) {
    if (event is KeyUpEvent || !mounted) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final items = _items;
    final count = items.length;
    if (key == LogicalKeyboardKey.arrowLeft && _formatting ||
        key == LogicalKeyboardKey.arrowRight && !_formatting && _index == count - 1 && widget.formats.isNotEmpty) {
      _toggleFormat();
    } else if (key == LogicalKeyboardKey.escape) {
      widget.close();
    } else if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
      final down = key == LogicalKeyboardKey.arrowDown;
      setState(() => _index = _index < 0 ? (down ? 0 : count - 1) : (_index + (down ? 1 : -1)) % count);
    } else if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (_index >= 0 && _index < count) {
        _choose(items[_index]);
      } else {
        widget.close();
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    return CustomSingleChildLayout(
      delegate: _MenuAt(_MenuOrigin(overlay.globalToLocal(widget.at)), context.tokens.space(2), _menuInsets(context)),
      child: _ChoiceMenu(choices: _items, close: widget.close, active: _index, choose: _choose),
    );
  }
}

/// Scrollable rows shared by the action menu and the text editor.
class _ChoiceMenu extends StatelessWidget implements UsagePage {
  const _ChoiceMenu({this.title, this.header, required this.choices, this.close, this.active = -1, this.choose, this.messageGroups});
  final List<List<Choice>>? messageGroups;
  final ValueChanged<Choice>? choose;
  final int active;
  final VoidCallback? close;
  final String? title;
  final Widget? header;
  final List<Choice> choices;

  @override
  String get usagePage => Analytics.instance.named('menu', title);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    void dismiss() => close != null ? close!() : Navigator.of(context).pop();
    // Embedded controls such as a screen picker or safety number need more
    // room than a list of commands. The overlay still bounds narrow windows.
    final width = t.lenOf(header != null && t.desktopMenus ? '25rem' : '18rem');
    final initial = choices.where((c) => c.selected == true).firstOrNull ?? choices.firstOrNull;
    final groups = messageGroups;
    // An edited message may already use "Show original" for its edit history.
    final hasHistory = groups != null && choices.any((c) => c.label == 'Show original');
    Widget row(int _, Choice c) {
      final label = groups != null && !hasHistory && c.label == 'Show untranslated' ? 'Show original'.t : c.label.t;
      return UsageName(c.label, child: GlacierPressable(
        key: ValueKey('choice-${c.label}'),
        selected: c.selected,
        autofocus: close == null && identical(c, initial),
        onPressed: () {
          if (choose != null) return choose!(c);
          dismiss();
          c.onPress();
        },
        semanticLabel: label,
        builder: (context, state) {
          if (groups != null) {
            return messageActionRow(t, state, label, icon: c.icon, mark: c.mark, hint: c.hint?.t,
              danger: c.danger, tip: c is StardustTipChoice);
          }
          final ink = c.danger ? t.danger : t.color('app-ink');
          return Container(
            margin: EdgeInsets.symmetric(horizontal: t.space(1)),
            padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(1) + 2),
            decoration: BoxDecoration(color: state.focused || state.hovered || state.pressed || (active >= 0 && active < choices.length && identical(c, choices[active])) ? t.color('app-paper-3') : null, borderRadius: BorderRadius.circular(t.radius('md'))),
            child: Row(children: [
              c.mark ?? AppIcon(c.icon, size: 16, color: ink),
              SizedBox(width: t.space(2)),
              Flexible(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(label, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: ink)),
                  if (c.hint != null) Text(c.hint!.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
                ]),
              ),
            ]),
          );
        },
      ));
    }

    final menu = groups != null ? MessageActionList(
      reactions: header as MessageReactions?,
      hasReminders: choices.any((c) => c.reminderAt != null),
      sections: [for (final group in groups) choiceRows(group, dismiss, row).toList()],
    ) : ConstrainedBox(
      constraints: BoxConstraints(minWidth: t.lenOf('12rem'), maxWidth: width),
      child: Container(
        key: const ValueKey('choice-menu'),
        decoration: BoxDecoration(
          color: t.color('app-paper-2'),
          borderRadius: BorderRadius.circular(t.radius('lg')),
          border: Border.all(color: t.color('app-rule'), width: t.len('glacier-hairline')),
          boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 18, offset: Offset(0, 6))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(t.radius('lg')),
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(vertical: t.space(1)),
            child: IntrinsicWidth(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (title != null)
                  Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(1), t.space(3), t.space(1)),
                    child: Text(title!.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'), height: 1.35)),
                  ),
                // Reaction rows may contain a horizontal viewport. Give it
                // a width before IntrinsicWidth measures the other choices.
                if (header != null) SizedBox(width: width, child: header),
                ...choiceRows(choices, dismiss, row),
              ]),
            ),
          ),
        ),
      ),
    );
    return FocusTraversalGroup(
      child: Focus(
        skipTraversal: true,
        onKeyEvent: (node, e) {
          if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
          final key = e.logicalKey;
          if (key == LogicalKeyboardKey.escape) {
            dismiss();
          } else if (key == LogicalKeyboardKey.arrowDown) {
            FocusManager.instance.primaryFocus?.nextFocus();
          } else if (key == LogicalKeyboardKey.arrowUp) {
            FocusManager.instance.primaryFocus?.previousFocus();
          } else {
            return KeyEventResult.ignored;
          }
          return KeyEventResult.handled;
        },
        child: menu,
      ),
    );
  }
}

EdgeInsets _menuInsets(BuildContext context) => MediaQuery.paddingOf(context) + MediaQuery.viewInsetsOf(context);

/// Take the measurements before pushing a route changes the current focus.
class _MenuOrigin {
  const _MenuOrigin(this.point, {this.control, this.alignRight = false});
  final Offset? point;
  final Rect? control;
  final bool alignRight;

  factory _MenuOrigin.capture(BuildContext context, {Offset? point, bool? anchorRight}) {
    if (point != null) return _MenuOrigin(point, alignRight: anchorRight ?? false);
    final recent = RightClick.recentPress(context);
    final focus = FocusManager.instance.primaryFocus;
    final button = GlacierPressable.activating ?? (recent == null && focus is! FocusScopeNode ? focus?.context : null);
    final box = button != null && button.mounted ? button.findRenderObject() : null;
    if (box is RenderBox && box.attached && box.hasSize && !box.size.isEmpty) {
      final rect = Rect.fromPoints(
        RightClick.inOverlay(context, box.localToGlobal(Offset.zero))!,
        RightClick.inOverlay(context, box.localToGlobal(box.size.bottomRight(Offset.zero)))!,
      );
      // Align the trailing edges so header menus open into their own pane.
      final right = anchorRight ?? (Directionality.of(context) == TextDirection.ltr);
      return _MenuOrigin(right ? rect.bottomRight : rect.bottomLeft, control: rect, alignRight: right);
    }
    return _MenuOrigin(recent, alignRight: anchorRight ?? false);
  }
}

Future<T?> _pushMenu<T>(BuildContext context, _MenuOrigin origin, WidgetBuilder builder, {bool beside = false}) {
  final still = context.tokens.graphite || UiMotion.of(context) == UiMotion.off;
  return Navigator.of(context, rootNavigator: true).push<T>(PageRouteBuilder<T>(
    opaque: false,
    barrierDismissible: true,
    barrierColor: const Color(0x00000000),
    transitionDuration: still ? Duration.zero : const Duration(milliseconds: 120),
    reverseTransitionDuration: still ? Duration.zero : const Duration(milliseconds: 90),
    pageBuilder: (context, _, _) => CustomSingleChildLayout(
      delegate: _MenuAt(origin, context.tokens.space(2), _menuInsets(context), beside: beside),
      child: builder(context),
    ),
    transitionsBuilder: (context, a, _, child) => FadeTransition(opacity: a, child: child),
  ));
}

/// A button menu opens below its trigger and flips above when necessary.
/// A pointer menu opens at the pointer. Both stay inside the root overlay.
class _MenuAt extends SingleChildLayoutDelegate {
  _MenuAt(this.origin, this.edge, this.insets, {this.beside = false});
  final _MenuOrigin origin;
  final double edge;
  final EdgeInsets insets;
  final bool beside;
  static const gap = 5.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final available = BoxConstraints.loose(constraints.biggest).deflate(insets + EdgeInsets.all(edge));
    final control = origin.control;
    if (control == null || beside) return available;
    final above = control.top - insets.top;
    final below = constraints.maxHeight - insets.bottom - control.bottom;
    final room = math.max(above, below) - edge - gap;
    // In very short windows overlap the trigger instead of clipping the controls.
    return room >= 120 && room < available.maxHeight ? available.copyWith(maxHeight: room) : available;
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    final area = insets.deflateRect(Offset.zero & size).deflate(edge);
    final at = origin.point;
    if (at == null) return area.center - child.center(Offset.zero);
    final control = origin.control;
    final side = beside ? 28.0 : 0.0;
    var x = origin.alignRight ? at.dx - child.width - side : at.dx + side;
    if (x + child.width > area.right) x = (control?.right ?? at.dx) - child.width - side;
    if (x < area.left && origin.alignRight) x = (control?.left ?? at.dx) + side;
    var y = at.dy + (beside ? -26 : control == null ? 0 : gap);
    if (y + child.height > area.bottom + 0.001 && !beside) {
      final above = control == null ? at.dy : control.top - gap;
      if (above - area.top > area.bottom - y) y = above - child.height;
    }
    return Offset(
      x.clamp(area.left, math.max(area.left, area.right - child.width)),
      y.clamp(area.top, math.max(area.top, area.bottom - child.height)),
    );
  }

  @override
  bool shouldRelayout(_MenuAt old) => old.origin != origin || old.edge != edge || old.beside != beside || old.insets != insets;
}

/// One row of [showChoices]: its words, its icon, and what pressing it does; [danger] draws it as something that
/// removes or can't be undone.
class Choice {
  const Choice(this.label, this.icon, this.onPress, {this.danger = false, this.mark, this.hint, this.reminderAt, this.selected});
  final String label;
  final LucideIcon icon;
  final VoidCallback onPress;
  final bool danger;

  /// The current option receives keyboard focus. Commands have no selection.
  final bool? selected;

  /// Drawn in the icon's place: a network's own mark (lib/ui/contacts.dart's "Message … with").
  final Widget? mark;

  /// A second line under the label.
  final String? hint;

  /// Present only for a follow-up time offered by a message plugin.
  final DateTime? reminderAt;
}

class StardustTipChoice extends Choice {
  const StardustTipChoice(VoidCallback onPress)
      : super('Tip stardust', Lucide.sparkles, onPress, mark: const StardustIcon(), hint: 'A tip for this message');
}

/// Keep consecutive reminder choices together wherever a message menu opens.
/// Each button still runs its own plugin action with the original timestamp.
Iterable<Widget> choiceRows(Iterable<Choice> choices, VoidCallback close, Widget Function(int, Choice) row) sync* {
  var times = <Choice>[];
  for (final (i, choice) in choices.indexed) {
    if (choice.reminderAt != null) {
      times.add(choice);
      continue;
    }
    if (times.isNotEmpty) {
      yield _ReminderTimes(times, close);
      times = [];
    }
    yield row(i, choice);
  }
  if (times.isNotEmpty) yield _ReminderTimes(times, close);
}

class _ReminderTimes extends StatelessWidget {
  const _ReminderTimes(this.times, this.close);
  final List<Choice> times;
  final VoidCallback close;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final use24 = MediaQuery.alwaysUse24HourFormatOf(context);
    final ink = t.color('app-ink');
    final heading = 'Remind me'.t;
    Widget button(Choice choice) {
      final at = choice.reminderAt!.toLocal();
      final date = DateTime(at.year, at.month, at.day);
      final day = date == today ? 'Today'.t : date == tomorrow ? 'Tomorrow'.t : '${_months[at.month - 1]} ${at.day}';
      final time = use24 ? '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}' : clock(at);
      return UsageName(choice.label, child: GlacierPressable(
        key: ValueKey('choice-${choice.label}'),
        semanticLabel: '$heading, $day, $time',
        onPressed: () {
          close();
          choice.onPress();
        },
        builder: (context, state) => GlacierFocusRing(
          visible: state.focused,
          radius: t.radius('md'),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: EdgeInsets.all(t.space(1)),
            decoration: BoxDecoration(
              color: state.pressed || state.hovered ? t.chosenWash : t.color('app-paper-3'),
              borderRadius: BorderRadius.circular(t.radius('md')),
            ),
            child: ExcludeSemantics(child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(day, textAlign: TextAlign.center, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2'))),
              Text(time, textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)),
            ])),
          ),
        ),
      ));
    }

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          AppIcon(Lucide.bell, size: 16, color: ink),
          SizedBox(width: t.space(2)),
          Flexible(child: Text(heading, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: ink))),
        ]),
        SizedBox(height: t.space(2)),
        // Size the targets with the text so they wrap together on narrow screens.
        SizedBox(width: t.lenOf('18rem'), child: Wrap(spacing: t.space(1), runSpacing: t.space(1), children: [
          for (final c in times)
            SizedBox(width: MediaQuery.textScalerOf(context).scale(t.lenOf('5rem')), child: button(c)),
        ])),
      ]),
    );
  }
}

/// The sheet [showChoices] raises: a title or a header of its own, then the choices; a window of its own under
/// Dial-Up.
class _ChoiceSheet extends StatelessWidget implements UsagePage {
  const _ChoiceSheet({this.title, this.header, required this.choices, required this.stagger, this.frame, this.anchored = false});
  final bool anchored;
  final bool stagger;
  final String? title;
  final Widget? header;
  final List<Choice> choices;

  /// Round the whole sheet, outside its rounded edge, so what it draws past the edge is seen ([showChoices]).
  final Widget Function(Widget sheet)? frame;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => Analytics.instance.named('menu', title);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final pad = MediaQuery.paddingOf(context);
    if (isBevelChrome(t)) return _dialup(context, t, pad);
    Widget entry(int i, Widget child) => stagger ? MotionCue(delay: 30 * i, ms: 150, child: child) : child;
    return Align(
      alignment: Alignment.bottomCenter,
      heightFactor: anchored ? 1 : null,
      child: Padding(
        padding: anchored ? EdgeInsets.zero : EdgeInsetsDirectional.fromSTEB(t.space(3), 0, t.space(3), pad.bottom + t.space(3)),
        // A sheet's width, where the window is wider than a phone: not a band across the whole of it.
        // And no taller than the screen: a long list of choices scrolls inside the sheet.
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: t.lenOf('30rem'), maxHeight: MediaQuery.sizeOf(context).height - pad.top - pad.bottom - t.space(8)), child: (frame ?? (sheet) => sheet)(ClipRRect(
          borderRadius: BorderRadius.circular(t.radius(anchored ? 'lg' : 'xl')),
          child: ColoredBox(
            color: t.color('app-paper-2'),
            child: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (title != null)
                  Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(4), t.space(4), t.space(2)),
                    // A message's own words are cut short by whoever asks; what a sheet explains is said whole.
                    child: Text(title!.t, maxLines: 14, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'), height: 1.4)),
                  ),
                ?header,
                ...choiceRows(choices, () => Navigator.of(context).pop(), (i, c) =>
                  entry(i, UsageName(c.label, child: GlacierPressable(
                      onPressed: () {
                        Navigator.of(context).pop();
                        c.onPress();
                      },
                      builder: (context, state) {
                        final ink = c.danger ? t.danger : t.color('app-ink');
                        return ColoredBox(
                          color: state.pressed ? t.color('app-paper-3') : const Color(0x00000000),
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(3)),
                            child: Row(children: [
                              c.mark ?? AppIcon(c.icon, size: 20, color: ink),
                              SizedBox(width: t.space(3)),
                              // A long line wraps rather than running off the sheet.
                              Flexible(
                                child: c.hint == null
                                    ? Text(c.label.t, style: pageText(t, t.fontSize('md'), weight: 'medium', color: ink))
                                    : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                                        Text(c.label.t, style: pageText(t, t.fontSize('md'), weight: 'medium', color: ink)),
                                        Text(c.hint!.t, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
                                      ]),
                              ),
                            ]),
                          ),
                        );
                      },
                    )))),
                // Room at the foot for a frame's fittings there, clear of the last choice.
                if (!anchored) SizedBox(height: frame == null ? t.space(2) : t.space(5)),
              ],
            )),
          ),
        ))),
      ),
    );
  }

  /// Dial-Up's: the era's pop-up menu, a silver panel in a raised frame, each choice a row the height of a finger
  /// that turns navy with white words while pressed. The words are the window's black, a dangerous one red.
  Widget _dialup(BuildContext context, Tokens t, EdgeInsets pad) {
    final c = DialupColors.of(t);
    return Align(
      alignment: Alignment.bottomCenter,
      heightFactor: anchored ? 1 : null,
      child: Padding(
        padding: anchored ? EdgeInsets.zero : EdgeInsetsDirectional.fromSTEB(t.space(3), 0, t.space(3), pad.bottom + t.space(3)),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: t.lenOf('30rem'), maxHeight: MediaQuery.sizeOf(context).height - pad.top - pad.bottom - t.space(8)),
          child: (frame ?? (sheet) => sheet)(Bevel(
            padding: const EdgeInsets.all(2),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (title != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 10, 6),
                    child: Text(title!.t, maxLines: 14, overflow: TextOverflow.ellipsis, style: pageText(t, 14, color: c.onChrome, height: 1.35)),
                  ),
                if (title != null) _etch(c),
                ?header,
                ...choiceRows(choices, () => Navigator.of(context).pop(), (_, choice) =>
                  UsageName(choice.label, child: GlacierPressable(
                    onPressed: () {
                      Navigator.of(context).pop();
                      choice.onPress();
                    },
                    builder: (context, state) {
                      final ink = state.pressed ? c.onHighlight : (choice.danger ? t.danger : c.onChrome);
                      return ColoredBox(
                        color: state.pressed ? c.highlight : const Color(0x00000000),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 44),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            child: Row(children: [
                              choice.mark ?? AppIcon(choice.icon, size: 18, color: ink, wash: false),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                                  Text(choice.label.t, style: pageText(t, 16, color: ink)),
                                  if (choice.hint != null) Text(choice.hint!.t, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, 13, color: state.pressed ? c.onHighlight : c.inkSoft)),
                                ]),
                              ),
                            ]),
                          ),
                        ),
                      );
                    },
                  ))),
              ]),
            ),
          )),
        ),
      ),
    );
  }

  /// The era's etched line between a menu's parts: grey over white.
  static Widget _etch(DialupColors c) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
        child: Column(children: [SizedBox(height: 1, child: ColoredBox(color: c.shadow)), SizedBox(height: 1, child: ColoredBox(color: c.hi))]),
      );
}


/// Opens satellite.im's docs at [page] ("pairing", "discord"; the docs' home where empty) in the browser (Matt, 2026-11-19:
/// "Spend time creating a /docs/ page on ghost messaging", linked "In the app": Settings › About and a "?" on screens
/// that need it).
void openDocs([String page = '']) => Sms.instance.openLink('$siteUrl/docs/${page.isEmpty ? '' : '$page/'}');

/// The "?" in a screen's header that opens its page in the docs ([openDocs]).
Widget docsButton(String page, {String label = 'Help with this'}) => IconTap(icon: Lucide.info, label: label, onPressed: () => openDocs(page));


/// The mark on a face for how someone is (GMFB-34): green online, a red disc with a bar for Busy, a solid amber dot for
/// Away, each ringed in the page's colour.
class PresenceDot extends StatelessWidget {
  const PresenceDot({super.key, required this.presence, required this.size});
  final InboxPresence presence;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final p = presence;
    final ring = t.color('glacier-bg');
    final edge = Avatar.dotEdge(size);
    final (colour, label) = p.busy
        ? (const Color(0xFFED4245), 'Busy')
        : p.online
            ? (const Color(0xFF34C759), 'Online on ${p.network}')
            : (const Color(0xFFF0B232), 'Away');
    return Semantics(
      label: label,
      child: Container(
        key: ValueKey('presence-${p.busy ? 'busy' : p.online ? 'online' : 'away'}'),
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(shape: BoxShape.circle, color: colour, border: Border.all(color: ring, width: edge)),
        child: p.busy
            ? Center(child: Container(width: size * 0.42, height: (size * 0.14).clamp(1.5, 3.0), decoration: BoxDecoration(color: ring, borderRadius: BorderRadius.circular(2))))
            : null,
      ),
    );
  }
}
