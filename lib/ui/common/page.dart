import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../analytics/analytics.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../boned.dart';
import '../dialup/dialup.dart';
import '../window_chrome.dart';

import 'buttons.dart';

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
