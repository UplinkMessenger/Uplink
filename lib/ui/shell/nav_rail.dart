/// The rail (NavStyle.rail): a column down the window's left on every page.
/// Home scrolls away. Contacts follows Connect when available and otherwise follows Wallet. Messages
/// owns the My files and Archived rows. The shell supplies the actions and counts.
///
/// The circles and workspaces are in the order the person put them, some in folders, as Discord's servers are
/// (lib/ui/shell/rail_order.dart, and lib/ui/shell/rail_folders.dart for the moving and the folders).
///
/// Wallet, Connect, Contacts and New scroll below the circles on every platform. Your face and Settings are a panel
/// laid over the foot of the rail and the list together, as Discord's are (lib/ui/people/profile_bubble.dart's ProfilePanel,
/// laid there by lib/ui/shell/shell.dart). Where the panel is not there (the list put away), the face and
/// Settings stand at the rail's foot as they did.
library;

import 'dart:async';

import 'package:flutter/gestures.dart' show GestureMultiDragStartCallback, ImmediateMultiDragGestureRecognizer, DelayedMultiDragGestureRecognizer, MultiDragGestureRecognizer, PointerDeviceKind;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart' show HapticFeedback, LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:glacier/glacier.dart';

import '../../kit/settings_kit.dart' show settingsHue;
import '../../kit/graphite.dart';
import '../../art/app_icon.dart';
import '../../circles/circles.dart';
import '../../kit/semantic_colors.dart';
import '../../inbox/inbox.dart' show InboxNetwork;
import '../../inbox/workspaces.dart';
import '../../l10n/words.dart';
import '../common/boned.dart';
import '../circles/circle_face.dart';
import '../circles/new_circle.dart' show CircleHuePicker, askCircleWords;
import '../common/common.dart' show Choice, showChoices;
import '../dialup/dialup.dart';
import '../motion/motion.dart';
import '../motion/roll.dart' show RailCount;
import 'nav_bar.dart';
import '../people/profile_bubble.dart';
import 'rail_order.dart';
import '../../voice/channels.dart' show Voice;
import '../calls/watched.dart';
import '../workspace/workspace_screen.dart' show WorkspaceFace, workspaceInk;

export 'rail_order.dart' show RailOrder;

part 'rail_folders.dart';

/// The rail's column itself; what a press on any of it does is the shell's, handed in.
class NavRail extends StatelessWidget {
  const NavRail({
    super.key,
    required this.circles,
    required this.openCircle,
    required this.home,
    required this.items,
    required this.active,
    required this.onSelect,
    required this.onCircle,
    required this.onCircleMenu,
    this.onProfile,
    this.workspaces = const [],
    this.openWorkspace,
    this.onWorkspace,
    this.onWorkspaceMenu,
    required this.order,
    this.foot = true,
    this.footRoom = 0,
  });

  /// Whether your face and Settings stand at the rail's foot; not where the shell lays the profile panel over it
  /// (lib/ui/people/profile_bubble.dart's ProfilePanel), which holds the two.
  final bool foot;

  /// How much of the rail's foot is left clear for what the shell lays over it (the profile panel): the circles scroll
  /// under it, and the last of them, and the places under them, scroll clear of it.
  final double footRoom;

  /// The order the person put the circles and workspaces in, and their folders (lib/ui/shell/rail_order.dart): each is taken
  /// and moved by a held finger or the mouse, and dropped onto another to make a folder of the two.
  final RailOrder order;

  /// The networks' workspaces (Slack's; lib/inbox/workspaces.dart), each a face after the circles, with how many of
  /// its chats are unread and how many of those name this account.
  final List<RailWorkspace> workspaces;

  /// The key of the workspace open ("slack:T0123"), or null.
  final String? openWorkspace;
  final ValueChanged<RailWorkspace>? onWorkspace;

  /// A workspace's menu, with what it is given for the rail's folders ([onCircleMenu]).
  final void Function(RailWorkspace w, List<Choice> folders)? onWorkspaceMenu;

  /// The circles, in the order the list has them.
  final List<Circle> circles;

  /// The seed of the circle open, or null.
  final String? openCircle;

  /// The ring at its head: Home, the conversations.
  final NavItem home;

  /// The core groups pinned tools, shortcuts below the circles and Settings at the foot.
  final List<NavItem> items;

  /// The ring shown now ('messages' for Home); none while a circle is open.
  final String active;
  final ValueChanged<String> onSelect;
  final ValueChanged<Circle> onCircle;

  /// A circle's menu, and the choices that move it into a folder or out of one, to go among the menu's own
  /// (GMFB-157; lib/ui/shell/rail_folders.dart's _folderChoices).
  final void Function(Circle c, List<Choice> folders) onCircleMenu;

  /// Opens the whole profile, from the card of the profile bubble just above Settings (lib/ui/people/profile_bubble.dart);
  /// no bubble where there is no profile to show (a computer that only follows its phone).
  final VoidCallback? onProfile;

  /// How wide it is: a ring and room round it.
  static double width(Tokens t) => t.len('app-rail-ring') + t.space(3) * 2;

  /// What is on the rail, by its key (lib/ui/shell/rail_order.dart): the circles, then the workspaces.
  List<String> get _present => [
        for (final c in circles) RailOrder.circleKey(c.seed),
        for (final w in workspaces) RailOrder.workspaceKey(w.workspace.key),
      ];

  /// The circles and workspaces in the person's order with the folders among them, then the places under them; each one taken and
  /// dropped by [_RailEntry].
  List<Widget> _arranged(BuildContext context, RailOrder order, List<NavItem> rings, List<String> present, List<core.RailSlot> slots) {
    final t = context.tokens;
    final ring = t.len('app-rail-ring');
    late final Map<String, _Thing> byKey;
    List<Choice> choices(String key) => _folderChoices(context, order, present, key, byKey);
    byKey = {
      for (final c in circles)
        RailOrder.circleKey(c.seed): _Thing(
          name: c.name,
          open: c.seed == openCircle,
          circle: c,
          menu: () => onCircleMenu(c, choices(RailOrder.circleKey(c.seed))),
        ),
      for (final w in workspaces)
        RailOrder.workspaceKey(w.workspace.key): _Thing(
          name: w.workspace.name,
          open: w.workspace.key == openWorkspace,
          workspace: w,
          menu: () => onWorkspaceMenu?.call(w, choices(RailOrder.workspaceKey(w.workspace.key))),
        ),
    };

    void drop(RailDrag d, _Zone z, {required String target, String? inFolder, bool folder = false}) {
      final f = folder ? order.folder(target) : null;
      final plan = core.windowDrop(
        target: target, zone: z.name, folder: folder, inside: inFolder,
        open: f?.open ?? false, first: f?.items.firstOrNull, movingFolder: d.folder,
      );
      if (plan.combine) {
        order.change.railCombine(present: present, key: d.id, onto: target);
      } else {
        order.change.railPlace(present: present, id: d.id, folder: plan.folder, before: plan.before, after: plan.after);
      }
    }

    Widget thing(String key, {String? inFolder}) {
      final th = byKey[key]!;
      final c = th.circle, w = th.workspace;
      final face = c != null
          ? _CircleRing(key: ValueKey('rail-circle-${c.seed}'), circle: c, open: th.open, onPress: () => onCircle(c), onMenu: th.menu)
          : _WorkspaceRing(
              key: ValueKey('rail-workspace-${w!.workspace.key}'),
              rail: w,
              open: th.open,
              onPress: () => onWorkspace?.call(w),
              onMenu: th.menu,
            );
      final entry = _RailEntry(
        key: ValueKey('rail-entry-$key'),
        id: key,
        inFolder: inFolder,
        feedback: _ThingFace(thing: th, size: ring),
        onDrop: (d, z) => drop(d, z, target: key, inFolder: inFolder),
        onMove: (by) => order.change.railMove(present: present, id: key, by: by),
        onMenu: th.menu,
        onTakeOut: inFolder == null ? null : () => order.change.railTakeOut(present, key),
        child: Padding(padding: EdgeInsets.only(bottom: t.space(1)), child: face),
      );
      // What is in a folder goes with it.
      return inFolder != null ? entry : GlideRow(key: ValueKey('rail-place-$key'), id: key, child: entry);
    }

    final out = <Widget>[];
    for (final (:folder, :items) in slots) {
      switch (folder) {
        case null:
          out.add(thing(items.single));
        case final folder:
          final things = [for (final k in items) byKey[k]!];
          void menu() => _showRailFolderMenu(context, order, folder, things);
          final head = _RailEntry(
            key: ValueKey('rail-entry-${folder.id}'),
            id: folder.id,
            isFolder: true,
            feedback: _FolderFace(folder: folder, things: things, open: false),
            onDrop: (d, z) => drop(d, z, target: folder.id, folder: true),
            onMove: (by) => order.change.railMove(present: present, id: folder.id, by: by),
            onMenu: menu,
            child: Padding(
              padding: EdgeInsets.only(bottom: t.space(1)),
              child: _FolderRing(key: ValueKey('rail-folder-${folder.id}'), folder: folder, things: things, onPress: () => order.change.railToggle(folder.id), onMenu: menu),
            ),
          );
          // Open: its head and its things on a column in the folder's own tint, as Discord's open folders are. The
          // column comes down out of the head, and goes back up into it.
          final side = ring + (_CircleRing.gap + _CircleRing.halo) * 2;
          final bevel = isBevelChrome(t);
          final open = folder.open;
          out.add(GlideRow(key: ValueKey('rail-place-${folder.id}'), id: folder.id, child: AnimatedPadding(
            key: ValueKey('rail-folder-room-${folder.id}'),
            duration: Pace.time(context, Pace.medium),
            curve: Pace.arrive,
            padding: EdgeInsets.only(bottom: open ? t.space(1) : 0),
            child: Stack(alignment: Alignment.topCenter, children: [
              Positioned.fill(
                child: Unfold(
                  room: false,
                  rise: 0,
                  child: !open ? null : Center(
                    child: Container(
                      key: ValueKey('rail-folder-column-${folder.id}'),
                      width: side + (t.graphite ? 4 : t.space(1) * 2),
                      decoration: BoxDecoration(
                        color: bevel ? null : t.graphite && folder.hue.isEmpty ? t.color('app-paper-2') : _folderInk(t, folder.hue).withValues(alpha: 0.14),
                        border: bevel ? Border.all(color: DialupColors.of(t).dark) : null,
                        borderRadius: BorderRadius.circular(bevel ? 0 : t.graphite ? side / 2 + 2 : side * 0.3 + t.space(1)),
                      ),
                    ),
                  ),
                ),
              ),
              Column(mainAxisSize: MainAxisSize.min, children: [
                head,
                Unfold(
                  from: Alignment.topCenter,
                  ms: Pace.large,
                  child: !open ? null : Column(mainAxisSize: MainAxisSize.min, children: [for (final k in items) thing(k, inFolder: folder.id)]),
                ),
              ]),
            ]),
          )));
      }
    }
    // Then the places under them, the plus last; something dropped on any of them goes to the rail's end, after the
    // last circle or workspace.
    out.add(_RailEntry(
      key: const ValueKey('rail-entry-end'),
      id: '',
      end: true,
      feedback: const SizedBox.shrink(),
      onDrop: (d, _) => order.change.railPlace(present: present, id: d.id),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: _places(context, rings)),
    ));
    return out;
  }

  Widget _ring(NavItem item) => Center(
        child: NavRing(key: ValueKey('rail-${item.id}'), item: item, shown: active == item.id, onPressed: () => onSelect(item.id)),
      );

  List<Widget> _places(BuildContext context, List<NavItem> rings) {
    if (rings.isEmpty) return const [];
    final t = context.tokens;
    return [
      if (t.graphite && (circles.isNotEmpty || workspaces.isNotEmpty))
        Center(child: Container(width: t.len('app-rail-ring') * 0.6, height: t.len('app-line'), margin: EdgeInsets.symmetric(vertical: t.space(2)), color: t.color('app-rule'))),
      for (final ring in rings)
        Padding(padding: EdgeInsets.only(top: ring == rings.first ? 0 : t.space(2)), child: _ring(ring)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final pad = MediaQuery.paddingOf(context);
    final gap = t.space(2);
    // No word under a ring (they had been there since GMFB-131): each ring's name is its tip, beside it (NavRing's
    // HoverTip, as a circle's face and the profile bubble have theirs).
    // What stands at the foot: the rest of the places, unless the profile panel over the foot holds them ([foot]).
    final places = core.windowRail([for (final item in items) item.id], foot);
    final footed = [for (final i in places.bottom) items[i]];
    final rings = [for (final i in places.rings) items[i]];
    final ground = isBevelChrome(t) ? DialupColors.of(t).chrome : t.color('glacier-bg');
    final rule = Container(width: t.len('app-rail-ring') * 0.6, height: t.len('app-line'), margin: EdgeInsets.symmetric(vertical: gap), color: t.color('app-rule'));
    // Let the divider scroll away with Home when there are no pinned tools.
    final head = [
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.only(top: t.space(3)),
          child: Center(child: NavRing(key: const ValueKey('rail-home'), item: home, shown: active == home.id, onPressed: () => onSelect(home.id))),
        ),
      ),
      if (places.tools.isEmpty)
        SliverToBoxAdapter(child: rule)
      else
        PinnedHeaderSliver(
          child: ColoredBox(
            color: ground,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final i in places.tools) Padding(padding: EdgeInsets.only(top: gap), child: _ring(items[i])),
              rule,
            ]),
          ),
        ),
    ];
    final beforeCircles = [
      if (circles.isEmpty && Circles.instance.loadingList)
        Padding(
          padding: EdgeInsets.only(bottom: t.space(1)),
          child: SizedBox(
            key: const ValueKey('rail-circle-loading'),
            height: t.len('app-rail-ring') + (_CircleRing.gap + _CircleRing.halo) * 2,
            child: Center(
              child: Boned(
                label: 'Loading circles…',
                child: BoneWhole.round(child: SizedBox.square(dimension: t.len('app-rail-ring'))),
              ),
            ),
          ),
        ),
    ];
    // Painted on its own: a face dragged along it repaints the rail, not the page beside it.
    return RepaintBoundary(
        child: Semantics(
      container: true,
      label: 'Navigation',
      explicitChildNodes: true,
      child: ColoredBox(
        // The window's own face under the bevelled chrome, as every strip of buttons stands on there.
        color: ground,
        child: Padding(
          // With nothing at its foot, the circles run down under the panel laid there, and keep clear of it ([footRoom]).
          padding: EdgeInsetsDirectional.only(start: pad.left, top: pad.top, bottom: footed.isEmpty && footRoom > 0 ? 0 : pad.bottom + t.space(3)),
          child: Column(children: [
            Expanded(
              child: TravelScope(over: true, child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
                // In the person's own order, with their folders.
                child: ListenableBuilder(
                  listenable: order,
                  builder: (context, _) {
                    // Use one ordering from the core for both the animation and the rows it moves.
                    final present = _present;
                    final slots = order.arrange(present);
                    return GlideScope(
                      order: [for (final slot in slots) slot.folder?.id ?? slot.items.single],
                      child: CustomScrollView(key: const PageStorageKey('rail-circles'), slivers: [
                        ...head,
                        SliverPadding(
                          padding: EdgeInsets.only(bottom: footRoom),
                          sliver: SliverList.list(children: [...beforeCircles, ..._arranged(context, order, rings, present, slots)]),
                        ),
                      ]),
                    );
                  },
                ),
              )),
            ),
            if (footed.isNotEmpty) ...[
              rule,
              Column(mainAxisSize: MainAxisSize.min, spacing: gap, children: [
                for (final item in footed) ...[
                  if (item.id == 'settings' && onProfile != null) ProfileBubble(key: const ValueKey('rail-profile'), onOpenProfile: onProfile!),
                  NavRing(key: ValueKey('rail-${item.id}'), item: item, shown: item.id == active, onPressed: () => onSelect(item.id)),
                ],
              ]),
            ],
          ]),
        ),
      ),
    ));
  }
}

/// Graphite keeps the same hit area as themes with halos, leaving the face
/// and any unread or mention count unobstructed.
class _CircleRing extends StatelessWidget {
  const _CircleRing({super.key, required this.circle, required this.open, required this.onPress, required this.onMenu});
  final Circle circle;
  final bool open;
  final VoidCallback onPress;

  /// Its menu, on a right click. A held finger takes it to move it (_RailEntry), which brings up the menu itself where
  /// the finger is lifted without moving.
  final VoidCallback onMenu;

  /// The gap between the face and its halo, and the halo's width.
  static const gap = 3.0, halo = 2.0;

  /// Its counts are its own to follow: a message in one circle draws that circle's ring again, where its count is
  /// another, and no more of the rail.
  @override
  Widget build(BuildContext context) =>
      Watched(listenable: Voice.instance, of: () => [Circles.instance.unread(circle), Circles.instance.mentions(circle)], builder: _ring);

  Widget _ring(BuildContext context) {
    final t = context.tokens;
    final ring = t.len('app-rail-ring');
    final circles = Circles.instance;
    final unread = circles.unread(circle);
    final mentions = circles.mentions(circle);
    final fast = t.graphite ? Duration.zero : t.duration('glacier-duration-fast');
    final ease = t.curve('glacier-ease-out');
    // Under the bevelled chrome (Dial-Up, Runestone): a square push button with the circle's face on it, as the
    // rail's own rings are there (lib/ui/shell/nav_bar.dart), held in while it is the one open, its count a small square.
    if (isBevelChrome(t)) {
      final c = DialupColors.of(t);
      final n = mentions > 0 ? mentions : (open ? 0 : unread);
      final tab = RetroButton(
        onPressed: onPress,
        semanticLabel: '${circle.name}${unread > 0 ? ', $unread unread' : ''}${open ? ', open' : ''}',
        toggled: open,
        face: open && !c.night ? c.lo : null,
        faceHeight: ring,
        minFaceWidth: ring,
        padding: EdgeInsets.zero,
        child: CircleFace.of(circle, size: ring * 0.62, ringed: false),
      );
      return HoverTip(
        message: circle.name,
        beside: true,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onSecondaryTapUp: (_) => onMenu(),
          child: SizedBox(
            width: NavRail.width(t),
            child: Center(
              child: n <= 0
                  ? tab
                  : Stack(clipBehavior: Clip.none, children: [
                      tab,
                      PositionedDirectional(end: -2, top: -2, child: IgnorePointer(child: ExcludeSemantics(child: DialupCount(key: ValueKey(mentions > 0 ? 'rail-mentions-${circle.seed}' : 'rail-unread-${circle.seed}'), count: n)))),
                    ]),
            ),
          ),
        ),
      );
    }
    return HoverTip(
      message: circle.name,
      beside: true,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapUp: (_) => onMenu(),
        child: GlacierPressable(
          onPressed: onPress,
          semanticLabel: '${circle.name}${unread > 0 ? ', $unread unread' : ''}${open ? ', open' : ''}',
          builder: (context, state) {
            return SizedBox(
              width: NavRail.width(t),
              height: ring + (gap + halo) * 2,
              child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
                // Uplink's own look has no halo at rest: the open one wears a ring of the page's ink, and the ring goes to the
                // next one opened (lib/ui/motion/travel.dart).
                if (t.graphite) RailMark(on: open, size: ring + (gap + halo) * 2),
                if (!t.graphite) GlacierScope(
                  attrs: {'hue': circle.hue},
                  child: Builder(builder: (context) {
                    final hue = settingsHue(context.tokens);
                    return AnimatedContainer(
                      key: ValueKey('rail-halo-${circle.seed}'),
                      duration: fast,
                      curve: ease,
                      width: ring + (gap + halo) * 2,
                      height: ring + (gap + halo) * 2,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: hue.withValues(alpha: open ? 1 : 0), width: halo),
                      ),
                    );
                  }),
                ),
                GlacierFocusRing(
                  visible: state.focused,
                  offset: gap + halo + 2,
                  color: t.color('app-ink'),
                  child: AnimatedScale(
                    scale: t.graphite ? 1 : state.pressed ? 0.94 : 1,
                    duration: fast,
                    curve: ease,
                    child: RepaintBoundary(
                      child: Lands(
                        id: Places.circle(circle.seed),
                        child: CircleFace.of(circle, size: ring, selected: open, ringed: false, playAnimation: state.hovered || state.pressed),
                      ),
                    ),
                  ),
                ),
                // How many are unread there, in a badge as the rings' counts are (GMFB-17, Matt: "the message bubble
                // icon in the sidebar should show the count in a unread badge same with circles"); red where someone
                // mentioned you, and then it is the mentions it counts.
                PositionedDirectional(
                  end: t.space(3) - 6,
                  bottom: 0,
                  child: RailCount(
                    of: ValueKey(mentions > 0 ? 'rail-mentions-${circle.seed}' : 'rail-unread-${circle.seed}'),
                    count: mentions > 0 ? mentions : (open ? 0 : unread),
                    color: mentions > 0 ? t.danger : t.color('app-ink'),
                    ink: mentions > 0 ? const Color(0xFFFFFFFF) : t.color('app-paper'),
                  ),
                ),
              ]),
            );
          },
        ),
      ),
    );
  }
}

/// The ring round the face that is open, in the rail's own mark: one for the whole rail, which travels.
class RailMark extends StatelessWidget {
  const RailMark({super.key, required this.on, required this.size});
  final bool on;
  final double size;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: TravelMark(
      on: on,
      color: const Color(0x00000000),
      border: context.tokens.color('app-ink'),
      line: _CircleRing.halo,
      radius: 999,
      child: SizedBox.square(dimension: size),
    ),
  );
}

/// A workspace as the rail has it: the network it is on, the workspace, and its counts.
@immutable
class RailWorkspace {
  const RailWorkspace({required this.network, required this.workspace, this.unread = 0, this.mentions = 0});
  final InboxNetwork network;
  final InboxWorkspace workspace;
  final int unread;
  final int mentions;
}

/// A workspace in the rail: its face (a rounded square, as Slack draws one, where a circle's is round), with the
/// network's mark at its corner, a halo round it while it is open as a circle's has, and its count: red for those that
/// name this account, else how many chats are unread.
class _WorkspaceRing extends StatelessWidget {
  const _WorkspaceRing({super.key, required this.rail, required this.open, required this.onPress, required this.onMenu});
  final RailWorkspace rail;
  final bool open;
  final VoidCallback onPress;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ring = t.len('app-rail-ring');
    final ws = rail.workspace;
    final unread = rail.unread, mentions = rail.mentions;
    final fast = t.graphite ? Duration.zero : t.duration('glacier-duration-fast');
    final ease = t.curve('glacier-ease-out');
    const gap = _CircleRing.gap, halo = _CircleRing.halo;
    // Muted as a whole in the service (a Discord server muted there): its face stands back, as a muted channel's name
    // does in it.
    final quiet = ws.mutedNow;
    final label = '${ws.name}, ${rail.network.name}${quiet ? ', muted' : ''}${unread > 0 ? ', $unread unread' : ''}${open ? ', open' : ''}';
    if (isBevelChrome(t)) {
      final n = mentions > 0 ? mentions : (open ? 0 : unread);
      final c = DialupColors.of(t);
      final tab = RetroButton(
        onPressed: onPress,
        semanticLabel: label,
        toggled: open,
        face: open && !c.night ? c.lo : null,
        faceHeight: ring,
        minFaceWidth: ring,
        padding: EdgeInsets.zero,
        child: Opacity(opacity: quiet && !open ? 0.5 : 1, child: WorkspaceFace(workspace: ws, size: ring * 0.62)),
      );
      return HoverTip(
        message: ws.name,
        beside: true,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onSecondaryTapUp: (_) => onMenu(),
          child: SizedBox(
            width: NavRail.width(t),
            child: Center(
              child: n <= 0
                  ? tab
                  : Stack(clipBehavior: Clip.none, children: [
                      tab,
                      PositionedDirectional(end: -2, top: -2, child: IgnorePointer(child: ExcludeSemantics(child: DialupCount(key: ValueKey(mentions > 0 ? 'rail-workspace-mentions-${ws.key}' : 'rail-workspace-unread-${ws.key}'), count: n)))),
                    ]),
            ),
          ),
        ),
      );
    }
    return HoverTip(
      message: ws.name,
      beside: true,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapUp: (_) => onMenu(),
        child: GlacierPressable(
          onPressed: onPress,
          semanticLabel: label,
          builder: (context, state) {
            final hue = workspaceInk(t, ws.network);
            final side = ring + (gap + halo) * 2;
            return SizedBox(
              width: NavRail.width(t),
              height: side,
              child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
                if (t.graphite) RailMark(on: open, size: ring + (gap + halo) * 2),
                if (!t.graphite) AnimatedContainer(
                  key: ValueKey('rail-workspace-halo-${ws.key}'),
                  duration: fast,
                  curve: ease,
                  width: side,
                  height: side,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(side * 0.3),
                    border: Border.all(color: hue.withValues(alpha: open ? 1 : 0), width: halo),
                  ),
                ),
                GlacierFocusRing(
                  visible: state.focused,
                  offset: gap + halo + 2,
                  color: t.color('app-ink'),
                  child: AnimatedScale(
                    scale: t.graphite ? 1 : state.pressed ? 0.94 : 1,
                    duration: fast,
                    curve: ease,
                    child: Opacity(key: ValueKey('rail-workspace-face-${ws.key}'), opacity: quiet && !open ? 0.5 : 1, child: t.graphite ? ClipOval(child: WorkspaceFace(workspace: ws, size: ring)) : WorkspaceFace(workspace: ws, size: ring)),
                  ),
                ),
                PositionedDirectional(
                  end: t.space(3) - 6,
                  bottom: 0,
                  child: RailCount(
                    of: ValueKey(mentions > 0 ? 'rail-workspace-mentions-${ws.key}' : 'rail-workspace-unread-${ws.key}'),
                    count: mentions > 0 ? mentions : (open ? 0 : unread),
                    color: mentions > 0 ? t.danger : t.color('app-ink'),
                    ink: mentions > 0 ? const Color(0xFFFFFFFF) : t.color('app-paper'),
                  ),
                ),
              ]),
            );
          },
        ),
      ),
    );
  }
}
