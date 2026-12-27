/// A circle drawn as its list, the one way a circle is drawn: its face, name and who is on at the top,
/// then its spaces under their headings, each with its kind's mark in the kind's colour, a line of what is going on in
/// it (who is talking, how many files, the newest message), its unread count, and New space at the foot.
///
/// It is the circle's sidebar on a computer and an unfolded Fold, and the whole page on a phone, where a space opens
/// over it ([CircleView.wide] says which). It draws in every look (lib/appearance/looks.dart), Dial-Up's bevels among them, light
/// and dark, through the app's tokens.
library;

import '../shell/sidebar_typing.dart';
import '../motion/fold.dart' show FoldMark;
import '../motion/motion.dart';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:glacier/glacier.dart';
import '../chat/thread_aside.dart' show threadMenu;
import '../people/profile_card.dart' show showProfile, ProfileSubject;
import '../common/boned.dart';
import '../chat/skeleton.dart' show SkeletonPicture;

import '../look/interaction_motion.dart';
import '../../kit/gradient_fill.dart';
import '../../kit/graphite.dart';
import '../../agents/agent.dart' show SpaceAgentMode;
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../circles/circle.dart';
import '../../files/files_store.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_type.dart';
import '../../sms.dart' show Person, Sms;
import '../../voice/channels.dart' show SpaceThreadEntry, Voice;
import '../../voice/spotify.dart' show SpotifyMusic;
import '../../voice/voice.dart';
import '../common/common.dart';
import '../look/decorative_motion.dart';
import '../spaces/community_dashboard.dart';
import '../dialup/bevel.dart';
import '../dialup/parts.dart' show voiceCorner;
import '../../files/ui/held_picture.dart' show HeldPicture;
import '../chat/flat_line.dart' show pictureOfSpace;
import '../calls/hangout_screen.dart' show SpacePicture;
import '../look/ripple_avatar.dart';
import '../shell/sidebar_group_folding.dart';
import '../shell/sidebar_voice.dart';
import '../spaces/sidebar_space.dart';
import '../inbox/spotify_panel.dart' show SongCover;
import '../shell/shell.dart';
import '../shell/sidebar_thread.dart';
import '../../l10n/words.dart';
import 'blend_ui.dart' show BlendBadge;
import 'circle_drag.dart';
import 'circle_face.dart';
import 'circle_view.dart';
import 'circle_paid.dart' show MyAccessLink;
import '../../kit/picture_decode.dart';
import '../calls/watched.dart';

/// [view] as the circle's page: [CirclePage] round its [CircleSpaceList].
class CircleList extends StatelessWidget {
  const CircleList({super.key, required this.view, this.list});
  final CircleView view;

  /// Its list, where it follows by itself what is said in the spaces (CircleScreen): nothing of that is in the header.
  final Widget? list;

  @override
  Widget build(BuildContext context) => CirclePage(view: view, body: list ?? CircleSpaceList(view: view));
}

/// A circle's page: the way back, its face and name (a press opens its menu), Invite and its settings, and [body]
/// under them. Dial-Up's
/// window draws its own title bar from it.
class CirclePage extends StatefulWidget {
  const CirclePage({super.key, required this.view, required this.body});
  final CircleView view;
  final Widget body;

  @override
  State<CirclePage> createState() => _CirclePageState();
}

class _CirclePageState extends State<CirclePage> {
  /// How far the list under the header is scrolled: the banner gives up that much of its height below the header,
  /// as it goes.
  final _scrolled = ValueNotifier<double>(0);
  final _title = GlobalKey();

  void _openMenu() {
    final view = widget.view;
    if (RightClick.pending) return view.onMenu();
    final box = _title.currentContext?.findRenderObject();
    final openAt = view.onMenuAt;
    if (openAt == null || box is! RenderBox || !box.hasSize) {
      return view.onMenu();
    }
    // A desktop window can have chrome above the root navigator. Measure in
    // that overlay, including the banner's current collapsed position.
    final overlay = Navigator.of(context, rootNavigator: true).overlay!.context.findRenderObject() as RenderBox;
    final end = Directionality.of(context) == TextDirection.ltr ? box.size.width : 0.0;
    openAt(box.localToGlobal(Offset(end, box.size.height + 4), ancestor: overlay));
  }

  @override
  void dispose() {
    _scrolled.dispose();
    super.dispose();
  }

  // Never below zero: an overscroll past the top is not a scroll.
  void _follow(ScrollMetrics m) => _scrolled.value = m.pixels.clamp(0, double.infinity);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if ((t.spaceTree || t.attrs['platform'] == 'desktop') && !isBevelChrome(t)) {
      // Resizing the viewport from a scroll notification changes its scroll
      // limit. Near the end of a short list this repeatedly corrects the
      // position in alternating directions. Lay out both in one viewport.
      final fixed = MediaQuery.paddingOf(context).top + t.space(2) + 2 + GhostPage.barOf(t);
      final extra = t.space(2) * 2;
      return ColoredBox(
        color: t.color('glacier-bg'),
        child: _CircleHeaderScope(
          header: _CircleHeader(
            minExtent: fixed + extra,
            maxExtent: fixed + math.max(extra, t.lenOf('5rem')),
            buildAt: (context, offset) => _page(context, const SizedBox.shrink(), offset),
          ),
          child: widget.body,
        ),
      );
    }
    // Made once: the list keeps its place while the header above it changes height. The list's own scrolling (not a
    // row's, nor a sideways one inside it), and where it is put back without scrolling: a short list snaps back to its
    // top as the header grows or shrinks, and the banner would have stayed as small as it was.
    final body = NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) {
        if (n.depth == 0 && n.metrics.axis == Axis.vertical) _follow(n.metrics);
        return false;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.depth == 0 && n.metrics.axis == Axis.vertical) _follow(n.metrics);
          return false;
        },
        child: widget.body,
      ),
    );
    return ValueListenableBuilder<double>(valueListenable: _scrolled, builder: (context, scrolled, _) => _page(context, body, scrolled));
  }

  Widget _page(BuildContext context, Widget body, double scrolled) {
    final view = widget.view;
    final t = context.tokens;
    final c = view.circle;
    final live = core.circleLiveCount([for (final s in view.live) s.inVoice.length]);
    // Over its banner's picture the header is white, shaded so it reads on any picture; over its colour, the page's ink.
    final pictured = !isBevelChrome(t) && c.banner != null;
    final ink = pictured ? const Color(0xFFFFFFFF) : t.color('app-ink');
    final ink2 = pictured ? const Color(0xE6FFFFFF) : t.color('app-ink-3');
    const shade = [Shadow(color: Color(0x99000000), blurRadius: 6)];
    final line = view.loadingSpaces ? 'Loading spaces…'.t : [
      if (view.online > 0) '${view.online} on now',
      if (live > 0) '$live talking',
    ].join(' · ');
    return GhostPage(
      title: c.name,
      subtitle: line.isEmpty ? null : line,
      onTitle: _openMenu,
      onBack: view.onBack,
      titleLeading: TitleBarMark(icon: circleIconOf(c.icon), child: CircleFace.of(c, size: 18)),
      titleWidget: GlacierPressable(
        onPressed: _openMenu,
        onLongPress: view.onMenu,
        semanticLabel: [c.name, if (line.isNotEmpty) line, 'options'].join(', '),
        builder: (context, state) => t.spaceTree
            ? TreeTitle(c.name, line, key: _title, pictured: pictured, highlighted: state.pressed)
            : Row(children: [
          // Larger beside its name.
          // As the bar is tall less a margin, so it sits inside the banner wherever the bar is shorter (the Mac's).
          Lands(id: Places.circle(c.seed), child: CircleFace.of(c, size: t.lenOf('2.75rem'))),
          SizedBox(width: t.space(3)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Flexible(child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('lg'), weight: 'bold', color: ink).copyWith(shadows: pictured ? shade : null))),
                // A little room between the name and its chevron.
                SizedBox(width: t.space(1) + 2),
                AppIcon(Lucide.chevronDown, size: 16, color: state.pressed ? ink : pictured ? ink2 : t.color('app-ink-2')),
              ]),
              Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: ink2).copyWith(shadows: pictured ? shade : null)),
            ]),
          ),
        ]),
      ),
      // Nothing beside the name: the circle's settings are the dock's, and adding people is the Members drawer's.
      // A banner across the top of its sidebar, as a Discord server has: its own picture where it has one, else its
      // colour. Dial-Up draws its window plain.
      // Behind the header itself, the back arrow, its face and name inside it.
      headerBackground: isBevelChrome(t) ? null : CircleBanner(circle: c, onPress: _openMenu),
      // Taller at the top of the list; scrolled, down to the header row alone with as much room under it as over it
      // (the banner's own margin and the row's), a point for each point scrolled. As tall with no picture as with one,
      // so the face, name and list don't jump between circles.
      headerExtra: math.max(t.space(2) * 2, math.max(t.space(2) * 2, t.lenOf('5rem')) - scrolled),
      headerInk: ink,
      body: body,
    );
  }
}

/// The live rows can rebuild independently of the pinned circle header.
class _CircleHeaderScope extends InheritedWidget {
  const _CircleHeaderScope({required this.header, required super.child});
  final _CircleHeader header;

  @override
  bool updateShouldNotify(_CircleHeaderScope oldWidget) => header != oldWidget.header;
}

class _CircleHeader extends SliverPersistentHeaderDelegate {
  _CircleHeader({required this.minExtent, required this.maxExtent, required this.buildAt});
  @override
  final double minExtent;
  @override
  final double maxExtent;
  final Widget Function(BuildContext, double) buildAt;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) =>
      buildAt(context, math.min(shrinkOffset, maxExtent - minExtent));

  @override
  bool shouldRebuild(_CircleHeader oldDelegate) => oldDelegate != this;
}

/// A circle's banner behind the top of its page (GhostPage.headerBackground), under the phone's status bar: its
/// picture, a little in from the edges with rounded corners, shaded at the top and the foot so the header and the list read on it; or, with no picture, a plain panel as tall. A press
/// opens the circle's menu.
class CircleBanner extends StatefulWidget {
  const CircleBanner({super.key, required this.circle, this.onPress, this.decodeWidth});
  final Circle circle;
  final VoidCallback? onPress;

  /// How wide it is drawn at most, in points, where that is much less than the pane or window it is in (the command
  /// palette's preview): its picture is unpacked for that ([fillDecodeWidth]). Null: as wide as what it is in.
  final double? decodeWidth;

  @override
  State<CircleBanner> createState() => _CircleBannerState();
}

class _CircleBannerState extends State<CircleBanner> {
  /// The full picture on this device, once it is here (Circle.bannerFile).
  ImageProvider? _full;
  String? _asked, _failed;

  /// Followed while it could not be brought down: here all the same once something else that shows it brings it.
  Look? _late;
  void _follow(Look? files) {
    _late?.dispose();
    _late = files;
  }

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void didUpdateWidget(CircleBanner old) {
    super.didUpdateWidget(old);
    _fetch();
  }

  @override
  void dispose() {
    _follow(null);
    super.dispose();
  }

  /// Brings the full picture down once, where the circle has one and it isn't here yet; the stand-in shows meanwhile.
  /// On the web the relay file lives in a tab-local Blob, never a file path.
  void _fetch() {
    final c = widget.circle;
    final j = c.manifest.bannerFile;
    final f = j == null || !Sms.filesHere ? null : SpaceFile.fromJson(j, by: c.manifest.by ?? '');
    if (f == null || !core.circleBannerFits(f.size)) {
      _follow(null);
      _asked = null;
      _failed = null;
      _full = null;
      return;
    }
    if (_asked == f.id && _failed == null) return;
    final store = FilesStore.instance;
    final have = store.cached(f);
    if (_failed == f.id && have == null) return;
    _follow(null);
    _asked = f.id;
    _failed = null;
    _full = null;
    if (have != null && (!store.browser || HeldFiles.has(have))) {
      _full = store.browser ? HeldPicture(have) : FileImage(File(have));
      return;
    }
    _load(c, f, store);
  }

  Future<void> _load(Circle circle, SpaceFile f, FilesStore store) async {
    try {
      final path = await store.fetch(circle.bannerChannel, f);
      if (!mounted || _asked != f.id) return;
      if (store.browser && !HeldFiles.has(path)) throw StateError('Banner is no longer in the tab');
      setState(() => _full = store.browser ? HeldPicture(path) : FileImage(File(path)));
    } catch (_) {
      if (!mounted || _asked != f.id) return;
      setState(() => _failed = f.id);
      _follow(Look(store, () => [store.cached(f)], () => setState(_fetch)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final circle = widget.circle;
    final b = circle.banner;
    final name = circle.manifest.bannerFile?['n'];
    final animated = name is String && const {'apng', 'gif', 'webp'}.contains(FileKind.endingOf(name));
    final still = animated && UiMotion.of(context) == UiMotion.off;
    final full = still ? null : _full;
    final bytes = b == null ? null : pictureBytes(b);
    final small = bytes == null ? null : Image.memory(bytes, fit: BoxFit.cover, filterQuality: FilterQuality.medium,
      cacheWidth: fillDecodeWidth(context, widget.decodeWidth), frameBuilder: SkeletonPicture.localFrame, errorBuilder: (_, _, _) => const SizedBox.shrink());
    final placeholder = small ?? const SkeletonPicture();
    final image = full != null
        ? Image(image: ResizeImage.resizeIfNeeded(fillDecodeWidth(context, widget.decodeWidth), null, full), fit: BoxFit.cover, filterQuality: FilterQuality.medium,
            frameBuilder: (_, child, frame, _) => frame == null ? placeholder : child,
            errorBuilder: (_, _, _) => small ?? const SizedBox.shrink())
        : !still && _asked != null && _asked != _failed ? placeholder : small;
    // Pause both the animated banner and its blurred copy together. The
    // thumbnail can be animated too, including while the full file loads.
    Widget art(Widget child) => animated && !still ? DecorativeMotion(child: child) : child;
    // Set in from the edges with rounded corners, not edge to edge.
    return Padding(
      key: const ValueKey('circle-banner-inset'),
      padding: EdgeInsets.all(t.space(2)),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(t.radius('lg')),
        child: GestureDetector(
          key: const ValueKey('circle-banner-strip'),
          onTap: widget.onPress,
          onSecondaryTap: widget.onPress,
          // With no picture a quiet panel of the page's tinted surface with a hairline, as a card is: set apart by tone,
          // not by the circle's colour (Uplink's Graphite look; the accents are the ink).
          child: image == null
              ? DecoratedBox(
                  key: const ValueKey('circle-banner-plain'),
                  decoration: BoxDecoration(
                    color: t.color('app-paper-2'),
                    border: Border.all(color: t.color('app-rule'), width: t.len('glacier-hairline')),
                    borderRadius: BorderRadius.circular(t.radius('lg')),
                  ),
                )
              : image is SkeletonPicture ? image : art(Stack(fit: StackFit.expand, clipBehavior: Clip.hardEdge, children: [
                  image,
                  // Behind the header's words a blur that fades out downward: the picture again,
                  // blurred, shown fully at the top where the name is and not at all past the middle, so the rest stays
                  // sharp.
                  ShaderMask(
                    key: const ValueKey('circle-banner-blur'),
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (r) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xFF000000), Color(0xCC000000), Color(0x00000000)],
                      stops: [0, 0.35, 0.65],
                    ).createShader(r),
                    // Clipped to the banner: a blur draws past its own edges, and spilled over the list's first row.
                    child: ClipRect(child: ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14, tileMode: TileMode.mirror), child: animated ? small ?? image : image)),
                  ),
                  // And a subtle black under the words, gone by the middle; a touch at the foot against the list.
                  const GradientFill(LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x73000000), Color(0x33000000), Color(0x00000000), Color(0x26000000)],
                    stops: [0, 0.4, 0.68, 1],
                  )),
                ])),
        ),
      ),
    );
  }
}

/// A circle's spaces under their headings, with New space at the foot where this device may add one.
class CircleSpaceList extends StatelessWidget {
  const CircleSpaceList({super.key, required this.view});
  final CircleView view;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bevel = isBevelChrome(t);
    // Under Dial-Up the well ends above the taskbar, so the list needs no room of its own for it.
    final foot = AppShell.pillRoom(context) + MediaQuery.paddingOf(context).bottom;
    // Dragged with a mouse into a new place, where this device may arrange the circle (GMFB-139).
    final place = view.onPlaceSpace, moveGrouping = view.onMoveGrouping;
    final drags = view.canEdit && place != null;
    bool takes(CircleDrag d, {String? row, String? heading}) => core.circleDropAllowed(
      space: d is CircleSpaceDrag ? d.seed : null,
      group: d is CircleGroupingDrag ? d.name : null,
      row: row,
      heading: heading,
      reorder: moveGrouping != null,
    );
    final drawnFor = view.drawnFor ?? Object();
    final header = context.dependOnInheritedWidgetOfExactType<_CircleHeaderScope>()?.header;
    final padding = EdgeInsets.only(bottom: bevel ? t.space(2) : foot + t.space(4));
    final app = AppState.maybeOf(context);
    final folding = app == null ? null : SidebarGroupFolding.circle(app, view.circle.seed);
    final sections = view.sections;
    CircleSection? ungrouped() {
      final i = core.screenCircleFirst([for (final group in sections) group.name == null]);
      return i == null ? null : sections[i];
    }
    String? anchor(CircleSection? group, {String? source, int? target, bool after = false}) => core.circleSpaceDrop(
      rows: [for (final row in group?.spaces ?? const <CircleSpaceView>[]) row.seed],
      source: source,
      target: target,
      after: after,
    );
    final folded = {for (final g in sections) if (g.name != null && folding?.isFolded(g.name!) == true) g.name!};
    final rows = <Widget>[
        if (!view.replaying && view.circle.manifest.asksPay) MyAccessLink(circle: view.circle),
        CommunityDashboardRow(scope: TldrScope.circle(view.circle)),
        // The list's top, where a space dropped goes first under no grouping.
        CircleDropZone(
          key: const ValueKey('circle-drop-top'),
          halves: false,
          takes: drags ? takes : (_) => false,
          onDrop: (d, {required after}) => place!((d as CircleSpaceDrag).seed, null, before: anchor(ungrouped())),
          child: SizedBox(height: t.space(2)),
        ),
        for (final g in sections) ...[
          if (g.name != null)
            GlideRow(id: 'grouping ${g.name}', child: CircleDraggable(
              enabled: drags && moveGrouping != null,
              data: CircleGroupingDrag(g.name!),
              label: g.name!,
              child: CircleDropZone(
                takes: drags ? (d) => takes(d, heading: g.name) : (_) => false,
                // A space dropped on a grouping's heading goes in at its top: the line under the heading says so.
                afterFor: (d, lower) => d is CircleSpaceDrag || lower,
                onDrop: (d, {required after}) {
                  switch (d) {
                    case CircleSpaceDrag():
                      place!(d.seed, g.name, before: anchor(g, source: d.seed));
                    case CircleGroupingDrag():
                      final at = core.circleGroupDrop(groups: view.circle.groupings, source: d.name, target: g.name!, after: after);
                      if (at != null) moveGrouping!(d.name, at);
                  }
                },
                child: CircleSectionHeading(
                  key: ValueKey('circle-grouping-${g.name}'),
                  name: g.name!,
                  folded: folded.contains(g.name),
                  onFold: folding == null ? null : () => folding.toggle(g.name!),
                  onAdd: view.canEdit ? () => view.onNewSpace(section: g.name) : null,
                  onMenu: view.onGroupingMenu == null ? null : () => view.onGroupingMenu!(g.name!),
                ),
              ),
            )),
          for (final (i, s) in g.spaces.indexed)
              GlideRow(key: ValueKey('circle-fold-${s.seed}'), id: s.seed, child: Unfold(
                from: Alignment.topCenter,
                rise: 0,
                child: core.circleListHide(folded: folded.contains(g.name), selected: s.seed == view.selected, unread: s.unread, live: s.live, here: s.here) ? null :
              // The space, those in its call and its threads, drawn again only where something was said in it or the list
              // itself is made anew (CircleView.drawnFor).
              DrawnFor(
                key: ValueKey('circle-rows-${s.seed}'),
                of: [drawnFor, context.tokens, ...s.said],
                builder: (context) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  CircleDraggable(
                    enabled: drags,
                    data: CircleSpaceDrag(s.seed, g.name),
                    label: s.name,
                    child: CircleDropZone(
                      takes: drags ? (d) => takes(d, row: s.seed) : (_) => false,
                      onDrop: (d, {required after}) {
                        final seed = (d as CircleSpaceDrag).seed;
                        place!(seed, g.name, before: anchor(g, source: seed, target: i, after: after));
                      },
                      child: CircleSpaceTile(space: s, selected: s.seed == view.selected, onPress: () => view.onOpen(s), onLongPress: view.onSpaceMenu == null ? null : () => view.onSpaceMenu!(s)),
                    ),
                  ),
                  // Who is in its call, each a row under it.
                  Unfold(from: Alignment.topCenter, child: s.people.isEmpty && s.music == null ? null : CircleVoicePeople(space: s, onPress: () => view.onOpen(s), onLongPress: view.onSpaceMenu == null ? null : () => view.onSpaceMenu!(s))),
                  // Its latest threads, each a row under it (GMFB-102).
                  ..._threadRows(view, s),
                ]),
              ))),
        ],
        if (view.loadingSpaces)
          _LoadingSpaces(circle: view.circle)
        else if (view.spaces.isEmpty)
          Padding(
            padding: EdgeInsets.all(t.space(6)),
            child: Text(view.canEdit ? 'No spaces yet. Add one for chat and voice, texting or files.' : 'No spaces yet.', textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
          ),
        if (!view.loadingSpaces && view.canEdit) _NewSpaceRow(onPress: () => view.onNewSpace()),
    ];
    // Come into just now (a circle joined or made): what it holds comes up into place, one after another.
    for (var i = 0; i < math.min(rows.length, 14); i++) {
      rows[i] = Rises(key: ValueKey(('comes in', rows[i].key ?? i)), after: Places.circle(view.circle.seed), wait: 160 + 45 * i, child: rows[i]);
    }
    // Put somewhere else, a space or a heading goes there and the others make room.
    final order = <Object>[for (final g in sections) ...[if (g.name != null) 'grouping ${g.name}', for (final s in g.spaces) s.seed]];
    final list = TravelScope(child: GlideScope(group: view.circle.seed, order: order, child: header == null
        ? ListView(padding: padding, children: rows)
        : CustomScrollView(
            physics: const ClampingScrollPhysics(),
            slivers: [
              SliverPersistentHeader(pinned: true, delegate: header),
              SliverPadding(padding: padding, sliver: SliverList.list(children: rows)),
            ],
          )));
    // Dial-Up: the list in the window's white well, sunk into the silver as the Chat List's is (conversations.dart),
    // with its bevel and a margin of silver round it. It was a flat white fill to the window's edges, so a circle in
    // the list's place had no well border.
    // The list pressed with the mouse's other button where no space or heading takes it: its own menu (GMFB-139).
    final menu = view.onListMenu;
    final body = menu == null ? list : GestureDetector(key: const ValueKey('circle-list-menu'), behavior: HitTestBehavior.translucent, onSecondaryTap: menu, child: list);
    if (!bevel) return body;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t.space(1), t.space(1), t.space(1), t.space(1) + foot),
      child: Sunken(child: body),
    );
  }
}

/// Inside the same scroll view as the real rows so the pinned banner,
/// circle menu and Back stay in place and usable.
class _LoadingSpaces extends StatelessWidget {
  const _LoadingSpaces({required this.circle});
  final Circle circle;

  @override
  Widget build(BuildContext context) => BonedList(
        label: 'Loading spaces…',
        count: 9,
        row: (context, i) {
          if (i == 3 || i == 7) return CircleSectionHeading(name: boneWords(8, i));
          final space = CircleSpace(seed: '$i'.padLeft(64, '0'), name: boneWords(13, i), kind: SpaceKind.text);
          return CircleSpaceTile(
            space: CircleSpaceView(space: space, channel: circle.channelOf(space), lastMessage: boneWords(23, i + 1)),
            onPress: null,
          );
        },
      );
}

/// New space, muted, at the foot of the list: lined up with the spaces' marks above it.
class _NewSpaceRow extends StatelessWidget {
  const _NewSpaceRow({required this.onPress});
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bevel = isBevelChrome(t);
    return SidebarSpaceRow(child: GlacierPressable(
      key: const ValueKey('circle-new-space'),
      onPressed: onPress,
      semanticLabel: 'New space',
      builder: (context, state) => Container(
        constraints: t.spaceTree ? BoxConstraints(minHeight: t.treeRowHeight) : null,
        margin: bevel ? EdgeInsets.only(top: t.space(1)) : EdgeInsetsDirectional.fromSTEB(t.space(2), t.space(1), t.space(2), 0),
        padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
        decoration: BoxDecoration(
          color: !bevel && state.pressed ? t.color('app-paper-2') : null,
          borderRadius: bevel ? null : BorderRadius.circular(t.radius('md')),
        ),
        child: Row(children: [
          if (t.spaceTree) NewSpaceMark(size: 18, color: t.color('app-ink-2')) else Container(
            width: bevel ? 28 : t.lenOf('1.875rem'),
            height: bevel ? 28 : t.lenOf('1.875rem'),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border.all(color: bevel ? DialupColors.of(t).shadow : t.color('app-rule'), width: 1),
              borderRadius: BorderRadius.circular(bevel ? 0 : t.lenOf('1.875rem') * 0.32),
            ),
            child: AppIcon(Lucide.plus, size: bevel ? 16 : t.lenOf('1.875rem') * 0.5, color: t.color('app-ink-3')),
          ),
          SizedBox(width: t.space(3) + 2),
          Flexible(child: SpaceLabel('New space', style: t.spaceTree ? t.treeLabel : pageText(t, t.fontSize('md'), color: t.color('app-ink-3')))),
        ]),
      ),
    ));
  }
}

/// A heading of a circle's list, with a + where this device may add a space under it.
class CircleSectionHeading extends StatelessWidget {
  const CircleSectionHeading({super.key, required this.name, this.folded = false, this.onFold, this.onAdd, this.onMenu});
  final String name;
  final bool folded;
  final VoidCallback? onFold, onAdd;

  /// Held, or pressed with a mouse's other button: the grouping's menu (GMFB-139).
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final label = Text(name.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.spaceTree ? t.sectionLabel : pageText(t, t.fontSize('xs'), weight: 'bold', color: t.color('app-ink-3'), tracking: 0.6));
    final heading = Padding(
      padding: t.spaceTree ? const EdgeInsetsDirectional.fromSTEB(21, 14, 12, 7) : EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(4), t.space(2), t.space(1)),
      child: Row(children: [
        Expanded(child: onFold == null ? label : Semantics(
          expanded: !folded,
          child: GlacierPressable(
            onPressed: onFold,
            onLongPress: onMenu,
            semanticLabel: name,
            builder: (context, _) => Row(children: [
              Expanded(child: label),
              SizedBox(width: t.space(1)),
              FoldMark(folded: folded, size: 14, color: t.color('app-ink-3')),
            ]),
          ),
        )),
        if (onAdd != null) IconTap(icon: Lucide.plus, label: 'New space in $name', size: 16, box: t.spaceTree && !t.touchLayout ? 24 : null, onPressed: onAdd!),
      ]),
    );
    return onMenu == null ? heading : GestureDetector(behavior: HitTestBehavior.opaque, onSecondaryTap: onMenu, onLongPress: onFold == null ? onMenu : null, child: heading);
  }
}

/// "Maya is talking", or "You're talking" where the one talking is this device's person.
String talkingAlone(String name) => name == 'You' ? 'You\'re talking' : '$name is talking';

/// What a space's row says under its name: who is talking in a call (green), how many files a Files space holds, or
/// the newest message; null where there is nothing to say.
///
/// Their names are left out of a call's line where they are listed under the space, each with a face
/// ([CircleVoicePeople]): there the line says how many.
String? circleSpaceLine(CircleSpaceView s) {
  final line = core.circleRowLine(
    unshared: s.blendOut, names: s.inVoice, listed: s.people.isNotEmpty,
    files: s.kind == SpaceKind.files ? s.files : null, message: s.lastMessage != null, unread: s.unread,
  );
  return switch (line.kind) {
    core.CircleLineKind.unshared => 'No longer shared with this circle'.t,
    core.CircleLineKind.alone => talkingAlone(line.speakers),
    core.CircleLineKind.counting => '${s.inVoice.length} talking',
    core.CircleLineKind.talking => '${s.inVoice.length} talking · ${line.speakers}',
    core.CircleLineKind.files => s.files == 0 ? 'No files yet' : '${s.files} ${s.files == 1 ? 'file' : 'files'}',
    core.CircleLineKind.message => s.lastMessage,
  };
}

/// Who is in a space's call, listed under the space in the circle's list: a face and a name each, as Discord lists who
/// is in a voice channel. The face is their profile picture where this device has it
/// ([SpacePicture]), else their initials. While this device is in the call itself, whoever is talking has rings going
/// out from their face and their name in the ink. A press opens the space, as a press on the space does.
class CircleVoicePeople extends StatelessWidget {
  const CircleVoicePeople({super.key, required this.space, required this.onPress, this.onLongPress});
  final CircleSpaceView space;
  final VoidCallback onPress;

  /// Held, or pressed with a mouse's other button: the space's menu, as its row above has it.
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final voice = Voice.instance;
    final room = voice.hangoutFor(space.channel);
    final session = space.here ? voice.session : null;
    final face = SidebarVoicePeople.faceOf(t);
    final music = space.music;
    final people = SidebarVoicePeople(
      prefix: 'circle-voice-${space.seed}',
      total: space.people.length,
      session: session,
      listening: space.listening,
      people: [
        for (final p in space.people.take(SidebarVoicePeople.most))
          SidebarVoicePerson(
            onProfile: p.me || room == null ? null : () => showProfile(context, ProfileSubject.ghost(id: p.id, name: p.name, room: room)),
            id: p.id, levelId: p.id, name: p.name, camera: p.camera, screen: p.screen,
            muted: p.me ? session?.muted ?? false : session?.members[p.id]?.muted ?? false,
            deafened: p.me && session?.deafened == true,
            picture: room == null
                ? Avatar(people: [Person(address: 'space:${p.id}', name: p.name)], size: face, presence: false)
                : SpacePicture(room: room, id: p.me ? room.me : p.id, builder: (context, kept) =>
                    pictureOfSpace(context, kept, face) ?? Avatar(people: [Person(address: 'space:${p.id}', name: p.name)], size: face, presence: false)),
          ),
      ],
      extra: music == null ? null : (levels) => Row(
        children: [
          RippleAvatar(name: 'Spotify', size: face, level: levels[SpotifyMusic.levelId] ?? 0, isolate: true,
              child: SongCover(url: music.cover, size: face, corner: voiceCorner(t, face) ?? face / 2)),
          SizedBox(width: t.space(2) + 3),
          Expanded(child: Text.rich(
            TextSpan(children: [const TextSpan(text: 'Spotify'), TextSpan(text: ' · ${music.song}', style: TextStyle(color: t.color('app-ink-3')))]),
            maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')),
          )),
        ],
      ),
    );
    return GlacierPressable(
      key: ValueKey('circle-voice-${space.seed}'),
      onPressed: onPress,
      // The space's menu from the people under it too, as from its own row.
      onLongPress: onLongPress,
      semanticLabel: 'In ${space.name}${space.listening == null ? '' : ', a stage with ${space.listening} listening'}: ${space.inVoice.join(', ')}${space.music == null ? '' : ', and Spotify playing ${space.music!.song}'}',
      builder: (context, state) => SidebarVoicePeople.surface(t, state, people),
    );
  }
}

/// A space's row: its kind's mark in the kind's colour, its name (bold while unread), what is going on in it, then
/// its unread count or how many are talking.
class CircleSpaceTile extends StatelessWidget {
  const CircleSpaceTile({super.key, required this.space, required this.onPress, this.onLongPress, this.selected = false});
  final CircleSpaceView space;
  final VoidCallback? onPress;
  final VoidCallback? onLongPress;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bevel = isBevelChrome(t);
    final d = bevel ? DialupColors.of(t) : null;
    final highlit = d != null && selected;
    final bold = space.unread > 0 || selected;
    final ink = highlit ? d.onHighlight : t.color(bold ? 'app-ink' : 'app-ink-2');
    final sub = circleSpaceLine(space);
    final loading = space.loadingPreview && sub == null;
    final compact = t.spaceTree && !space.blendOut && space.kind != SpaceKind.files;
    // The kind's mark as large as the one by a space's name in its header (hangout_screen.dart), 2.1rem; Dial-Up's as
    // small as its rows. A step smaller again.
    final mark = bevel ? 28.0 : t.lenOf(t.spaceTree ? '1.0625rem' : '1.875rem');
    return SidebarSpaceRow(child: GlacierPressable(
      key: ValueKey('circle-space-${space.seed}'),
      onPressed: onPress,
      onLongPress: onLongPress,
      semanticLabel: [space.name, spaceKindTitle(space.kind), if (space.blend) 'blend', if (space.space.adminsOnly && !space.blend) 'admins only', if (space.space.agentMode != SpaceAgentMode.mixed && !space.blend) space.space.agentMode.label.toLowerCase(), if (space.space.webOpen) 'open to websites', if (space.unread > 0) '${space.unread} unread', ?sub].join(', '),
      builder: (context, state) => Padding(
        padding: t.spaceTree ? t.treeRowMargin : bevel ? EdgeInsets.zero : EdgeInsets.symmetric(horizontal: t.space(2), vertical: 2),
        child: TravelMark(
        on: selected && !bevel,
        color: t.spaceTree ? t.selection : t.color('app-paper-3'),
        radius: t.radius('md'),
        child: Container(
        // Reserve the full two-line height for Files and shared-space previews
        // even when the font's line metrics round down by a pixel.
        constraints: t.spaceTree ? BoxConstraints(minHeight: (compact ? t.treeRowHeight : 44) - t.treeRowMargin.vertical) : null,
        foregroundDecoration: t.spaceTree ? t.rowMark(selected, t.radius('md')) : null,
        padding: t.spaceTree ? t.treeRowPadding : EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
        decoration: BoxDecoration(
          color: selected ? d?.highlight
              : state.pressed ? t.color('app-paper-2') : null,
          borderRadius: bevel ? null : BorderRadius.circular(t.radius('md')),
        ),
        child: Row(children: [
          // Dial-Up's chosen row is its navy highlight: the mark in the highlight's own ink, where its hue would sink.
          if (highlit) SizedBox.square(dimension: mark, child: Center(child: AppIcon(space.icon, size: mark * 0.56, color: d.onHighlight, wash: false))) else if (space.blend) Opacity(opacity: space.blendOut ? 0.45 : 1, child: BlendBadge(live: space.live && !space.blendOut, size: mark)) else if (t.spaceTree)
            AppIcon(space.kind == SpaceKind.text ? Lucide.hash : space.icon, size: mark, color: space.live ? t.online : t.spaceIconInk(space.kind, selected: selected), wash: false).onActivation(context, ControlEffect.circle, selected, onInsert: true)
          else SpaceKindBadge(kind: space.kind, live: space.live, size: mark),
          SizedBox(width: t.spaceTree ? 10 : t.space(3) + 2),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Flexible(child: SpaceLabel(space.name, style: pageText(t, t.spaceTree ? t.treeLabel.fontSize! : t.fontSize('md'), weight: bold ? 'semibold' : 'medium', color: ink))),
                SidebarTyping.space(space.channel),
                // Its call is the admins' alone (CircleSpace.adminsOnly): shown to everyone, locked.
                if (space.space.adminsOnly && !space.blend) ...[
                  SizedBox(width: t.space(1) + 2),
                  AppIcon(Lucide.lock, key: ValueKey('circle-space-locked-${space.seed}'), size: 13, color: highlit ? d.onHighlight : t.color('app-ink-3'), wash: false),
                ],
                if (space.space.agentMode == SpaceAgentMode.agents && !space.blend) ...[
                  SizedBox(width: t.space(1) + 2),
                  AppIcon(LucideMore.cpu, key: ValueKey('circle-space-agents-${space.seed}'), size: 13, color: highlit ? d.onHighlight : t.hueSwatch('purple'), wash: false),
                ] else if (space.space.agentMode == SpaceAgentMode.human && !space.blend) ...[
                  SizedBox(width: t.space(1) + 2),
                  AppIcon(Lucide.userCheck, key: ValueKey('circle-space-human-${space.seed}'), size: 13, color: highlit ? d.onHighlight : t.color('app-ink-3'), wash: false),
                ],
                // Anyone on the web can read it and write in it (CircleSpace.web): shown to everyone.
                if (space.space.webOpen) ...[
                  SizedBox(width: t.space(1) + 2),
                  AppIcon(Lucide.globe, key: ValueKey('circle-space-web-${space.seed}'), size: 13, color: highlit ? d.onHighlight : t.color('app-ink-3'), wash: false),
                ],
              ]),
              if (loading && !compact)
                BonedText(boneWords(22, space.seed.hashCode), label: null, style: pageText(t, t.fontSize('xs')))
              else if (sub != null && sub.isNotEmpty && !compact)
                Row(children: [
                  if (space.live) ...[
                    Container(width: 6, height: 6, decoration: BoxDecoration(color: highlit ? d.onHighlight : t.online, shape: bevel ? BoxShape.rectangle : BoxShape.circle)),
                    SizedBox(width: t.space(1) + 2),
                  ],
                  Flexible(child: Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: space.unread > 0 && !space.live ? 'medium' : 'regular', color: highlit ? d.onHighlight : (space.live ? t.online : t.color(space.unread > 0 ? 'app-ink-2' : 'app-ink-3'))))),
                ])
              else if (!compact)
                // Retain the preview line even when a space turns out to
                // be empty. Its first message won't move the next row.
                Text('', style: pageText(t, t.fontSize('xs'))),
            ]),
          ),
          if (space.unread > 0) ...[
            SizedBox(width: t.space(2)),
            if (t.spaceTree) UnreadBadge(count: space.unread, mentioned: space.mentions > 0, color: t.color('app-graphite-count'), compact: true)
            else UnreadBadge(count: space.unread, mentioned: space.mentions > 0, color: highlit ? d.onHighlight : t.color('app-accent'), ink: highlit ? d.highlight : t.color('app-on-accent'), square: bevel),
          ] else if (space.live && t.spaceTree) AppIcon(Lucide.audioLines, size: 15, color: t.online) else if (space.live) ...[
            SizedBox(width: t.space(2)),
            AppIcon(spaceKindIcon(SpaceKind.voice), size: 14, color: highlit ? d.onHighlight : t.online, wash: false),
            SizedBox(width: t.space(1)),
            Text('${space.inVoice.length}', style: pageText(t, t.fontSize('xs'), weight: 'bold', color: highlit ? d.onHighlight : t.online)),
          ],
        ]),
      ),
      )),
    ));
  }
}

Iterable<Widget> _threadRows(CircleView view, CircleSpaceView space) sync* {
  final threads = space.listedThreads;
  for (final (i, thread) in threads.indexed) {
    yield CircleThreadRow(
      space: space,
      thread: thread,
      first: i == 0 && space.people.isEmpty && space.music == null,
      last: i == threads.length - 1,
      onMenu: view.onThreadMenu == null ? null : () => view.onThreadMenu!(space, thread),
      onPress: () => view.onThread == null ? view.onOpen(space) : view.onThread!(space, thread),
    );
  }
}

/// One of a space's threads as a row under it in the circle's list (GMFB-102, tintin: "we should have some way of
/// displaying the new message inside thread (mby smth like discord?)"): a line from the space down to it, as Discord
/// draws a channel's threads, the start of the message it hangs from, and how many replies it has.
class CircleThreadRow extends StatelessWidget {
  const CircleThreadRow({super.key, required this.space, required this.thread, required this.onPress, this.onMenu, this.first = false, this.last = false});
  final CircleSpaceView space;
  final SpaceThreadEntry thread;
  final VoidCallback? onMenu;
  final VoidCallback onPress;

  /// The space's first thread, whose line reaches up to the space, and its last, where the line ends.
  final bool first, last;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final summary = core.circleThreadTitle(thread.root.summary);
    final title = summary.isEmpty ? 'Thread'.t : summary;
    final count = thread.count;
    final ink = t.color('app-ink-3');
    return SidebarThread(
      key: ValueKey('circle-thread-${space.seed}-${thread.id}'),
      first: first,
      last: last,
      onPress: onPress,
      onMenu: onMenu ?? () => threadMenu(context, open: onPress),
      title: title,
      label: '$title, $count ${count == 1 ? 'reply' : 'replies'}',
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        AppIcon(Lucide.messageSquare, size: 13, color: ink, wash: false),
        SizedBox(width: t.space(1)),
        Text(count > 999 ? '999+' : '$count', style: pageText(t, t.fontSize('xs'), weight: 'medium', color: ink)),
      ]),
    );
  }
}
