import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/gestures.dart' show kBackMouseButton, kForwardMouseButton;
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart' show Brightness, SystemUiOverlayStyle, HardwareKeyboard, KeyDownEvent, KeyEvent, KeyRepeatEvent, KeyUpEvent, LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' show NameChange, OpenFrom, OpenPlace, openText;

import '../motion/motion.dart';
import '../../account/account.dart' show Account;
import '../../analytics/analytics.dart' show AnalyticsWatch, UsageLayer;
import '../../app_lock/app_lock.dart';
import '../../app_state.dart';
import '../../chat/chat_list.dart' show archivedTextCount;
import 'package:uplink_core/uplink_core.dart' as core;
import '../../art/app_icon.dart';
import '../../art/loading_logo.dart';
import 'package:uplink_plugin_sdk/plugin_icon.dart';
import '../../circles/circles.dart';
import '../../circles/invite_word.dart';
import '../../circles/pending_link.dart';
import '../../desktop/links.dart' show DeskLinks;
import '../../desktop/mini_window.dart' show CallMini;
import '../../desktop/platform.dart' show MacPlatform;
import '../../drop/host.dart' show Transfers;
import '../../drop/screen.dart' show receiveDrop;
import '../../files/drive.dart' show Drive;
import '../../files/files_store.dart' show FilesStore, FileKind;
import '../../friends/buddies.dart';
import '../../friends/pending_add_link.dart';
import '../../inbox/account_helper.dart' show AccountHelper;
import '../../inbox/inbox.dart';
import '../../inbox/workspaces.dart';
import '../../invites/invite_relay.dart' show InviteRelayError;
import '../../app/keys.dart';
import '../../kit/gradient_fill.dart';
import '../../kit/graphite.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../market/market_state.dart';
import '../../me/me.dart';
import '../../net/circle_fallback.dart';
import '../../platform_info.dart';
import '../../plugins/catalog.dart';
import '../../plugins/pack/pack.dart' show InstalledPlugins, PackNotice, registryIdOf;
import '../../sms.dart';
import '../../app/sounds.dart';
import '../../store_build.dart';
import '../../tldr/dashboard.dart' show TldrScope;
import '../../topics/topic_suggestions.dart';
import '../../voice/channels.dart';
import '../../voice/friend_calls.dart';
import '../../voice/open_space.dart' show OpenSpaces;
import '../../voice/voice.dart' show VoiceChannel;
import '../people/add_me.dart' show askToAdd;
import '../calls/call_float.dart' show CallFloatLayer;
import '../calls/call_mini.dart' show toggleCallMini;
import '../network/circle_fallback_ui.dart' show askCircleRelayDirect;
import '../circles/alpha_invite.dart' show AlphaInviteBanner;
import '../circles/blend_invite.dart' show openBlendInvite;
import '../circles/circle_dock.dart';
import '../circles/circle_invite_card.dart' show CircleInviteBanner, circleLinkElsewhere, openCircleLink;
import '../circles/circle_screen.dart';
import '../circles/members_drawer.dart' show CircleMembersAside;
import '../circles/new_circle.dart';
import '../command_palette/command_palette.dart';
import '../common/common.dart';
import '../chat/compose.dart';
import '../inbox/connect_apps.dart' show connectHere, showConnect;
import '../inbox/connect_logos.dart' show ConnectLogos;
import '../people/contacts.dart';
import '../chat/conversations.dart';
import '../dialup/dialup.dart';
import '../../files/files.dart' show FilesHost, FilesSpaceScreen, MyFilesScreen, myFilesHere;
import '../account/desk_setup.dart' show DeskSetup;
import 'launch_gate.dart' show PhoneSplash;
import '../market/marketplace_screen.dart';
import '../chat/message_banner.dart';
import '../people/name_watch_words.dart';
import 'nav_bar.dart';
import 'nav_history.dart';
import 'nav_rail.dart';
import 'nav_style.dart';
import '../people/new_group.dart';
import '../chat/notes_screen.dart';
import '../people/profile.dart' show openProfileEditor;
import '../people/profile_bubble.dart' show ProfilePanel;
import '../settings/settings.dart';
import '../settings/settings_panes.dart' show settingsGroupLabel, settingsSections;
import '../settings/settings_shortcuts.dart' show KeyRecorder;
import '../shop/shop_page.dart' show ShopPage;
import '../chat/skeleton.dart' show SkeletonChat;
import '../space_designs/space_design.dart';
import '../people/special_badges.dart' show uplinkLogoIcon;
import 'split_handle.dart';
import '../common/swipe_back.dart';
import '../tldr/tldr_dashboard.dart' show TldrDashboard, TldrPane, TldrSwitch;
import '../people/username_prompt.dart' show maybePromptUsername;
import '../calls/voice_screen.dart';
import '../calls/watched.dart' show Look;
import '../wallet/wallet_home.dart' show WalletHome;
import 'whats_new.dart' show changelogSeenKey, showWhatsNewIfUpdated;
import '../people/your_callsign.dart' show showYourCallsign;
import 'window_chrome.dart';
import 'window_title.dart' show WindowTitle;
import '../workspace/workspace_screen.dart';

/// The app's one frame, on the phone and on a computer alike.
///
/// The list of conversations (lib/ui/chat/conversations.dart) and, beside it, a pane for what is opened from it: a
/// conversation, a new message, Settings. In a window [wideAt] wide or wider (a computer's, a tablet's, a folding
/// phone opened out) both are on the screen, the list down the side as the Mac's first had it; the conversation
/// open is marked in the list and draws no way back, since there is nowhere to go back to. In a narrower one (a
/// phone, a folding phone's cover) the list is the screen and what is opened slides over it, with its way back.
///
/// It is the same list and the same pane either way, each kept where it is as the window changes: a conversation
/// open on a folding phone's cover, a message half written in it, is still open and half written when the phone is
/// opened out, with the list now beside it.
///
/// Both are navigators. What a page in the pane opens (a contact's page, a picture, a sheet) opens over it in the
/// pane; the Archived list opens over the list in the list's place. Android's back closes what is in the pane
/// first, then goes back in the list, then leaves the app.
///
/// The way round is the pill floating at the list's foot (lib/ui/shell/nav_bar.dart), the one the Mac's sidebar has: a
/// new chat, the messages, the contacts, the archive with how many are in it, Settings. A new chat and the contacts
/// open in the pane; Messages, Archive and Settings are the list's place itself: the conversations, the archived ones,
/// or Settings' sections, with the page of the section chosen in the pane. Plugins has a full-width rail destination
/// as well as its Settings entry ([plugins]).
///
/// On a wide phone (a folding phone opened out, a tablet) the pill is not at the list's foot: it stands up at the
/// foot of a strip of its own down the window's right, as Ghost.md's dock does there. Ghost.md's floats over its
/// page; here it is given the strip, [NavPill.railWidth] wide, and the pane
/// ends where the strip begins, because a conversation's Send button and its newest messages are in the very corner
/// a floating one would cover. A computer keeps the pill along its sidebar's foot, as Matt asked for there.
class AppShell extends StatefulWidget {
  const AppShell({super.key, this.status, this.nothing, this.paneObservers = const [], this.inviteWords});

  /// Resolver for short circle links. Defaults to the connected relay.
  final InviteWords? inviteWords;

  /// Kept under the list's search field: on a computer, how the phone is connected.
  final Widget? status;

  /// What the pane says while nothing is open in it and the window is wide. "Choose a conversation" where not given.
  final WidgetBuilder? nothing;

  /// Told of the pages that open in the pane: the look for a newer version (lib/ui/shell/update_banner.dart).
  final List<NavigatorObserver> paneObservers;

  /// How wide a window is, in logical pixels, before the list and the pane stand side by side. A phone held
  /// upright is 360 to 430; a folding phone opened out is 700 or more.
  static const wideAt = 640.0;

  /// On Android the strip under the status bar is one tone across the whole window, over every page ([_StatusStrip]);
  /// on an iPhone a page open over the list has the bar for its own. Asked of the target platform, which a test may
  /// set, and never in a browser.
  static bool get androidBar => !PlatformInfo.isWeb && defaultTargetPlatform == TargetPlatform.android;

  /// How much of a wide window the list takes: as the Mac's has it, less where the window is only just wide.
  /// At least wide enough for the list's toggle and its filter side by side.
  /// How wide the room beside a rail must be (the window, less the navigation rail where there is one) for a
  /// circle's members to stand beside the chat as a third column, the list and the chat being the other two. In a
  /// narrower one they are behind the members button and open over the page's end, as on a phone: an unfolded Galaxy
  /// Z Fold 8 is 933 across on its side and 704 upright. A computer's window and a
  /// tablet on its side are wider than this, and keep the three.
  static const membersBesideAt = 1000.0;

  static double sideWidth(double width) => (width * 0.4).clamp(320.0, 380.0);

  /// The list's width where the person has dragged it (lib/ui/shell/split_handle.dart): from 260, so a narrow list is still
  /// a list, to what leaves the pane 360, so a conversation is still readable beside it.
  static double sideWidthAt(double width, double? dragged) {
    if (dragged == null) return sideWidth(width);
    final most = (width - 360.0).clamp(260.0, double.infinity);
    return dragged.clamp(260.0, most);
  }

  /// The narrowest a circle's members are dragged beside the chat: a name is still read beside its face.
  static const membersLeast = 200.0;

  /// How wide a circle's members are beside the chat (CircleMembersAside): as the aside is made, or where the person
  /// has dragged the line between them (lib/ui/shell/split_handle.dart), from [membersLeast] to what leaves the chat 360 of
  /// the [room] the two share, the line between them counted, so what is said is still readable beside it.
  static double membersWidthAt(Tokens t, double room, double? dragged) {
    if (dragged == null) return CircleMembersAside.widthOf(t);
    final most = (room - 360.0 - 1).clamp(membersLeast, double.infinity);
    return dragged.clamp(membersLeast, most);
  }

  /// How wide a thread in the aside is beside the chat (ThreadAside): as the aside is made for a pane [room] wide
  /// ([ShellAside.widthIn]), or where the person has dragged the line between them, from [ShellAside.least] to what
  /// leaves the chat 360, the line counted.
  static double threadWidthAt(double room, double? dragged) {
    if (dragged == null) return ShellAside.widthIn(room);
    final most = (room - 360.0 - 1).clamp(ShellAside.least, double.infinity);
    return dragged.clamp(ShellAside.least, most);
  }

  /// The list, or the pane, as a part of the accessibility tree of its own, in a browser. Every page in either has a
  /// barrier under it that takes out of that tree whatever was drawn before it, and with nothing between them the
  /// pane's reached the list and the list's reached the rail: neither could be found by a screen reader, or by a
  /// script driving the page (tool/web/e2e.mjs). On the other platforms the tree is left as it has been.
  static Widget _apart(Widget pages) => PlatformInfo.isWeb ? Semantics(container: true, child: pages) : pages;

  /// What the pane shows now, by the name it was shown with ("inbox:slack:T1-C1"), or null: for a list that marks the
  /// row open (a workspace's, lib/ui/workspace/workspace_screen.dart).
  static final paneShown = ValueNotifier<String?>(null);

  /// The shell this page is in, to open things with; null on a page shown with none (a test of one screen).
  static AppShellState? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<_ShellScope>()?.shell;

  /// Whether the list and the pane are side by side. The page asking is built again when that changes.
  static bool wideOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_ShellScope>(aspect: _Ask.wide)?.wide ?? false;

  /// Whether the list can be put away or brought back now ([AppShellState.canToggleSide]): for a page that shows the
  /// way to. The page asking is built again when that changes.
  static bool canToggleSideOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_ShellScope>(aspect: _Ask.toggle)?.canToggle ?? false;

  /// The sidebar belonging to the current My files route. Null on a phone or when the sidebar is hidden.
  static ValueNotifier<Widget?>? filesSidebarOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_ShellScope>(aspect: _Ask.filesSidebar);
    return scope != null && ModalRoute.of(context) == scope.shell._open ? scope.filesSidebar : null;
  }

  /// Opens [builder]'s page over the page [context] is on, in the navigator it is in, slid in from the end as [push]
  /// does (still under Dial-Up's look), and where it is over the list a finger can pull it back off, as the pane's own
  /// pages can (SwipeBackRoute, GMFB-79): Plugins' pages over its list (lib/ui/market/marketplace_screen.dart), which
  /// were the Marketplace's own pane pages, and swiped off, until it was Settings › Plugins (review, 2026-12-04).
  static Future<T?> pushOver<T>(BuildContext context, WidgetBuilder builder) {
    final still = isBevelChrome(context.tokens);
    return Navigator.of(context).push<T>(SwipeBackRoute<T>(
      transitionDuration: still ? Duration.zero : const Duration(milliseconds: 260),
      reverseTransitionDuration: still ? Duration.zero : const Duration(milliseconds: 220),
      pageBuilder: (context, _, _) => builder(context),
      transitionsBuilder: AppShellState._slide,
      swipeable: AppShellState._overList,
    ));
  }

  /// What is in the aside at the window's end, by its [ShellAside.id] (a thread's: lib/ui/chat/thread_aside.dart); null
  /// with nothing there or no shell. The page asking is built again when that changes.
  static String? asideOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_ShellScope>(aspect: _Ask.aside)?.aside;

  /// Whether the pill stands up at the window's right, not along the list's foot: a wide phone's window, tall
  /// enough for it. The page asking is built again when that changes.
  static bool railOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_ShellScope>(aspect: _Ask.rail)?.rail ?? false;

  /// How much of its end a list in the list's place leaves clear for the pill: the pill's own height and room
  /// where it floats there, a step where it stands at the window's right instead.
  static double pillRoom(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_ShellScope>(aspect: _Ask.pillRoom);
    final t = context.tokens;
    // Dial-Up's taskbar stands under the list rather than floating over it: the list's own well ends above it. With
    // the rail there is no taskbar, and the well runs to the window's foot as the pane beside it does.
    // Beside the rail with your profile panel laid over the list's foot (ProfilePanel), its room, under every look.
    // And the fade over it: at their end what is last stands clear of the fade, and only what scrolls on fades.
    if (scope?.panel ?? false) return ProfilePanel.roomOf(t) + (isBevelChrome(t) ? 0 : ProfilePanel.fadeOf(t));
    if (isBevelChrome(t)) return (scope?.rail ?? false) ? 0 : NavPill.taskbarHeight;
    if (scope?.rail ?? false) return t.space(4);
    // Stood up in the list's corner: the list's last rows scroll clear of the whole column, as Ghost.md's pages
    // keep room for its dock.
    if (scope?.docked ?? false) return NavPill.railHeight(t, scope!.rings);
    return NavPill.clearance(t);
  }

  /// Whether the pill stands up in the corner of a phone's narrow screen (a folding phone folded), floating over
  /// the list's end as Ghost.md's dock floats over its page. The page asking is built again when that changes.
  static bool dockedOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_ShellScope>(aspect: _Ask.docked)?.docked ?? false;

  /// The conversation open in the pane, or null. The page asking is built again when that changes.
  static int? threadOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_ShellScope>(aspect: _Ask.thread)?.thread;

  /// What else is open in the pane by its name (a Signal or Telegram chat: `inbox:<network>:<chat>`), or null. The
  /// page asking is built again when that changes.
  static String? showingOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_ShellScope>(aspect: _Ask.showing)?.showing;

  /// What is kept under the list's search field ([status]), or null. The widget asking is built again when that changes:
  /// one of its own round the line, not the whole list, since a computer makes the line anew at each word of its link.
  static Widget? statusOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_ShellScope>(aspect: _Ask.status)?.status;

  @override
  State<AppShell> createState() => AppShellState();
}

/// A page's animation on its curves: easing out as it comes, easing in as it goes, by which way [parent] is going as
/// it is read. What a curved animation made anew at each frame gave (AppShellState._slid), a page turned back half way
/// included, with nothing of its own listening to [parent], so nothing to dispose.
class _SlideCurve extends Animation<double> with AnimationWithParentMixin<double> {
  _SlideCurve(this.parent);

  @override
  final Animation<double> parent;

  @override
  double get value {
    final t = parent.value;
    if (t == 0.0 || t == 1.0) return t;
    return (parent.status == AnimationStatus.reverse ? Curves.easeInCubic : Curves.easeOutCubic).transform(t);
  }
}

/// How large the pill is once the list under it is scrolled down, of its own size: Ghost.md's dock's
/// (lib/shell/page_dock.dart `dockScrolledScale` there), and within this many pixels of the top is the top.
const double pillScrolledScale = 0.8;
const double pillTopSlack = 4;

/// The frame's state, public so pages can reach it ([AppShell.maybeOf], [live]): what is open in the pane and in the
/// list's place, and the ways to open and close them.
class AppShellState extends State<AppShell> with SingleTickerProviderStateMixin {
  /// The frame on the screen, for what has no context of its own to find it by (the API, lib/api/methods.dart).
  static AppShellState? live;
  Transfers? _transfers;
  TopicSuggestions? _topics;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A choice or the look changed: the pages are made again with it, some told of it no other way.
    _sidePages = _panePages = null;
    _membersAside = null;
    final app = AppState.of(context);
    // Follow new arrivals even while TL;DR is closed.
    if (!identical(_topics?.app, app)) {
      _topics?.detach();
      _topics = TopicSuggestions.of(app)..attach();
    }
    if (!identical(_transfers?.app, app)) {
      _transfers = Transfers.bind(app, (message) {
        if (mounted) toast(context, message);
      });
    }
  }

  /// The list's width as dragged, kept between runs (PaneWidth 'list'); null for the width it is made with.
  double? _dragged;

  /// A circle's members' width beside the chat as dragged, kept the same way (PaneWidth 'members'), one width for
  /// every circle; null for the width the aside is made with.
  double? _membersDragged;

  /// The thread's width in the aside where the person has dragged it (AppShell.threadWidthAt), kept as 'thread'.
  double? _threadDragged;

  /// The pill, sized as Ghost.md's dock is: its
  /// whole size at the list's top, four fifths once the person scrolls it down, and whole again only when the list is
  /// back at its top, whoever took it there. A scroll the app makes (a jump back to where it was) leaves it as it is;
  /// so does one across the page or inside something in it. Shrinks in the kit's fast duration, grows in its normal
  /// one, both easing out; at once under reduced motion. On a computer, as Ghost.md's desktop dock, it rests at the
  /// smaller size. 0 whole, 1 small.
  late final AnimationController _small = AnimationController(vsync: this, value: Sms.computer ? 1 : 0);
  late final Animation<double> _pillScale = _small.drive(Tween<double>(begin: 1, end: pillScrolledScale));
  double _smallGoal = Sms.computer ? 1 : 0;

  /// Every scroll under the frame: the page's own list back at its top makes the pill whole, the person scrolling it
  /// down makes it small. Never claims the notification.
  bool _pillHeard(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final m = n.metrics;
    if (!m.hasPixels || m.pixels <= m.minScrollExtent + pillTopSlack) {
      _pillGo(0);
      return false;
    }
    final theirs = switch (n) {
      UserScrollNotification(:final direction) => direction != ScrollDirection.idle,
      ScrollStartNotification(:final dragDetails) => dragDetails != null,
      ScrollUpdateNotification(:final dragDetails) => dragDetails != null,
      _ => false,
    };
    if (theirs) _pillGo(1);
    return false;
  }

  /// Moves the pill towards whole (0) or small (1); always small on a computer.
  void _pillGo(double goal) {
    if (Sms.computer) goal = 1;
    if (_smallGoal == goal || !mounted) return;
    _smallGoal = goal;
    final t = context.tokens;
    if (t.reducedMotion) {
      _small.value = goal;
      return;
    }
    _small.animateTo(goal, duration: t.duration(goal == 1 ? 'glacier-duration-fast' : 'glacier-duration-normal'), curve: t.curve('glacier-ease-out'));
  }

  /// The frame's two navigators: the pane's pages, and what stands in the list's place.
  final _pane = GlobalKey<NavigatorState>();
  final _side = GlobalKey<NavigatorState>();

  /// Both as the frame last made them, and the members beside the chat, handed to it again as they are until a choice
  /// or the look changes ([didChangeDependencies]). A navigator given anew makes every page in it again, so each draw
  /// of the frame (a page opened, the window dragged wider) made a circle's whole list and walked every message of
  /// its spaces for the members (the sixth performance audit, shell21). What a page takes from the frame it asks for
  /// itself ([AppShell.wideOf] and the rest), and is told as that changes.
  Widget? _sidePages, _panePages;
  CircleMembersAside? _membersAside;

  /// Which page is open, for usage events (lib/analytics): the list's and the pane's Navigators are the frame's own,
  /// so the app's watch on its root Navigator never saw a conversation, a circle or Settings open (found 2026-11-30:
  /// every page on a phone was `_Home`). The pane with nothing in it is the list under it.
  final _sideWatch = AnalyticsWatch(layer: UsageLayer.list);
  final _paneWatch = AnalyticsWatch(layer: UsageLayer.pane);
  late final List<NavigatorObserver> _paneObservers = [...widget.paneObservers, _paneWatch, NavTold(_placeSoon)];
  late final List<NavigatorObserver> _sideObservers = [_sideWatch, NavTold(_placeSoon)];

  /// Where the window has been, for Back and Forward (lib/ui/shell/nav_history.dart): the title strip's arrows, the keys
  /// (KeyCommand.back, KeyCommand.forward) and a mouse's side buttons.
  late final NavHistory history = NavHistory(goBack: back, goForward: forward, toggleSide: toggleSide, goTo: (place) {
    if (!mounted || _somethingOver) return;
    if (!_stepping && _seen != null) history.visit(_place);
    final index = history.places.indexOf(place);
    if (index >= 0 && index != history.at) _step(index - history.at);
  });

  /// The pane's page as [show] was given it, and the section it was said to be: what a step back to it opens again.
  Widget? _page;

  // One per opening, so a departing page cannot publish its folders into the next account's sidebar.
  ValueNotifier<Widget?>? _filesSidebar;
  String? _section;

  /// A step is being made: the place the frame comes to rest on is the one stepped to, not a new one.
  bool _stepping = false;

  /// The place last seen, not yet written: it is written once the frame has shown it twice running, so what is passed
  /// through on the way somewhere (a circle's list before its first space opens beside it) is no place of its own.
  NavPlace? _seen;
  bool _placeDue = false;

  /// What is in the list's place and the pane now.
  String get _historyTitle {
    if (settingsOpen || _showing == 'settings') return _section == null ? 'Settings' : 'Settings · $_section';
    final name = WindowTitle.now.value;
    if (_open != null) {
      if (_showing == 'circle' && _circleSeed != null) {
        final circle = Circles.instance.bySeed(_circleSeed!);
        final index = circle == null ? null : core.windowSpace(seeds: [for (final s in circle.spaces) s.seed], last: openCircleSpaceSeed.value, fallback: false);
        final space = index == null ? null : circle!.spaces[index];
        if (circle != null && space != null) return '${circle.name} · ${circle.channelOf(space).name}';
      }
      if (_showing == 'new') return 'New conversation';
      if (_showing?.startsWith('files:') == true) return 'Files';
      if (name != null) return name;
      final kind = _showing?.split(':').first;
      return kind == null || kind.isEmpty ? 'Conversation' : '${kind[0].toUpperCase()}${kind.substring(1)}';
    }
    if (circleOpen) return name ?? 'Circle';
    if (_workspace != null) return _workspaceScope?.name ?? 'Workspace';
    return _archivedOpen ? 'Archive' : 'Messages';
  }

  String get _historySide => core.windowSide(settings: settingsOpen, circle: circleOpen ? _circleSeed : null, workspace: _workspaceKey, archive: _archivedOpen);

  NavPlace get _place => NavPlace(
        title: _historyTitle,
        side: _historySide,
        page: _open == null ? null : _page,
        thread: _open == null ? null : _thread,
        showing: _open == null ? null : _showing,
        section: _open == null ? null : _section,
        space: _open != null && _showing == 'circle' ? openCircleSpaceSeed.value : null,
      );

  /// The page on top of [nav], or null.
  static Route<dynamic>? _top(NavigatorState? nav) {
    Route<dynamic>? top;
    nav?.popUntil((r) {
      top ??= r;
      return true;
    });
    return top;
  }

  /// Whether something stands over the place shown: a page opened over the pane's (a conversation's details), or one
  /// over the list that is none of the frame's own.
  bool get _somethingOver {
    final open = _open;
    if (open != null && open.isActive && !open.isCurrent) return true;
    final top = _top(_side.currentState);
    return top != null && !top.isFirst && top != _archive && top != _settings && top != _circle && top != _workspace;
  }

  /// A page came or went: the place is looked at once this frame is drawn.
  void _placeSoon() {
    if (_placeDue) return;
    _placeDue = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _placeDue = false;
      if (mounted) _placeLook();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _placeLook() {
    history.over = _somethingOver;
    final place = _place;
    final seen = _seen;
    if (seen == null || !seen.same(place)) {
      // New since the last look: written if it is still the place a frame on.
      _seen = place;
      _placeSoon();
      return;
    }
    _seen = place;
    if (_stepping) {
      _stepping = false;
      history.settle(place);
    } else {
      history.visit(place);
    }
  }

  /// Back: what is open over the place shown is closed, else the window goes to the place before this one. False
  /// where there is nothing to go back to.
  bool back() {
    if (_somethingOver) {
      final open = _open;
      final pane = open != null && open.isActive && !open.isCurrent;
      (pane ? _pane : _side).currentState?.maybePop();
      return true;
    }
    return _step(-1);
  }

  /// Forward: to the place Back was pressed on. False where there is none.
  bool forward() => !_somethingOver && _step(1);

  bool _step(int by) {
    // A place seen and not yet written is written first, so it is the one stepped from.
    if (!_stepping && _seen != null) history.visit(_place);
    while (true) {
      final to = history.step(by);
      if (to == null) return false;
      // Skip circles left since, and workspaces hidden or signed out since.
      final seed = to.circle;
      final circle = seed == null ? null : Circles.instance.bySeed(seed);
      final key = to.workspace;
      final workspaces = key == null ? null : railWorkspaces();
      final index = workspaces == null ? null : core.pageItem([for (final item in workspaces) item.$2.key], key);
      final workspace = index == null ? null : workspaces![index];
      if (core.pageSkipPlace(
        circle: seed != null, foundCircle: circle != null, workspace: key != null, foundWorkspace: workspace != null,
      )) {
        history.drop(by: by);
        by = by.sign;
        continue;
      }
      _goTo(to, circle, workspace);
      return true;
    }
  }

  /// Makes the window [to] again: the list's place first, then the pane's page as it was opened.
  void _goTo(NavPlace to, Circle? circle, (InboxNetwork, InboxWorkspace)? workspace) {
    _stepping = true;
    if (to.side != 'settings' && settingsOpen) closeSettings();
    switch (to.side) {
      case 'archive':
        // Opening a circle removes the Archive route, even if Back arrives
        // before its popped callback has cleared the old reference.
        go('archive');
      case 'settings':
        _settingsList();
      case 'messages':
        home();
      default:
        if (circle != null && (_circleSeed != circle.seed || !circleOpen)) openCircle(circle, bare: true);
        if (workspace != null && _workspaceKey != workspace.$2.key) openWorkspace(workspace.$1, workspace.$2, bare: true);
    }
    final page = to.page;
    if (page == null) {
      close();
    } else {
      if (to.space != null) openCircleSpaceSeed.value = to.space;
      show(page, thread: to.thread, showing: to.showing, section: to.section);
    }
    _placeSoon();
  }

  /// The page open in the pane, and the conversation it is where it is one. Null: nothing is open.
  PageRouteBuilder<void>? _open;
  int? _thread;

  /// Which of the pill's rings the pane's page is, where it is one: 'new', 'contacts' or 'settings'.
  String? _showing;

  /// The Archived list, while it is open in the list's place.
  Route<void>? _archive;
  bool get _archivedOpen => _archive?.isActive == true;

  /// Settings' list of sections, while it is open in the list's place: the page of the
  /// section chosen is the pane's, beside it in a wide window and over it on a phone.
  Route<void>? _settings;

  /// Whether Settings is open in the list's place.
  bool get settingsOpen => _settings != null;

  /// A circle, while it is open in the list's place, with a way back at its top; its spaces open in the pane.
  Route<void>? _circle;
  bool get circleOpen => _circle != null;

  /// The seed of the circle open in the list's place, or null.
  String? get openCircleSeed => _circleSeed;

  /// What the pane shows, by the name it was shown with; null with nothing there.
  String? get paneShowing => _open == null ? null : _showing;

  /// The workspace open in the list's place ("slack:T0123"; lib/inbox/workspaces.dart), or null, and its page.
  String? get openWorkspaceKey => _workspaceKey;
  String? get _workspaceKey => _workspaceScope?.key;
  Route<void>? _workspace;

  // The conversation list stays mounted underneath the workspace.
  (AccountHelper, String)? get _slackWorkspace {
    final scope = _workspaceScope;
    final n = scope?.network;
    return n is AccountHelper && n.id == 'slack' && _workspace?.isCurrent == true ? (n, scope!.id) : null;
  }

  int? get workspaceUnread => switch (_slackWorkspace) {
    (final n, final team) => n.unreadInWorkspace(team).length,
    null => null,
  };

  String? get _circleSeed => _circleScope?.id;
  TldrScope? _circleScope, _workspaceScope;

  /// The circle whose members are in the aside at the window's end, by its seed; null with none there.
  String? get circleMembersOpen => _membersOf;
  String? _membersOf;

  /// How wide what stands at the window's end is, or was: it keeps its width while it leaves.
  double _asideW = 0;

  /// Opens [c]'s members in the aside, or puts the aside away where it is theirs already.
  void toggleCircleMembers(Circle c) => setState(() {
        _membersOf = _membersOf == c.seed ? null : c.seed;
        // The aside holds one thing: a thread there gives way.
        if (_membersOf != null) {
          _aside = null;
          _asideFor = null;
        }
      });

  /// Puts the members aside away.
  void closeCircleMembers() {
    if (_membersOf != null) setState(() => _membersOf = null);
  }

  /// What else is in the aside at the window's end, beside what the pane shows: a thread (lib/ui/chat/thread_aside.dart).
  /// One thing at a time is there: it takes the members' place and they take its. It belongs to the page the pane
  /// showed as it was opened
  /// ([_asideFor]) and goes with that page.
  ShellAside? _aside;
  Route<void>? _asideFor;

  /// The aside as it stands: null with none, or once the page it was opened beside has gone.
  ShellAside? get _asideNow => _aside != null && _open != null && identical(_asideFor, _open) ? _aside : null;

  /// What is in the aside by its [ShellAside.id]; null with nothing there.
  String? get asideOpen => _asideNow?.id;

  /// [asideOpen], for a chat to listen to: only one of its messages is drawn otherwise beside its thread, and told as
  /// whoever asks the frame is ([AppShell.asideOf]), it drew them all.
  final asideShown = ValueNotifier<String?>(null);

  /// Nothing is put in the aside or taken out of it, nor the page it is beside opened or closed, but in here.
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    asideShown.value = asideOpen;
  }

  /// Puts [aside] in the aside at the window's end, in place of whatever is there. False, and nothing done, where the
  /// pane is empty: an aside is beside something, and whoever asked shows it some other way.
  bool openAside(ShellAside aside) {
    if (_open == null) return false;
    setState(() {
      _aside = aside;
      _asideFor = _open;
      _membersOf = null;
    });
    return true;
  }

  /// Puts the aside away: whatever is there, or only [id]'s. Safe to ask while the frame is being built (a page that
  /// opened one, going): it goes once the frame is drawn.
  void closeAside([String? id]) {
    bool there() => mounted && _aside != null && (id == null || _aside!.id == id);
    if (!there()) return;
    void put() {
      if (there()) {
        setState(() {
          _aside = null;
          _asideFor = null;
        });
      }
    }

    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => put());
    } else {
      put();
    }
  }

  /// The section of Settings whose page is in the pane, or null: the row Settings' list marks.
  final settingsSection = ValueNotifier<String?>(null);

  /// How many conversations are archived, as the list last counted them: said in the Archive ring's menu.
  final archived = ValueNotifier<int>(0);

  /// How many archived texts are unread, as the list last counted them ([countArchivedUnread]). The number on the
  /// Archive ring is these and the networks' archived chats that are unread ([_archiveBadge]): the count of what is
  /// in the archive never fell when it was read (GMFB-14, @kevin: "I have notifications showing on my archive but I
  /// have read all of the messages in the archive to try to clear it and nothing happens").
  final archivedUnread = ValueNotifier<int>(0);

  /// How many conversations in Messages are unread, as the list last counted them: the number on the Messages ring
  /// (GMFB-17, Matt, Android 0.12.3: "When messages have unreads the message bubble icon in the sidebar should show the
  /// count in a unread badge same with circles"). Texts, network chats and spaces' chats alike, as the list's own Mark
  /// all as read counts them, and only those Messages shows (a hidden kind's are not counted).
  final messagesUnread = ValueNotifier<int>(0);

  /// Counts the archived texts that are unread again; the list does as it loads, and so does marking them read.
  Future<void> countArchivedUnread() async {
    try {
      final page = await Sms.instance.conversationsPage(archived: true);
      archivedUnread.value = archivedTextCount(page.items);
    } catch (_) {}
  }

  /// The number on the Archive ring: archived conversations with something unread, texts and networks' alike.
  int get _archiveBadge => archivedUnread.value + _archivedElsewhere;

  /// The networks' share of [_archiveBadge].
  int get _archivedElsewhere => core.listArchiveRead([
    for (final n in Inbox.instance.ready) for (final c in n.archivedChats) (key: 'n:${c.network}:${c.id}', unread: c.unread > 0),
  ]).length;

  /// Goes up when what the rail and the pill draw from the linked networks is another ([_networkFacts]), and only then.
  /// The networks tell of every message, receipt, typing and presence in every chat of every server, and the whole
  /// rail was built again for each of them, on a phone under a page that covers it too (the sixth performance audit,
  /// shell1).
  final _networkNews = ValueNotifier<int>(0);
  Look? _networkLook;
  Listenable? _networksLooked;

  /// Everything the navigation drawn now takes from the linked networks. A pill: how many archived chats are unread,
  /// the number on its Archive ring. The rail, which has no such ring ([_archiveRing]): each workspace on it with its
  /// network, its counts and whether it is muted now.
  List<Object?> _networkFacts() => _archiveRing
      ? [_archivedElsewhere]
      : [
          for (final (n, ws, counts) in railWorkspaceCounts()) ...[n, ws, ws.domain, ws.url, ws.me, ws.myName, ws.mutedNow, counts],
        ];

  /// [_networkNews], following the networks the app has now: asked for as the navigation is built, so other networks
  /// or another helper store put in their place (a test's) are followed from the frame's next build, as they were. The
  /// rail and the pill say what they have drawn as they are built (Look.drawn), whatever built them.
  Listenable get _networksDrawn {
    final changes = Inbox.instance.changes;
    if (!identical(changes, _networksLooked)) {
      _networkLook?.dispose();
      _networksLooked = changes;
      _networkLook = Look(changes, _networkFacts, () => _networkNews.value++);
    }
    return _networkNews;
  }

  /// The same number, for the Archived row at the foot of Messages, which is the way to the archive beside the rail
  /// (lib/ui/chat/conversations.dart): the rail has no Archive ring.
  int get archiveUnread => _archiveBadge;

  /// Everything in the archive marked read, as the Archive ring's menu does: for the Archived row's menu beside the rail.
  Future<void> markArchiveRead() => _archiveRead();

  /// Whether the navigation as last drawn has an Archive ring, which wears the archive's unread count: the pills
  /// have, the rail has not. The rail's answer until
  /// the frame is first drawn, the rail being what a device that never chose has ([NavStyle.fallback]).
  bool _archiveRing = NavStyle.fallback != NavStyle.rail;

  /// The number for the Mac's dock icon: the numbers the navigation wears, added up, so that whatever the dock counts
  /// can be seen in the app. What is unread in Messages and in every circle, and what is unread in the archive only
  /// where an Archive ring says so ([_archiveRing]).
  ///
  /// Beside the rail the archive was counted too, though nothing there shows it but the Archived row under the last
  /// conversation of Messages: two archived texts nobody had read stood on the dock with Messages and every circle
  /// read, and Mark all read, which is Messages' own, could not clear them. An archived conversation is put away: it
  /// makes no notification and no sound either (lib/desktop/remote.dart, lib/inbox/alerts.dart), and its row still
  /// says how many of them are unread.
  ///
  /// And the friend requests that wait for an answer, which the Contacts ring wears ([Buddies.waiting]).
  @visibleForTesting
  int get dockCount => core.listDock(
    messages: messagesUnread.value, archive: _archiveRing ? _archiveBadge : null,
    circles: [for (final c in Circles.instance.all) Circles.instance.unread(c)], requests: Buddies.instance.waiting,
  );

  /// The Mac's dock icon badge ([dockCount]). Sent only when the number changes: what it listens to (calls among
  /// them) tells of far more than unread counts.
  void _updateBadge() {
    if (!PlatformInfo.isMacOS) return;
    final n = dockCount;
    if (n == _badgeShown) return;
    _badgeShown = n;
    unawaited(MacPlatform.setBadge(n));
  }

  /// The number last put on the dock icon; null before the first.
  int? _badgeShown;

  bool _wide = false;

  /// Whether a circle's members stand beside the chat as the window is now ([AppShell.membersBesideAt]); set as the
  /// frame is built.
  bool _membersBeside = false;

  /// Whether a page covers the list, as the frame was last drawn.
  bool _covered = false;

  /// Whether Android's back has something to close in the pane, and something to go back from in the list. Only the
  /// frame's PopScope follows them: as the frame's own state, a page opened into an empty pane drew it all once more.
  final _paneBack = ValueNotifier<bool>(false), _sideBack = ValueNotifier<bool>(false);
  late final Listenable _backs = Listenable.merge([_paneBack, _sideBack]);

  /// Told each time the pane's page closes or gives way to another: the list reads its conversations again, as it
  /// did on a phone whenever a conversation was come back from.
  final closed = ValueNotifier<int>(0);

  /// The conversation open in the pane, or null.
  int? get thread => _thread;

  /// Whether the list and the pane are side by side.
  bool get wide => _wide;

  /// The hangout whose call this device is in, as last drawn: the list's place and the pill's change with it.
  String? _inHangout;

  /// The pane shows the space whose call this device is in (a circle's space opened beside its list).
  bool get _paneShowsCall {
    final s = Voice.instance.session;
    return s != null && s.channel.hangout && _showing == 'circle' && openCircleSpaceSeed.value == s.channel.seed;
  }

  /// Draws the frame again when this device comes into or leaves a hangout's call, and for nothing else of a call's.
  void _voiceChanged() {
    final s = Voice.instance.session;
    final now = s != null && s.channel.hangout ? s.channel.room : null;
    if (now != _inHangout && mounted) setState(() => _inHangout = now);
  }

  @override
  void initState() {
    super.initState();
    live = this;
    // Asked here, over the app's pages, before a circle's only relay up is reached straight from this device
    // (lib/net/circle_fallback.dart).
    CircleFallback.instance.confirm = (host) async => mounted && await askCircleRelayDirect(context, host);
    // Told once this frame is drawn: the title strip, which listens, is being built with it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) NavHistory.live.value = history;
    });
    // The keyboard's commands and push to talk, heard on every page (lib/app/keys.dart).
    HardwareKeyboard.instance.addHandler(_key);
    Voice.instance.shape.addListener(_voiceChanged);
    FriendCalls.instance.ended.addListener(_callEnded);
    _ringActions = Sms.instance.ringAction.stream.listen(_ringAction);
    Circles.instance.removedFrom.addListener(_removed);
    _endings = AccountHelper.endings.listen(_networkEnded);
    _joins = Circles.instance.joined.listen(_someoneJoined);
    Circles.instance.addListener(_landIfReady);
    // A circle came into a blend this device may manage: said, since nothing else told the host's admins it had
    // (lib/circles/blends.dart onCame).
    Circles.instance.blends.onCame = (seed, circle, space) {
      if (mounted) toast(context, '{circle} joined {blend}'.tf({'circle': circle, 'blend': space}));
    };
    // A circle's link held while the app was being set up, or copied by the invite page before the app was got
    // (lib/circles/pending_link.dart): the circle joined and opened, now there is a list to open it in.
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_takeHeldLink()));
    // Someone with no username is asked to pick one, in a drawer (lib/ui/people/username_prompt.dart).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) maybePromptUsername(context);
    });
    // A pass can credit a signup, but sending its friend request is always a separate choice.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (PendingAddLink.link.value == null) await PendingAddLink.prepare(fresh: false);
      if (!mounted) return;
      final accepted = PendingAddLink.acceptedCode;
      final add = DeskLinks.takeHeldAdd();
      if (add != null) askToAdd(context, add, acceptedCode: accepted);
    });
    // What's new, once after an update: a moment after the frame is up, over it.
    // Pause automatic Alpha gifts and the Stardust tour without marking
    // either as seen. The guide is still available from the Stardust sheet.
    Future<void>.delayed(Duration(milliseconds: core.pageTimers().welcome), () async {
      if (!mounted) return;
      // Not over the recovery words just after signing up, which the app opens under: once they close.
      await MacChrome.afterOnboarding();
      await DeskSetup.afterWelcome();
      if (!mounted) return;
      // The welcome flow handles new accounts. A username-only installation
      // that has run the app before also qualifies for the introduction.
      final returning = core.pageReturning(Account.instance.signedIn, AppState.of(context).choice(changelogSeenKey, '').isNotEmpty);
      await showWhatsNewIfUpdated(context);
      if (!mounted) return;
      final intro = core.pageIntro((
        returning: returning, started: Me.instance.started, ended: Account.instance.ended, phone: Sms.followsPhone,
        locked: AppLock.instance.locked, calling: Voice.instance.session != null, current: ModalRoute.of(context)?.isCurrent == true,
        resumed: WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
      ));
      if (intro == core.PageIntro.stop) return;
      if (intro == core.PageIntro.show) {
        await showYourCallsign(Navigator.of(context, rootNavigator: true), once: true);
      }
      // A new computer is set up last of all, once (lib/ui/account/desk_setup.dart).
      if (!mounted) return;
      final picked = await DeskSetup.showIfDue(context);
      if (mounted && picked.isNotEmpty) settings('connections');
    });
    // The circles' invite words this device may change, claimed again so the relay keeps them (it lets one go a year
    // after it was last set; lib/circles/invite_word.dart): once the hub is likely reached.
    final launch = core.windowLaunch(PlatformInfo.environment.containsKey('FLUTTER_TEST'), InstalledPlugins.instance.storeAllowed);
    _renewWords = Timer(Duration(milliseconds: launch.renewMs), () {
      if (mounted) unawaited(Circles.instance.renewInviteWords());
    });
    // The Marketplace's catalog (the plugins from other developers in Settings › Plugins), withdrawals and a developer's
    // own submissions, read a little after starting and every few hours (lib/market/market_state.dart): never under a
    // test, never on an iPhone, which has no store packs.
    if (launch.market) unawaited(MarketState.instance.start());
    // What the packs and the Marketplace have to say as it happens: a pack withdrawn (with the way to its page), paused,
    // loaded from the API, and a developer's decisions.
    _notices = [InstalledPlugins.instance.notices.listen(_notice), MarketState.instance.notices.listen(_notice)];
    // This person's own username, the moment it is found that the relay gave it to another key, by its own answer or as a
    // friend's app saw.
    _names = Buddies.nameNotices.listen(_nameNotice);
    // The Mac's dock icon badge: kept up with the same things the navigation's counts listen to.
    if (PlatformInfo.isMacOS) {
      _badgeListenable = Listenable.merge([Voice.instance, Circles.instance, Buddies.instance, Inbox.instance.changes, messagesUnread, archivedUnread]);
      _badgeListenable!.addListener(_updateBadge);
      _updateBadge();
    }
  }

  Listenable? _badgeListenable;

  StreamSubscription<NameChange>? _names;
  StreamSubscription<AccountHelper>? _endings;

  void _nameNotice(NameChange c) {
    if (!mounted) return;
    final by = c.by;
    // Said once, calmly: the usual reasons are ordinary ones, and the words name them.
    toast(context, nameNoticeWords(c, who: by == null ? null : (Buddies.instance.byId(by)?.shown ?? 'A friend')));
  }

  List<StreamSubscription<PackNotice>> _notices = const [];

  /// The key push to talk is held on, while it is: its letting go turns the microphone off again.
  LogicalKeyboardKey? _talking;

  /// A key pressed anywhere in the app: a command of lib/app/keys.dart, or push to talk. True where it was one, so the
  /// page under it does not also take it. Not while Settings is waiting for keys to put a command on.
  bool _key(KeyEvent e) {
    // The command palette open: its field and its list have the keys.
    if (!mounted || KeyRecorder.listening || _switcher) return false;
    final keys = Keys.instance;
    final session = Voice.instance.session;
    // Letting go of push to talk: off again.
    if (e is KeyUpEvent && _talking != null && e.logicalKey == _talking) {
      _talking = null;
      if (session != null && keys.pushToTalk) {
        session.setMuted(true, quiet: true);
        Sounds.instance.play(UiSound.pushToTalkOff);
      }
      return true;
    }
    // The app locked (lib/app_lock, GMFB-46): no command starts behind the lock screen, whose number pad has the keys.
    // (Push to talk let go of, above, still turns the microphone off.)
    if (AppLock.instance.locked) return false;
    if (e is! KeyDownEvent) return e is KeyRepeatEvent && _talking != null && e.logicalKey == _talking;
    final command = keys.commandFor(e, typing: Keys.typing);
    if (command == null) return false;
    if (command == KeyCommand.pushToTalk) {
      // Only in a call, with push to talk on: otherwise the key is the key.
      if (session == null || !keys.pushToTalk || session.locked) return false;
      _talking = e.logicalKey;
      session.setMuted(false, quiet: true);
      Sounds.instance.play(UiSound.pushToTalkOn);
      return true;
    }
    return runCommand(command);
  }

  /// Does what [command] is for: asked by its keys ([_key]) and by its row in the command palette
  /// (lib/ui/command_palette/command_palette.dart), so the two never differ. False where it did nothing here (no call to mute, nowhere
  /// to go back to), which lets a key go on to whatever else wants it. Push to talk is not done here: it is a key
  /// held, and [_key] keeps it.
  bool runCommand(KeyCommand command) {
    final session = Voice.instance.session;
    switch (command) {
      case KeyCommand.pushToTalk:
        return false;
      case KeyCommand.toggleMute:
        if (session == null) return false;
        session.setMuted(!session.muted);
      case KeyCommand.toggleDeafen:
        if (session == null) return false;
        session.setDeafened(!session.deafened);
      case KeyCommand.leaveCall:
        if (session == null) return false;
        unawaited(Voice.instance.leave());
      case KeyCommand.miniWindow:
        // In a call (or back out of the mini window, the call still on): lib/ui/calls/call_mini.dart.
        if (session == null || !CallMini.here) return false;
        unawaited(toggleCallMini(context));
      case KeyCommand.newChat:
        go('new');
      case KeyCommand.search:
        if (context.tokens.graphite) {
          quickSwitch();
          return true;
        }
        go('messages');
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && Keys.searchFocus.context != null) Keys.searchFocus.requestFocus();
        });
        // Returning to an already visible list may schedule no frame at all.
        WidgetsBinding.instance.ensureVisualUpdate();
      case KeyCommand.messages:
        go('messages');
      case KeyCommand.contacts:
        go('contacts');
      case KeyCommand.archive:
        go('archive');
      case KeyCommand.voice:
        go('voice');
      case KeyCommand.settings:
        settings();
      case KeyCommand.receiveDrop:
        return receiveDrop(context);
      case KeyCommand.plugins:
        plugins();
      case KeyCommand.closePage:
        if (settingsOpen) {
          closeSettings();
        } else {
          close();
        }
      case KeyCommand.shortcuts:
        settings('shortcuts');
      case KeyCommand.back:
        return back();
      case KeyCommand.forward:
        return forward();
      case KeyCommand.toggleSidebar:
        return toggleSide();
      case KeyCommand.quickSwitch:
        quickSwitch();
      case KeyCommand.nextChat:
        return stepConversation(1);
      case KeyCommand.previousChat:
        return stepConversation(-1);
      case KeyCommand.markRead:
        if (_slackWorkspace case (final n, final team)) {
          unawaited(n.markWorkspaceRead(team));
          return true;
        }
        final list = ConversationsScreen.live;
        if (list == null) return false;
        unawaited(list.markShownRead());
      case KeyCommand.bold:
      case KeyCommand.italic:
      case KeyCommand.code:
      case KeyCommand.strike:
      case KeyCommand.spoiler:
      case KeyCommand.quote:
        return Keys.format(command);
    }
    return true;
  }

  /// The list put away beside a conversation (KeyCommand.toggleSidebar), the pane the whole window; back with the same
  /// keys. Only on a wide window.
  bool _sideHidden = false;

  /// Puts the list away or brings it back (KeyCommand.toggleSidebar, the title strip's toggle). Only where the list
  /// stands beside the pane with something open in it: on a phone the list is the page. False where it did nothing.
  bool toggleSide() {
    if (!canToggleSide) return false;
    setState(() => _sideHidden = !_sideHidden);
    return true;
  }

  /// The command palette is up (KeyCommand.quickSwitch).
  bool _switcher = false;

  /// Opens the command palette (lib/ui/command_palette/command_palette.dart): the conversations, circles and people by name, the
  /// app's places and Settings' pages, and what the app can do, each run from one field. It was the quick switcher
  /// (GMFB-41), and keeps its keys.
  void quickSwitch({ChatSearch? search}) => setState(() {
    _searchScope = search;
    _switcher = true;
  });

  ChatSearch? _searchScope;

  /// Whether the command palette is up.
  bool get paletteOpen => _switcher;

  /// Whether a page is open in the pane, or Settings in the list's place: what Close the page would close.
  bool get pageOpen => _open != null || settingsOpen;

  /// Whether the list can be put away or brought back now ([toggleSide]).
  bool get canToggleSide => _wide && _open != null && !_fullPage;

  bool get _fullPage => _showing == 'wallet' || _showing == 'plugins' || _showing == 'shop';

  /// Opens the conversation [by] rows below the one open (above, where negative) in the list as it is shown: the first
  /// or the last where none of the list's is open. False where there is no list or nothing in it.
  bool stepConversation(int by) {
    final list = ConversationsScreen.live;
    final order = list?.order ?? const <Conversation>[];
    if (list == null || order.isEmpty) return false;
    final next = core.windowConversation(ids: [for (final c in order) c.id], thread: thread, by: by);
    if (next != null) list.openConversation(order[next]);
    return true;
  }

  void _notice(PackNotice n) {
    if (!mounted) return;
    if (n.kind == 'withdrawn') {
      toast(context, n.words, action: GlacierToastAction(label: 'See it', onPress: () => plugins(plugin: registryIdOf(n.packId))));
      return;
    }
    toast(context, n.words);
  }

  /// A network ended its session here by itself: said, since its chats and servers just go. It stays until it is pressed,
  /// and leads to the network's page, which says why.
  void _networkEnded(AccountHelper n) {
    if (!mounted) return;
    GlacierToast.of(context).toast(
      tone: GlacierToastTone.danger,
      message: Text('{name} signed Uplink out'.tf({'name': n.name})),
      duration: Duration.zero,
      action: GlacierToastAction(label: 'See why'.t, onPress: () => settings('inbox-${n.id}')),
    );
  }

  /// Put out of a circle by its owner or an admin (Circles.removeMember): said, since the circle just goes.
  void _removed() {
    final name = Circles.instance.removedFrom.value;
    if (name == null || !mounted) return;
    Circles.instance.removedFrom.value = null;
    toast(context, 'You were removed from $name');
  }

  StreamSubscription<CircleJoin>? _joins;

  /// The circles' invite words claimed again a little after starting (initState).
  Timer? _renewWords;

  /// Someone new in one of this device's circles, while the app is in front: said, with the way to the circle. A
  /// phone in the background notifies instead
  /// (lib/main.dart). Not while that circle is the one open, whose members list has them already.
  void _someoneJoined(CircleJoin j) {
    if (!mounted) return;
    final life = WidgetsBinding.instance.lifecycleState;
    final action = core.windowJoin(enabled: AppState.of(context).flag('notif_joins'), resumed: life == null ? null : life == AppLifecycleState.resumed, open: openCircleSeed == j.circle.seed);
    if (action == core.WindowJoin.silent) return;
    if (action == core.WindowJoin.tell) {
      toast(context, j.line);
      return;
    }
    toast(context, j.line, action: GlacierToastAction(label: 'Open', onPress: () {
      final c = Circles.instance.bySeed(j.circle.seed);
      if (c != null && mounted) openCircle(c);
    }));
  }

  /// Joins and opens the circle whose link was held from before the frame was up (lib/circles/pending_link.dart).
  Future<void> _takeHeldLink() async {
    final link = await PendingCircleLink.take(fresh: Circles.instance.all.isEmpty);
    if (link == null || !mounted) return;
    // A blend's invite held: which circle to bring in is asked, and it waits under Circles where there is none yet.
    final place = openText(link, OpenFrom.phone).place;
    if (place == OpenPlace.word) {
      openCircleLink(this, link, words: widget.inviteWords);
      return;
    }
    if (place == OpenPlace.blend) {
      openBlendInvite(context, link);
      return;
    }
    // On another relay than this app's: said, not joined (GMFB-25).
    final away = circleLinkElsewhere(link);
    if (away != null) return toast(context, away, tone: GlacierToastTone.danger);
    final c = await Circles.instance.joinLink(link);
    if (c == null || !mounted) return;
    openCircle(c, land: true);
    toast(context, 'You joined ${c.name}');
  }

  StreamSubscription<String>? _ringActions;

  /// Answer or Decline on a friend's call's notification (android IncomingCall.kt, GMFB-28).
  Future<void> _ringAction(String what) async {
    final v = Voice.instance;
    final r = v.ringing;
    if (r == null || r.callId == null) return;
    if (what == 'decline') return v.dismissRing();
    try {
      await v.join(r.channel, video: r.video);
      if (mounted) go('voice');
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t answer: $e', tone: GlacierToastTone.danger);
    }
  }

  /// A call to a friend that ended unanswered (GMFB-28): said, as a phone says it.
  void _callEnded() {
    final why = FriendCalls.instance.ended.value;
    if (why == null || !mounted) return;
    FriendCalls.instance.ended.value = null;
    toast(context, why);
  }

  @override
  void dispose() {
    _topics?.detach();
    _transfers?.dispose();
    FriendCalls.instance.ended.removeListener(_callEnded);
    _ringActions?.cancel();
    unawaited(_names?.cancel());
    HardwareKeyboard.instance.removeHandler(_key);
    if (identical(live, this)) live = null;
    // After the frame, as above: nothing may be told to build again while the frame is being taken down.
    final was = history;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(NavHistory.live.value, was)) NavHistory.live.value = null;
      // Left as it was, the same channel opened first in the next shell would be no news to its workspace's list, which
      // marks it.
      AppShell.paneShown.value = live?.paneShowing;
    });
    Voice.instance.shape.removeListener(_voiceChanged);
    Circles.instance.removedFrom.removeListener(_removed);
    unawaited(_endings?.cancel());
    Circles.instance.removeListener(_landIfReady);
    unawaited(_joins?.cancel());
    for (final sub in _notices) {
      unawaited(sub.cancel());
    }
    _renewWords?.cancel();
    _small.dispose();
    closed.dispose();
    archived.dispose();
    _badgeListenable?.removeListener(_updateBadge);
    _networkLook?.dispose();
    _networkNews.dispose();
    if (PlatformInfo.isMacOS) unawaited(MacPlatform.setBadge(0));
    archivedUnread.dispose();
    messagesUnread.dispose();
    settingsSection.dispose();
    _paneBack.dispose();
    _sideBack.dispose();
    asideShown.dispose();
    super.dispose();
  }

  /// The pane's route for [page], arriving as [_arrive] says.
  /// Over the list it can be swiped back off it (lib/ui/common/swipe_back.dart).
  PageRouteBuilder<void> _route(Widget page) => SwipeBackRoute<void>(
        transitionDuration: UiMotion.of(context).time(260),
        reverseTransitionDuration: UiMotion.of(context).time(220),
        pageBuilder: (context, _, _) => _PanePage(child: page),
        transitionsBuilder: _arrive,
        swipeable: _overList,
      );

  /// Whether a page is over the list, where a finger can pull it off (SwipeBackRoute), rather than beside it.
  static bool _overList(BuildContext context) => !AppShell.wideOf(context);

  /// Where a page is as [a] goes, on its curves as it comes and goes; straight while a finger is pulling it, so it stays
  /// under the finger, and on until it settles (SwipeBackRoute.swiping).
  ///
  /// One of each for a route's animation, kept with it: a route's transition is built again at every frame of its own
  /// slide and of any page's over it, and each time a new curved animation was made, listening to the route's animation
  /// until the route went, never disposed (the sixth performance audit, shell5).
  static Animation<Offset> _slid(BuildContext context, Animation<double> a) {
    final route = ModalRoute.of(context);
    if (route is SwipeBackRoute && route.swiping) return _straight[a] ??= _fromEnd.animate(a);
    return _curved[a] ??= _fromEnd.animate(_SlideCurve(a));
  }

  static final _fromEnd = Tween(begin: const Offset(1, 0), end: Offset.zero);
  static final _curved = Expando<Animation<Offset>>(), _straight = Expando<Animation<Offset>>();

  /// A page slid in from the window's end, as a phone's pages are.
  static Widget _slide(BuildContext context, Animation<double> a, Animation<double> _, Widget child) => SlideTransition(
        position: _slid(context, a),
        child: child,
      );

  /// How a page arrives. Beside the list a page takes the place of the last one, so it fades in; over the list it
  /// slides across it, as a phone's pages do.
  static Widget _arrive(BuildContext context, Animation<double> a, Animation<double> b, Widget child) {
    if (!AppShell.wideOf(context)) return _slide(context, a, b, child);
    return FadeTransition(
      opacity: a.drive(CurveTween(curve: const Interval(0, .55))),
      child: AnimatedBuilder(
        animation: a,
        builder: (_, child) => Transform.translate(offset: Offset(0, Pace.rise * (1 - Pace.arrive.transform(a.value))), child: child),
        child: child,
      ),
    );
  }

  /// Opens [page] in the pane, in place of whatever was there. [thread] is the conversation it is, for the list to
  /// mark; [showing] is the pill's ring it is ('new', 'contacts', 'settings'), for the pill to fill; [section] is
  /// the section of Settings it is, for Settings' list to mark.
  void show(Widget page, {int? thread, String? showing, String? section}) {
    final nav = _pane.currentState;
    if (nav == null) {
      // Asked for before the first frame (a notification that opened the app): once there is a pane.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pane.currentState != null) show(page, thread: thread, showing: showing, section: section);
      });
      return;
    }
    final route = _route(page);
    final had = _open != null;
    setState(() {
      _landing = null;
      _open = route;
      _thread = thread;
      _showing = showing;
      _page = page;
      _filesSidebar = page is MyFilesScreen ? ValueNotifier<Widget?>(null) : null;
      _section = section;
      // What was beside the page before goes with it.
      _aside = null;
      _asideFor = null;
    });
    settingsSection.value = showing == 'settings' ? section : null;
    AppShell.paneShown.value = showing;
    // Anything but a page of Settings puts Settings' list away: a conversation, a new chat and the contacts are
    // kept with the conversations.
    if (showing != 'settings' && settingsOpen) home();
    nav.pushAndRemoveUntil(route, (r) => r.isFirst);
    // The list under a page that covers it is not drawn, and is drawn again as the page starts to leave. Beside the
    // list a page covers nothing, and there is nothing to draw again.
    route.animation?.addStatusListener((status) {
      if (mounted && _open == route && _covered != (!_wide && status == AnimationStatus.completed)) setState(() {});
    });
    route.popped.then((_) {
      if (!mounted || _open != route) return;
      setState(() {
        _open = null;
        _thread = null;
        _showing = null;
        _page = null;
        _filesSidebar = null;
        _section = null;
        _sideHidden = false;
        _aside = null;
        _asideFor = null;
      });
      settingsSection.value = null;
      AppShell.paneShown.value = null;
      closed.value++;
    });
    if (had) closed.value++;
  }

  /// Opens a conversation. One already open is left as it is, with whatever is half written in it.
  void openThread(int thread, List<Person> people, {String? draft}) {
    if (_thread == thread && _open != null && _open!.isCurrent && draft == null) return;
    show(conversationPage(key: ValueKey('thread-$thread-${draft == null ? '' : draft.hashCode}'), thread: thread, people: people, draft: draft), thread: thread);
  }

  /// A launcher action needs the same navigator and inherited shell as a tap in Messages.
  BuildContext? get messageContext => _side.currentState?.overlay?.context;

  /// Opens the new-message page, [body] already written where another app sent some words to text.
  void compose({String? body}) => show(ComposeScreen(key: UniqueKey(), body: body), showing: 'new');

  /// Takes Settings away, back to whatever it was opened over (the conversations, or a circle), its page going with it
  /// (Settings' back arrow beside its page).
  void closeSettings() {
    final route = _settings;
    if (route == null) return;
    final side = _side.currentState;
    if (side != null && route.isActive) side.removeRoute(route);
    // removeRoute does not complete [route.popped] the way a pop does: Settings' page is put away here instead.
    if (_settings == route) setState(() => _settings = null);
    if (_showing == 'settings') close();
  }

  /// Opens Settings, or the one [section] of it ([seek]: a setting on that section's page to scroll to). Settings'
  /// list of sections takes the list's place, and the section's page is the pane's: beside the list in a wide
  /// window, where the first section is opened if none is named, and over it on a phone.
  void settings([String? section, String? seek]) {
    // A plugin's own page (`ui.openSettings('plugin-spam')`, a link, a search's hit on it) is a page of Settings while
    // the plugin is on and has something to set (GMFB-174). One that is off, or has nothing to set, and a plugin found
    // on Plugins' (Settings' search reads every plugin's switch there), is Discover in Plugins at that plugin's page.
    if ((section?.startsWith('plugin-') ?? false) && !_settingsHas(section!)) return plugins(plugin: section.substring('plugin-'.length), seek: seek);
    if (section == 'plugins' && seek != null) return plugins(seek: seek);
    final side = _side.currentState;
    if (side == null) {
      // Asked for before the first frame: once there is a list.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _side.currentState != null) settings(section, seek);
      });
      return;
    }
    _settingsList();
    // Beside the list there is always a section's page: the first listed, where none is named and none is open, but
    // not Plugins at the list's head (settingsFirst).
    if (section == null && _wide && settingsSection.value == null) {
      final sections = settingsSections;
      final listed = core.windowIndexes([for (final s in sections) s.when == null]);
      section = settingsFirst([for (final i in listed) sections[i]])?.id;
    }
    if (section != null) {
      show(SettingsSectionScreen(section, key: ValueKey('settings-$section-${seek ?? ''}'), seek: seek), showing: 'settings', section: section);
    } else if (!_wide && _showing == 'settings') {
      // On a phone, Settings asked for from one of its pages is its list.
      close();
    }
  }

  /// Whether [section] is in Settings now, as the person's choices stand.
  bool _settingsHas(String section) {
    final model = SettingsModel(AppState.of(context));
    final here = core.pageFirst([for (final s in settingsSections) s.id == section && settingsHere(s, model)]) != null;
    model.dispose();
    return here;
  }

  /// Puts Settings' list of sections in the list's place, where it is not there already; its page is [settings]'s
  /// to open, or a step back's ([_goTo]).
  void _settingsList() {
    final side = _side.currentState;
    if (side == null || settingsOpen) return;
    final route = SwipeBackRoute<void>(
      swipeable: _overList,
      transitionDuration: const Duration(milliseconds: 260),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (context, _, _) => const SettingsScreen(key: ValueKey('settings')),
      transitionsBuilder: _arrive,
    );
    setState(() => _settings = route);
    side.push(route);
    route.popped.then((_) {
      if (!mounted || _settings != route) return;
      setState(() => _settings = null);
      // Its page goes with it.
      if (_showing == 'settings') close();
    });
  }

  /// Opens [circle] in the list's place, with a way back at its top (lib/ui/circles/circle_screen.dart); beside it in
  /// a wide window its first space is opened, as Settings opens its first section. Its spaces open in the pane
  /// (`showing: 'circle'`), and go with it when it is left.
  /// Opens [c]'s chat where it is listed: a circle's space in its circle, a space of one's own in the Voice page (a
  /// mention's notification).
  void openSpace(VoiceChannel c) {
    final circle = Circles.instance.circleOf(c);
    if (circle != null) {
      openCircleSpaceSeed.value = c.seed;
      if (_circleSeed != circle.seed) openCircle(circle, bare: true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _side.currentContext;
        if (mounted && ctx != null) openCircleSpace(ctx, c);
      });
      return;
    }
    Voice.instance.view(c);
    go('voice');
  }

  ///
  /// [land]: just joined, so it opens on its welcome space (Matt, 2026-11-20: "allow setting a "welcome" channel";
  /// lib/circles/welcome.dart), on a phone as well, as soon as its manifest says which that is (a link's circle has only
  /// its name until then).
  ///
  /// [bare]: its list alone, with no space opened beside it: a step back or forward opens the page that was there.
  void openCircle(Circle circle, {bool land = false, bool bare = false}) {
    final side = _side.currentState;
    if (side == null) {
      // Asked for before the first frame: once there is a list.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _side.currentState != null) openCircle(circle, land: land, bare: bare);
      });
      return;
    }
    final scope = TldrScope.circle(circle);
    final dashboard = _wide && scope.enabled(AppState.of(context));
    _landing = _landOn(circle.seed, land: land, bare: bare, dashboard: dashboard);
    if (_showing != null || dashboard) close();
    // From one circle to another, and beside the pane on a computer, its list is there at once: the circle left slid
    // away as the next slid in, with the conversations seen between
    // them. A phone coming from its conversations keeps the slide, as its other pages have.
    final atOnce = _wide || _circle != null;
    side.popUntil((r) => r.isFirst);
    final route = SwipeBackRoute<void>(
      swipeable: _overList,
      transitionDuration: atOnce ? Duration.zero : const Duration(milliseconds: 200),
      reverseTransitionDuration: _wide ? Duration.zero : const Duration(milliseconds: 160),
      pageBuilder: (context, _, _) => CircleScreen(key: ValueKey('circle-${circle.seed}'), seed: circle.seed),
      transitionsBuilder: _slide,
    );
    setState(() {
      _circle = route;
      _circleScope = scope;
      // Its members beside it from the start on a computer (GMFB-125, tintin: "should open members tab by default when
      // you open circle"); put away as ever with the members button. A phone keeps them
      // behind that button, where they would cover the list.
      if (_membersBeside) {
        _membersOf = circle.seed;
        _aside = null;
        _asideFor = null;
      }
    });
    side.push(route);
    route.popped.then((_) {
      if (!mounted || _circle != route) return;
      setState(() {
        _landing = null;
        _circle = null;
        _circleScope = null;
        // Its members go with it.
        _membersOf = null;
      });
      // Its spaces go with it, and its settings or a new space of it open in the pane.
      if (_circlePage) close();
    });
    _landIfReady();
  }

  /// Opens a network's workspace in the list's place, laid out as a circle is
  /// (lib/ui/workspace/workspace_screen.dart), with its first channel beside it on a computer.
  /// History restores its own pane, so skips opening the default channel with [bare].
  void openWorkspace(InboxNetwork network, InboxWorkspace ws, {bool bare = false}) {
    final side = _side.currentState;
    if (side == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _side.currentState != null) openWorkspace(network, ws, bare: bare);
      });
      return;
    }
    final scope = TldrScope.workspace(network, ws);
    final dashboard = _wide && scope.enabled(AppState.of(context));
    // Two workspaces can share a network. Keep the chat beside the list only
    // when it belongs to the workspace being opened, including an empty one.
    final w = workspacesOf(network);
    final prefix = 'inbox:${network.id}:';
    final page = _showing;
    final here = page != null && page.startsWith(prefix) && w?.workspaceOf(page.substring(prefix.length))?.id == ws.id;
    final workspacePage = _workspaceKey == ws.key && (page?.startsWith('workspace:') ?? false);
    if (dashboard || _page is TldrDashboard || (page != null && !here && !workspacePage)) close();
    final atOnce = _wide || _circle != null || _workspace != null;
    side.popUntil((r) => r.isFirst);
    final route = SwipeBackRoute<void>(
      swipeable: _overList,
      transitionDuration: atOnce ? Duration.zero : const Duration(milliseconds: 200),
      reverseTransitionDuration: _wide ? Duration.zero : const Duration(milliseconds: 160),
      pageBuilder: (context, _, _) => WorkspaceScreen(key: ValueKey('workspace-${ws.key}'), network: network, workspace: ws.id, onBack: AppShell.wideOf(context) ? null : () => _side.currentState?.maybePop()),
      transitionsBuilder: _slide,
    );
    setState(() {
      _workspace = route;
      _workspaceScope = scope;
    });
    side.push(route);
    route.popped.then((_) {
      if (!mounted || _workspace != route) return;
      setState(() {
        _workspace = null;
        _workspaceScope = null;
      });
    });
    if (_wide && !dashboard && !here && !bare) {
      final channel = _firstChannel(network, ws.id);
      if (channel != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final ctx = _side.currentContext;
          if (mounted && _workspace == route && ctx != null && !scope.enabled(AppState.of(ctx))) {
            openWorkspaceChat(ctx, network, channel.id, title: channel.title);
          }
        });
      }
    }
  }

  /// What a workspace opens on: its first channel with something unread, else its first channel by name.
  InboxChat? _firstChannel(InboxNetwork network, String workspace) {
    final w = workspacesOf(network);
    final chats = network.shownChats;
    final next = core.windowChannel(workspace, [
      for (final c in chats)
        (workspace: w?.workspaceOf(c.id)?.id, unread: c.unread, channel: w?.kindOf(c.id) == WorkspaceChatKind.channel, title: c.title),
    ]);
    return next == null ? null : chats[next];
  }

  /// A wide pane keeps the local dashboard under its conversations, just as
  /// Home does. On a phone it opens over the community list with a way back.
  void openDashboard(TldrScope scope) {
    if (scope.isCircle) {
      final circle = scope.circle;
      if (circle == null) return;
      if (_circleSeed != circle.seed) openCircle(circle, bare: true);
    } else {
      final ws = scope.workspace;
      if (ws == null) return;
      if (_workspaceKey != ws.key) openWorkspace(scope.network!, ws);
    }
    if (_wide) {
      if (_landing != null) setState(() => _landing = null);
      close();
    } else {
      show(TldrDashboard.forScope(scope), showing: scope.isCircle ? 'circle-tldr' : 'workspace:tldr:${scope.key}');
    }
  }

  /// Puts [scope]'s dashboard away once it is removed. A pane that showed it opens what the community opens on without
  /// one: left empty it would show Home's TL;DR, as though the dashboard were still there. Any other page stays.
  void closeDashboard(TldrScope scope) {
    // On a route of its own on a phone, which may have unfolded since.
    final page = _page;
    final routed = page is TldrDashboard && page.scope?.key == scope.key;
    if (routed) close();
    if (!_wide || settingsOpen || (_open != null && !routed)) return;
    if (scope.isCircle && _circleSeed == scope.id) {
      setState(() => _landing = _landOn(scope.id, land: true, bare: false, dashboard: false));
      _landIfReady();
    } else if (!scope.isCircle && _workspaceKey == scope.key) {
      final network = scope.network!;
      final channel = _firstChannel(network, scope.id);
      final ctx = _side.currentContext;
      if (channel != null && ctx != null) openWorkspaceChat(ctx, network, channel.id, title: channel.title);
    }
  }

  /// Takes the workspace [key] out of the list's place, where it is open (signed out of, or hidden).
  void closeWorkspace(String key) {
    if (_workspaceKey != key) return;
    _side.currentState?.popUntil((r) => r.isFirst);
    if ((_showing ?? '').startsWith('inbox:') || (_showing ?? '').startsWith('workspace:')) close();
  }

  /// A workspace pressed in the rail: opened in the list's place, or, already open, its page back in front.
  void _railWorkspace(RailWorkspace w) {
    if (_workspaceKey == w.workspace.key && _workspace != null) {
      _side.currentState?.popUntil((r) => r == _workspace || r.isFirst);
      return;
    }
    if (_loosePage) close();
    openWorkspace(w.network, w.workspace);
  }

  /// A link has only a name. Wait for the first manifest replay before
  /// choosing a space, including on a desktop with no welcome space.
  ({String seed, DateTime until})? _landing;

  ({String seed, DateTime until})? _landOn(String seed, {required bool land, required bool bare, required bool dashboard}) {
    final wait = core.windowLand(land: land, wide: _wide, bare: bare, dashboard: dashboard);
    return wait == null ? null : (seed: seed, until: DateTime.now().add(Duration(milliseconds: wait)));
  }

  void _landIfReady() {
    final l = _landing;
    if (l == null || !mounted) return;
    final c = Circles.instance.bySeed(l.seed);
    final loading = c != null && Circles.instance.loadingSpaces(c);
    final welcome = c == null || loading ? null : Circles.instance.landingOf(c);
    final action = core.windowLanding(
      active: c != null && _circleSeed == l.seed, now: DateTime.now().microsecondsSinceEpoch,
      until: l.until.microsecondsSinceEpoch, loading: loading, welcome: welcome != null, wide: _wide, any: c?.channels.isNotEmpty ?? false,
    );
    final VoiceChannel to;
    switch (action) {
      case core.WindowLanding.cancel:
        setState(() => _landing = null);
        return;
      case core.WindowLanding.wait:
        return;
      case core.WindowLanding.welcome:
        to = welcome!;
      case core.WindowLanding.first:
        to = c!.channels.first;
    }
    final route = _circle;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _side.currentContext;
      if (mounted && _circle == route && _landing == l && ctx != null) openCircleSpace(ctx, to);
    });
  }

  /// What is open in the pane is the circle's own: one of its spaces, its settings, or a new space of it.
  bool get _circlePage => _showing == 'circle' || _showing == 'circle-tldr' || _showing == CircleDock.settings || _showing == CircleDock.newSpace;

  /// A space is open in the pane on its own, not as a circle's: the Voice page, which a space from the list opens in,
  /// or a Files space's files.
  bool get _loosePage => _showing == 'voice' || (_showing?.startsWith('files:') ?? false);

  /// Back to the main layout: the circle in the list's place is closed, with whatever of it is open in the pane, and
  /// the list is the conversations again (Home on the circle's dock).
  void leaveCircle() {
    if (_circlePage) close();
    home();
  }

  /// A ring of the app's own dock. From inside a circle, or with a space open on its own, the circle and the space are
  /// put away first, so every place the dock goes to is the main layout's. Only
  /// the dock's presses: a press inside a circle's space that asks for the call ([go] 'voice') leaves the circle
  /// where it is.
  void _dockGo(String id) {
    if (circleOpen || _circlePage) leaveCircle();
    if (id == 'messages') return goHome();
    if (_loosePage) close();
    go(id);
  }

  /// Home, from anywhere: the conversations in the list's place, with Settings, the Archive, a circle and whatever page
  /// was open in the pane (a conversation too) put away, as the app opens.
  void goHome() {
    if (circleOpen || _circlePage) leaveCircle();
    if (settingsOpen) closeSettings();
    close();
    go('messages');
  }

  /// A ring of the circle's dock ([CircleDock.items]), for the circle open in the list's place.
  void _circleGo(String id) {
    final c = _circleSeed == null ? null : Circles.instance.bySeed(_circleSeed!);
    final side = _side.currentState;
    if (id == CircleDock.home) return goHome();
    if (c == null || side == null) return leaveCircle();
    // Opened from inside the frame, so what opens finds the shell (a text's invite goes to a new chat here).
    final inside = _side.currentContext ?? context;
    switch (id) {
      case CircleDock.spaces:
        // The circle's list, with anything opened over it in the list's place taken away. Beside it the pane shows
        // a space again, the one last open there (else its first); on a phone the list is the screen.
        side.popUntil((r) => r == _circle || r.isFirst);
        if (_showing == 'circle') return;
        if (!_wide) {
          if (_open != null) close();
          return;
        }
        final index = core.windowSpace(seeds: [for (final ch in c.channels) ch.seed], last: openCircleSpaceSeed.value, fallback: true);
        final last = index == null ? null : c.channels[index];
        if (last != null) {
          openCircleSpace(inside, last);
        } else if (_open != null) {
          close();
        }
      case CircleDock.members:
        toggleCircleMembers(c);
      case CircleDock.newSpace:
        openCircleNewSpace(inside, c);
      case CircleDock.settings:
        // The app's own Settings, as the dock's cog is everywhere else; a circle's are under its name at the top of
        // the sidebar.
        settings();
    }
  }

  /// The section in the pane is no longer one of Settings' (a plugin's page, and the plugin was switched off): the
  /// page goes, and beside the list the first section takes its place (Settings' list sees to that). A plugin's gives
  /// way to Plugins there, where it can be added again; on a phone the list is under it, Plugins at its head.
  void settingsGone() {
    if (_wide && (settingsSection.value?.startsWith('plugin-') ?? false)) return settings('plugins');
    if (_showing == 'settings') close();
  }

  /// Opens the rail catalog, or Settings › Plugins on the dock. Links to a
  /// [section], a [plugin] or a setting ([seek]) keep the Settings sidebar.
  /// [arg] can be a pack ID, submission ID, search term or 'listing'.
  void plugins({String? section, String? plugin, String? seek, String? arg}) {
    // None in a browser, however they are asked for (a key, a link, an old way in): it has nowhere to keep a plugin
    // (lib/web/app.dart).
    if (Sms.browser) return;
    if (_side.currentState == null) {
      // Asked for before the first frame (`ui.openSettings('plugin-spam')`, a link): once there is a list.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _side.currentState != null) plugins(section: section, plugin: plugin, seek: seek, arg: arg);
      });
      return;
    }
    if (plugin != null && featureHomes[plugin]?.inSettings == true) {
      final page = plugin == 'wallet' ? 'wallet' : 'plugin-$plugin';
      if (_settingsHas(page)) return settings(page, seek);
      return settings(featureHomes[plugin]!.section == 'developer' ? 'about-app' : 'conversations');
    }
    // Which page: the one named; Discover for a plugin, a setting or a search; and Discover for one not offered now
    // (developer mode off, an admin signed out).
    var id = section;
    if (id == null && (plugin != null || seek != null || arg != null)) id = 'discover';
    if (id == null) {
      if (_style != NavStyle.rail) return settings('plugins');
      // Keep the search and selection when the active rail button is pressed again.
      if (_showing == 'plugins' && _open != null) return;
      home();
      return show(const MarketplaceScreen.standalone(key: ValueKey('plugins-home')), showing: 'plugins');
    }
    if (!marketOffered(id, AppState.of(context))) id = 'discover';
    _settingsList();
    show(MarketSectionScreen(id, plugin: plugin, seek: seek, arg: arg, key: ValueKey('plugins-$id-${plugin ?? ''}-${seek ?? ''}-${arg ?? ''}')), showing: 'settings', section: 'plugins');
  }

  /// Opens the address book: a press on someone in it opens the conversation with them.
  void contacts() => show(const ContactsScreen(key: ValueKey('contacts')), showing: 'contacts');

  /// Opens the call this device is in: its bar's press, and Back to the call on its floating picture (GMFB-64). A
  /// developer design draws the call as a page of its own on a phone; beside the list a circle's space opens in its
  /// circle, the call over its chat (SpaceSplit); else the Voice page.
  void openCall() {
    if (!_wide && openSpaceCall(context)) return;
    final s = Voice.instance.session;
    if (_wide && s != null && s.channel.hangout && Circles.instance.circleOf(s.channel) != null) return openSpace(s.channel);
    go('voice');
  }

  /// One of the pill's rings is pressed. A new chat and the contacts open in the pane; Settings takes the list's
  /// place with its page in the pane; Messages and Archive are the list itself, and put away whatever was open.
  void go(String id, {bool selectAll = false}) {
    switch (id) {
      case 'new':
        // A new chat, a group, or a voice call.
        showChoices(context, title: 'Start something new', choices: [
          Choice('New chat', Lucide.messageSquarePlus, () => compose()),
          Choice('New group', Lucide.users, () => show(const NewGroupScreen(key: ValueKey('new-group')), showing: 'new')),
          Choice('New space', LucideMore.headphones, () => show(const NewChannelScreen(key: ValueKey('new-voice')), showing: 'new'),
              mark: context.tokens.graphite ? NewSpaceMark(size: 19, color: context.tokens.color('app-ink-2')) : null),
          // A circle: people and a sidebar of their own spaces (lib/ui/circles).
          Choice('New circle', Lucide.circle, () => show(const NewCircleScreen(key: ValueKey('new-circle')), showing: 'new')),
          // Its invite link pasted: in at once, its spaces in the list's place.
          Choice('Join a circle by link', Lucide.link2, _joinByLink),
        ]);
      case 'contacts':
        contacts();
      case 'plugins':
        plugins();
      case 'shop':
        if (StoreBuild.on || !AppState.of(context).flag('dev_mode', fallback: false) || (_showing == 'shop' && _open != null)) return;
        home();
        show(const ShopPage(key: ValueKey('shop-home')), showing: 'shop');
      case 'wallet':
        // The wallet's own page (lib/ui/wallet/wallet_home.dart), as the rail's ring opens it.
        openWallet();
      case 'voice':
        // Voice channels, and the call you're in (lib/ui/calls/voice_screen.dart).
        show(const VoiceScreen(key: ValueKey('voice')), showing: 'voice');
      case 'settings':
        settings();
      default:
        if (_showing != null) close();
        final side = _side.currentState;
        if (side == null) return;
        // The Archived list as it stands, unless Settings is over it or it is asked for with everything chosen.
        if (id == 'archive' && _archivedOpen && !settingsOpen && !selectAll) return;
        side.popUntil((r) => r.isFirst);
        if (id != 'archive') return;
        final route = SwipeBackRoute<void>(
          swipeable: _overList,
          transitionDuration: const Duration(milliseconds: 200),
          reverseTransitionDuration: const Duration(milliseconds: 160),
          pageBuilder: (context, _, _) => ConversationsScreen(archived: true, selectAll: selectAll),
          // Slid in, not faded: a fading page is drawn apart and laid over the list under it on every frame (an
          // emulator's pass over every page, 2026-11-17: 11 to 17 ms a frame opening an empty Archive, where every
          // other page drew in 2 to 3).
          transitionsBuilder: _slide,
        );
        setState(() => _archive = route);
        side.push(route);
        route.popped.then((_) {
          if (mounted && _archive == route) setState(() => _archive = null);
        });
    }
  }

  /// Asks for a circle's invite link and joins it: in at once, its spaces in the list's place.
  void _joinByLink() => askCircleWords(context, title: 'Join a circle', hint: 'Paste the invite link someone sent you, or its invite word.', then: (text) async {
        // A blend's invite pasted here: which of this device's circles to bring in is asked (it was answered "That isn't
        // a circle's invite link").
        final to = openText(text, OpenFrom.join);
        if (to.place == OpenPlace.blend) {
          openBlendInvite(context, to.target);
          return;
        }
        var link = to.target;
        if (to.place == OpenPlace.word) {
          final word = to.target;
          try {
            final got = await (widget.inviteWords ?? InviteWords()).resolve(word);
            if (!mounted) return;
            if (got == null) return toast(context, 'No circle has the invite word "$word".', tone: GlacierToastTone.danger);
            link = got;
          } catch (e) {
            if (mounted) toast(context, 'Couldn\'t look up "$word": ${e is InviteRelayError ? e.message : e}', tone: GlacierToastTone.danger);
            return;
          }
        }
        // On another relay than this app's (the link says which, GMFB-25): said, in place of joining rooms nobody is in.
        final away = circleLinkElsewhere(link);
        if (away != null) return toast(context, away, tone: GlacierToastTone.danger);
        final c = await Circles.instance.joinLink(link);
        if (!mounted) return;
        if (c == null) {
          toast(context, 'That isn\'t a circle\'s invite link.', tone: GlacierToastTone.danger);
          return;
        }
        openCircle(c, land: true);
      });

  /// A circle pressed in the rail: opened in the list's place, or, already open, back to its spaces.
  void _railCircle(Circle c) {
    if (_circleSeed == c.seed && circleOpen) return _circleGo(CircleDock.spaces);
    if (_loosePage) close();
    openCircle(c);
  }

  /// How the app is got round, as chosen in Settings › Developer (lib/ui/shell/nav_style.dart).
  NavStyle get _style => NavStyle.of(AppState.of(context));

  /// How many merged listenables the navigation (the rail, the pill, the profile panel) has been given so far: each
  /// one made is every one of its notifiers left and listened to again. Counted for test/ui/shell/perf_audit6_shell_test.dart.
  @visibleForTesting
  static int navMerges = 0;

  /// [all] as one listenable for [what] of the navigation: the same object from one build of the frame to the next
  /// while [all] are the same notifiers. One made anew at each build (a window dragged wider, a page opened, a choice
  /// written) made whatever listened leave every one of them and listen again (the sixth performance audit, shell4).
  Listenable _merged(String what, List<Listenable> all) {
    final had = _merges[what];
    if (had != null && had.$1.length == all.length) {
      var same = true;
      for (var i = 0; same && i < all.length; i++) {
        same = identical(had.$1[i], all[i]);
      }
      if (same) return had.$2;
    }
    navMerges++;
    final made = Listenable.merge(all);
    _merges[what] = (all, made);
    return made;
  }

  final _merges = <String, (List<Listenable>, Listenable)>{};

  /// The rings the app's own navigation has, in the pill's order: New, Messages, Contacts, Archive and Settings.
  NavItem _ring(List<NavItem> items, String id) => items[core.pageItem([for (final r in items) r.id], id)!];

  List<NavItem> _appRings(int archivedCount) => [
        // A plain plus that says New: it starts a chat, a group or a space.
        const NavItem(id: 'new', icon: Lucide.plus, label: 'New'),
        // Home, in Uplink's own mark: from anywhere, back to the conversations with nothing open over them ([_dockGo]).
        NavItem(id: 'messages', icon: uplinkLogoIcon, label: 'Home', count: messagesUnread.value, logo: true),
        // Contacts with how many friend requests wait for an answer there (lib/ui/people/username_friends.dart). On a computer
        // paired with a phone too, whose Contacts show the same requests: it was left at nothing there, so a request
        // came with no number anywhere.
        NavItem(id: 'contacts', icon: Lucide.users, label: 'Contacts', count: Buddies.instance.waiting),
        NavItem(id: 'archive', icon: Lucide.archive, label: 'Archive', count: archivedCount, menu: _archiveRows),
        // The dock still reaches Plugins through Settings. The rail has a separate update badge.
        NavItem(id: 'settings', icon: Lucide.settings, label: 'Settings', count: Me.instance.unseen + (_style == NavStyle.rail ? 0 : MarketState.instance.updates.length), menu: _settingsRows),
      ];

  /// The ring that is the page shown: none while a circle is open, whose face the rail marks instead.
  String get _activeRing => core.windowActive(showing: _showing, settings: settingsOpen, archive: _archivedOpen, circle: circleOpen, workspace: _workspace != null);

  /// The side's own tones (ink.css, "Uplink's own look"): `.app-side` on the list beside an open page, with
  /// `.app-rail` on the rail and its line. Only Uplink's look gives the classes a colour; under any other they change
  /// nothing.
  static Widget _sideTone(Widget child, {bool rail = false, bool on = true}) => !on ? child : GlacierScope(classes: rail ? const {'app-side', 'app-rail'} : const {'app-side'}, child: child);

  /// The rail (NavStyle.rail): Home, the circles, New and Contacts under them, and at its foot your face and Settings,
  /// unless the profile panel is laid over its foot ([panel]), the room it leaves for that [footRoom].
  Widget _rail({bool panel = false, double footRoom = 0}) => ValueListenableBuilder<int>(
        valueListenable: archivedUnread,
        builder: (context, _, _) => ListenableBuilder(
          // Not what is said in the spaces: each circle's ring follows its own counts (lib/ui/shell/nav_rail.dart).
          listenable: _merged('rail', [Me.instance, Voice.instance.shape, Buddies.instance, Circles.instance, MarketState.instance, InstalledPlugins.instance, _networksDrawn, messagesUnread, Account.instance]),
          builder: (context, _) {
            _networkLook?.drawn();
            final rings = _appRings(_archiveBadge);
            final files = _railFiles;
            return NavRail(
              circles: Circles.instance.all,
              openCircle: circleOpen ? _circleSeed : null,
              home: _ring(rings, 'messages'),
              // Not Archive: the archived ones are a
              // row at the foot of Messages, with how many of them are unread (lib/ui/chat/conversations.dart). Open, they
              // are in Messages' place, so Home is the ring lit, and pressing it goes back to Messages.
              // My files under Contacts, as a folder, where it had been a row under the list's search; there only
              // with an account signed in to and a build with Files, as the row was.
              // The wallet under them, in its own page the whole window's (lib/ui/wallet/wallet_home.dart): not in
              // the App Store build, which has no wallet (lib/store_build.dart).
              items: [
                // The other apps whose chats can come in: a ring of its own under More, never a row in More's menu
                // (lib/ui/inbox/connect_apps.dart). It shows their logos, one after the other.
                if (connectHere) const NavItem(id: 'connect', icon: Lucide.link, label: 'Connect', mark: ConnectLogos.new),
                for (final r in rings)
                  if (r.id != 'messages' && r.id != 'archive') ...[
                    r,
                    if (r.id == 'contacts') ...[
                      ?files,
                      if (!StoreBuild.on) _railWallet,
                      if (!Sms.browser) NavItem(id: 'plugins', icon: pluginIcon, label: 'Plugins', count: MarketState.instance.updates.length),
                      if (!StoreBuild.on && AppState.of(context).flag('dev_mode', fallback: false)) const NavItem(id: 'shop', icon: Lucide.store, label: 'Shop'),
                    ],
                  ],
              ],
              active: _activeRing == 'archive' ? 'messages' : (_activeRing == 'files:mine' ? 'files' : _activeRing),
              onSelect: (id) => switch (id) {
                'files' => _openMyFiles(),
                'wallet' => openWallet(),
                'connect' => unawaited(showConnect(context)),
                _ => _dockGo(id),
              },
              onCircle: _railCircle,
              onCircleMenu: (c, folders) => showCircleMenu(context, c, folders: folders),
              // The networks' workspaces after the circles (lib/inbox/workspaces.dart).
              workspaces: [
                for (final (n, ws, counts) in railWorkspaceCounts())
                  RailWorkspace(network: n, workspace: ws, unread: counts.unread, mentions: counts.mentions),
              ],
              openWorkspace: _workspace != null ? _workspaceKey : null,
              onWorkspace: _railWorkspace,
              onWorkspaceMenu: (w, folders) => showWorkspaceMenu(context, w.network, w.workspace, folders: folders),
              // In the person's own order, in folders as they made them.
              order: RailOrder.of(AppState.of(context)),
              // The whole profile, from the bubble's card: in a window of its own over the app (openProfileEditor).
              onProfile: Sms.followsPhone ? null : () => unawaited(openProfileEditor(context)),
              // Your face and Settings in the panel over the foot of the rail and the list.
              foot: !panel,
              footRoom: footRoom,
            );
          },
        ),
      );

  /// My files' ring on the rail (lib/files/ui/my_files.dart), or null where there is no drive to show (myFilesHere):
  /// no account here or on the phone this computer is paired with (the drive is made from its key), or a browser whose
  /// build has no Files.
  NavItem? get _railFiles => myFilesHere() ? const NavItem(id: 'files', icon: Lucide.folder, label: Drive.name) : null;

  /// My files from the rail: in the pane, as its row under the list's search opened it (openMyFiles), with a circle open
  /// in the list's place put away first, as the rail's other places do ([_dockGo]).
  void _openMyFiles() {
    if (circleOpen || _circlePage) leaveCircle();
    _showMyFiles();
  }

  Widget _withFiles(Widget child) => FilesHost(
        openDrive: _showMyFiles,
        openShared: _openSharedSpace,
        sidebarOf: AppShell.filesSidebarOf,
        search: _searchFiles,
        child: child,
      );

  void _showMyFiles() => show(const MyFilesScreen(key: ValueKey('my-files')), showing: 'files:mine');

  void _openSharedSpace(BuildContext context, VoiceChannel channel) {
    if (channel.circle != null) return openCircleSpace(context, channel);
    show(FilesSpaceScreen(key: ValueKey('files-space-${channel.seed}'), channel: channel), showing: 'files:${channel.seed}');
  }

  void _searchFiles(BuildContext context, VoiceChannel channel, FilesStore store, String? folder, FileKind? kind, ValueChanged<String> openFolder) {
    quickSwitch(search: ChatSearch.files(context, channel, store, folder: folder, kind: kind, openFolder: openFolder));
  }

  /// The wallet's ring on the rail.
  static const _railWallet = NavItem(id: 'wallet', icon: LucideMore.wallet, label: 'Wallet');

  /// The wallet's own page (lib/ui/wallet/wallet_home.dart), from the rail: in the pane, with the list put away beside
  /// it while it is open, so the window is the wallet's, its sidebar and the place chosen; a circle open in the list's
  /// place is put away first, as the rail's other places do ([_dockGo]). Already open, it is left as it is.
  void openWallet() {
    if (StoreBuild.on) return;
    if (circleOpen || _circlePage) leaveCircle();
    if (_showing == 'wallet' && _open != null) return;
    show(const WalletHome(key: ValueKey('wallet-home')), showing: 'wallet');
  }

  /// Your profile and Settings as a panel over the foot of the rail and the list together, as Discord's
  /// (lib/ui/people/profile_bubble.dart). [call] is the call you
  /// are in, for the island that panel now is to hold (lib/ui/people/profile_island.dart), while its bar would be shown.
  Widget _profilePanel({Widget? call}) => ListenableBuilder(
        listenable: _merged('panel', [Me.instance, MarketState.instance]),
        builder: (context, _) => ProfilePanel(
          key: const ValueKey('shell-profile-panel'),
          call: call,
          onOpenProfile: () => unawaited(openProfileEditor(context)),
          settings: _ring(_appRings(_archiveBadge), 'settings'),
          settingsShown: _activeRing == 'settings',
          onSettings: () => _dockGo('settings'),
        ),
      );

  // The rings' own menus: a press with the other button on a ring, or a long press where there is no
  // other button, hangs a small list over it (lib/ui/shell/nav_bar.dart `NavItem.menu`). They were a sheet across the
  // window's foot, as the list's tabs' menus are, which for Settings' many sections Matt found "too large and way
  // too wide".

  /// The Archive ring's menu: the tabs' own two choices, for the conversations put away.
  List<Widget> _archiveRows(BuildContext context) {
    final n = archived.value;
    return [
      GlacierMenuLabel(child: Text(n == 0 ? 'Archive · nothing archived' : 'Archive · $n ${n == 1 ? 'conversation' : 'conversations'}')),
      GlacierMenuItem(icon: const AppIcon(Lucide.checkCheck, size: 16), onSelect: _archiveRead, child: const Tr('Mark all as read')),
      // Every archived conversation chosen at once, for the bar at the top to take back out or delete.
      if (n > 0) GlacierMenuItem(icon: const AppIcon(Lucide.listChecks, size: 16), onSelect: () => go('archive', selectAll: true), child: const Tr('Select all')),
    ];
  }

  /// The Settings ring's menu: Settings' sections by name, in their groups, each opening Settings there. They are
  /// the sections as they stand for this device and these choices (a plugin's own, while it is on). A group of
  /// several is under its name; one section alone needs none.
  List<Widget> _settingsRows(BuildContext context) {
    final model = SettingsModel(AppState.of(this.context));
    final groups = <String, List<SettingsSection>>{};
    for (final s in settingsSections) {
      if (s.listed && (s.when?.call(model) ?? true)) groups.putIfAbsent(s.group, () => []).add(s);
    }
    model.dispose();
    final rows = <Widget>[];
    for (final group in groups.entries) {
      if (rows.isNotEmpty) rows.add(const GlacierMenuSeparator());
      if (group.value.length > 1) rows.add(GlacierMenuLabel(child: Text(settingsGroupLabel(group.key))));
      for (final s in group.value) {
        final icon = s.icon;
        rows.add(GlacierMenuItem(icon: icon is AppIcon ? AppIcon(icon.icon, size: 16) : icon, onSelect: () => settings(s.id), child: Text(s.label)));
      }
    }
    return rows;
  }

  /// Marks every archived conversation that is unread as read, from the Archive ring's menu: where they are, with
  /// the archive left closed.
  Future<void> _archiveRead() async {
    final List<Conversation> texts;
    try {
      texts = (await Sms.instance.conversationsPage(archived: true)).items;
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t read the archive: $e', tone: GlacierToastTone.danger);
      return;
    }
    if (!mounted) return;
    final chats = {
      for (final n in Inbox.instance.ready)
        for (final c in n.archivedChats) 'n:${c.network}:${c.id}': (n, c),
    };
    final unread = core.listArchiveRead([
      for (final c in texts) (key: 't:${c.id}', unread: c.unread),
      for (final e in chats.entries) (key: e.key, unread: e.value.$2.unread > 0),
    ]);
    if (unread.isEmpty) return toast(context, 'Nothing is unread in the archive');
    Future<bool> read(Future<void> Function() send) async {
      try {
        await send();
        return true;
      } catch (_) {
        return false;
      }
    }
    final networkReads = Future.wait([
      for (final key in unread)
        if (chats[key] case (final network, final chat)) read(() => network.markRead(chat.id)),
    ]);
    final results = [
      for (final key in unread)
        if (key.startsWith('t:')) await read(() => Sms.instance.markRead(int.parse(key.substring(2)))),
      ...await networkReads,
    ];
    if (!mounted) return;
    closed.value++;
    unawaited(countArchivedUnread());
    final (read: n, :failed) = core.listReadResult(results);
    toast(
      context,
      failed == 0 ? '$n ${n == 1 ? 'conversation' : 'conversations'} marked as read' : '$n marked as read; $failed could not be',
      tone: failed == 0 ? GlacierToastTone.neutral : GlacierToastTone.danger,
    );
  }

  /// Closes what is open in the pane.
  void close() => _pane.currentState?.popUntil((r) => r.isFirst);

  /// Takes the list back to the conversations, from Archived or from Settings.
  void home() => _side.currentState?.popUntil((r) => r.isFirst);

  /// Says that [child] stands in a column of the window [width] wide, where it does: the list beside a pane.
  /// Always there, so the list keeps its place in the tree as the window changes: a width without end says the
  /// list is the whole window.
  Widget _column(bool beside, double width, Widget child) => HeaderColumn(left: 0, width: beside ? width : double.infinity, child: child);

  /// The way round: a new chat, the messages, the contacts, the archive with how many are in it, Settings with how
  /// many watched for have joined (Settings › Friends joining).
  Widget _pill({required bool upright}) => ValueListenableBuilder<int>(
        valueListenable: archivedUnread,
        builder: (context, _, _) => ListenableBuilder(
          // What is said in the spaces changes nothing here: the Messages ring's count is [messagesUnread].
          listenable: _merged('pill', [Me.instance, Voice.instance.shape, Buddies.instance, Circles.instance, MarketState.instance, InstalledPlugins.instance, _networksDrawn, messagesUnread]),
          builder: (context, _) {
            _networkLook?.drawn();
            // A circle in the list's place: its own dock, Home first (lib/ui/circles/circle_dock.dart).
            // Not where every page has the same navigation (NavStyle.unified): the app's own rings stay.
            final circle = circleOpen && _circleSeed != null && !_style.unified ? Circles.instance.bySeed(_circleSeed!) : null;
            if (circle != null) {
              return NavPill(
                key: const ValueKey('circle-dock'),
                upright: upright,
                hue: circle.hue,
                active: _showing == CircleDock.settings || _showing == CircleDock.newSpace ? _showing! : CircleDock.spaces,
                onSelect: _circleGo,
                items: CircleDock.items(circle, canEdit: Circles.instance.can(circle, CirclePerm.spaces)),
              );
            }
            return NavPill(
            upright: upright,
            active: _activeRing,
            onSelect: _dockGo,
            items: _appRings(_archiveBadge),
          );
          },
        ),
      );

  /// How many rings the pill has: what a window must be tall enough for, to have it stood up. The most any dock has:
  /// a circle's five (Home, Spaces, Members, New space, Settings) and the app's own five, since the Marketplace's ring
  /// went; a list leaves room for the one it has.
  static const _rings = 5;

  /// The rings on the pill now: a circle's while one is open, else the app's five.
  int get _dockRings {
    final c = circleOpen && _circleSeed != null && !_style.unified ? Circles.instance.bySeed(_circleSeed!) : null;
    return c == null ? _appRings(0).length : CircleDock.items(c, canEdit: Circles.instance.can(c, CirclePerm.spaces)).length;
  }

  static Widget _lightsIf(bool on, Widget child) => on ? TopBarLights(child: child) : child;

  /// [child] told its own box is the screen's size, so the list and the pane each lay out for their share. On a layer of
  /// its own, round the [LayoutBuilder]: anything built below one lays it out again, and that paints the layer it is in,
  /// which was the whole window's.
  Widget _sized(Widget child) => RepaintBoundary(
        child: LayoutBuilder(
          // The screens measure themselves against the screen they are on: here that is their share of the window.
          builder: (context, box) => MediaQuery(data: MediaQuery.of(context).copyWith(size: Size(box.maxWidth, box.maxHeight)), child: child),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= AppShell.wideAt;
      _wide = wide;
      // The circle whose members are in the aside, while it is still one of this device's.
      final membersOf = _membersOf == null ? null : Circles.instance.bySeed(_membersOf!);
      if (_membersAside?.seed != membersOf?.seed) _membersAside = null;
      // Beside the chat on a window wide enough for three columns, which gives it its width; over the page's end on a
      // phone or a folding phone opened out.
      _dragged ??= PaneWidth.of(AppState.of(context), 'list');
      _membersDragged ??= PaneWidth.of(AppState.of(context), 'members');
      _threadDragged ??= PaneWidth.of(AppState.of(context), 'thread');
      // The navigation chosen (Settings › Developer): the rail is a column of its own at the window's left, the list
      // and the pane to its right; on a phone a page opened over the list covers it too.
      final style = _style;
      final railed = style == NavStyle.rail;
      // The dock icon counts the archive only beside an Archive ring ([dockCount]): counted again, after this frame,
      // where the navigation chosen is another.
      if (_archiveRing == railed) {
        _archiveRing = !railed;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _updateBadge();
        });
      }
      final railW = railed ? NavRail.width(t) + MediaQuery.paddingOf(context).left : 0.0;
      final room = box.maxWidth - railW;
      // A circle's members beside the chat only where there is room for three columns (AppShell.membersBesideAt).
      final membersBeside = wide && room >= AppShell.membersBesideAt;
      _membersBeside = membersBeside;
      // The list put away (KeyCommand.toggleSidebar): the pane takes its room. With nothing open the list comes back,
      // so the window is never empty.
      final hidden = wide && (_sideHidden || _fullPage) && _open != null;
      // The title strip's toggle is told how the list stands, after this frame (it is built beside the frame).
      final canHide = canToggleSide;
      WidgetsBinding.instance.addPostFrameCallback((_) => history.sideIs(hidden: hidden, can: canHide));
      // Keep the same divider and resize preference across all Graphite sidebars.
      final preferredSide = _dragged ?? (t.graphite && railed
          ? 314.0
          : settingsOpen && railed ? (box.maxWidth * .29).clamp(260.0, 320.0) : null);
      final side = hidden ? 0.0 : wide ? AppShell.sideWidthAt(room, preferredSide) : room;
      // Where the pane starts and how much room it has: all the window on a phone.
      final paneStart = wide ? railW + side + (isBevelChrome(t) || hidden ? 0 : 1) : 0.0;
      final paneRoom = box.maxWidth - paneStart;
      // A thread in the aside (never with the members: one at a time). Beside the page where the pane has room for
      // both; in the page's place where it has not (a narrow window, a phone's), put away by its cross or by back.
      final aside = membersOf == null ? _asideNow : null;
      final asideBeside = aside != null && wide && paneRoom >= ShellAside.besideAt;
      final asideOver = aside != null && !asideBeside;
      // The members beside the chat are as wide as they were dragged (the line between them, below); over a phone's
      // page, as wide as they are made.
      final asideW = membersOf != null
          ? (membersBeside ? AppShell.membersWidthAt(t, paneRoom, _membersDragged) : math.min(CircleMembersAside.widthOf(t) + t.space(6), box.maxWidth * 0.86))
          : aside == null
              ? 0.0
              : (asideBeside ? AppShell.threadWidthAt(paneRoom, _threadDragged) : paneRoom);
      if (membersOf != null || aside != null) _asideW = asideW;
      // A wide phone has the pill stood up at its right, where the window is tall enough for it (not a small phone
      // on its side). The strip is as wide as the pill and its room, and clear of anything cut into the screen's edge.
      final edges = MediaQuery.paddingOf(context);
      // No longer: beside a pane the pill floats over the list's foot, as on the Mac. It had a strip of its own
      // at the window's right.
      // The rail chosen in Settings › Developer: the lists leave only a step at their end, there being no pill.
      final rail = railed;
      // Folded, it stands up too, floating in the list's bottom right
      // corner, with no strip: on a narrow screen every bit of width is the list's.
      // Dial-Up's taskbar is always a strip along the foot (NavPill), never stood up in a corner.
      final dialup = isBevelChrome(t);
      // The body a card beside the rail, under the computer's title strip (UnderStrip) or a phone's status bar.
      final card = railed && !dialup && (UnderStrip.of(context) || edges.top > 0);
      final docked = !railed && !dialup && !wide && !Sms.computer && box.maxHeight - edges.vertical >= NavPill.railHeight(t, _rings) + t.lenOf('8rem');
      // A page that has finished sliding over the list covers all of it.
      final covered = _covered = !wide && _open != null && _open!.animation?.status == AnimationStatus.completed;
      // Your profile and Settings in a panel over the foot of the rail and the list, as Discord's (ProfilePanel): beside
      // the rail with the list there, and a profile to show (not a computer that only follows its phone). With the list
      // put away the rail keeps them at its own foot.
      // Keep profile and Settings in the rail, leaving the entire list available.
      final panel = railed && !hidden && !Sms.followsPhone && !t.graphite;
      final panelRoom = panel ? ProfilePanel.roomOf(t) : 0.0;
      final filesSidebar = wide && !hidden ? _filesSidebar : null;
      // The bar and the card's top edge stay over the pane beside the list, and over every page on Android, but for a
      // call that fills a phone's screen, whose black ground runs under the bar with its light icons.
      final barOver = wide || (AppShell.androidBar && !(_open != null && (_showing == 'voice' || _paneShowsCall)));
      // The card's edge (and on phones, 2026-12-18): its top corner rounded and
      // its top edge drawn in the rail's line, over the list and the pane rather than clipped. On a phone the rail's
      // tone runs on over the status bar, so the two are one ground with nothing drawn between them; over a page that
      // covers the rail there the edge is the whole width, and the page slides over the corner.
      final cardBar = [
        if (card && edges.top > 0)
          PositionedDirectional(
            key: const ValueKey('shell-status-bar'),
            start: 0,
            end: 0,
            top: 0,
            height: edges.top,
            child: IgnorePointer(child: _sideTone(rail: true, const _StatusStrip(rule: false))),
          ),
        if (card)
          PositionedDirectional(
            key: const ValueKey('shell-card-top'),
            start: barOver && !wide && _open != null ? 0 : railW + UnderStrip.corner,
            end: 0,
            top: edges.top,
            height: 1,
            child: IgnorePointer(child: _sideTone(rail: true, Builder(builder: (context) => ColoredBox(color: context.tokens.color('app-rail-rule'))))),
          ),
      ];
      final cardCorner = [
        if (card && !covered)
          PositionedDirectional(
            key: const ValueKey('shell-card-corner'),
            start: railW,
            top: edges.top,
            width: UnderStrip.corner,
            height: UnderStrip.corner,
            child: IgnorePointer(
              child: _sideTone(
                rail: true,
                Builder(builder: (context) => CustomPaint(painter: _CardCorner(ground: context.tokens.color('glacier-bg'), line: context.tokens.color('app-rail-rule'), rtl: Directionality.of(context) == TextDirection.rtl))),
              ),
            ),
          ),
      ];
      final community = _circleScope ?? _workspaceScope;
      return _ShellScope(
        shell: this,
        dashboard: community != null && community.enabled(AppState.of(context)) ? community : null,
        openingCircle: _landing != null,
        filesSidebar: filesSidebar,
        wide: wide,
        canToggle: canHide,
        rail: rail,
        panel: panel,
        docked: docked,
        open: _open != null,
        thread: _open == null ? null : _thread,
        showing: _open == null ? null : _showing,
        aside: aside?.id,
        rings: _dockRings,
        status: widget.status,
        child: _withFiles(ListenableBuilder(
          listenable: _backs,
          builder: (_, frame) => PopScope(
            canPop: !(_paneBack.value || _sideBack.value || (!membersBeside && membersOf != null) || asideOver),
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              // Over a phone's page the members aside is what back puts away first.
              if (!membersBeside && membersOf != null) return closeCircleMembers();
              // A thread standing in its page's place likewise.
              if (asideOver) return closeAside();
              // Beside Settings' list its page is all there is to go back from: back leaves Settings whole.
              if (wide && settingsOpen && _showing == 'settings' && (_open?.isCurrent ?? false)) return go('messages');
              // What is open closes first; then the list goes back from Archived or Settings, or stops choosing.
              (_paneBack.value ? _pane : _side).currentState?.maybePop();
            },
            child: frame!,
          ),
          // A mouse's side buttons go back and forward, as they do in a browser.
          child: Listener(
            onPointerDown: (e) {
              if (e.buttons & kBackMouseButton != 0) {
                back();
              } else if (e.buttons & kForwardMouseButton != 0) {
                forward();
              }
            },
            child: ColoredBox(
            color: t.color('glacier-bg'),
            child: Stack(children: [
              if (railed)
                PositionedDirectional(
                  key: const ValueKey('shell-rail'),
                  start: 0,
                  top: 0,
                  bottom: 0,
                  width: railW,
                  child: _sideTone(rail: true, Offstage(offstage: covered, child: TickerMode(enabled: !covered, child: _rail(panel: panel, footRoom: panelRoom + (dialup ? 0 : ProfilePanel.fadeOf(t)) + edges.bottom)))),
                ),
              if (railed) PositionedDirectional(key: const ValueKey('shell-rail-rule'), start: railW, top: 0, bottom: 0, width: 1, child: Offstage(offstage: covered, child: _sideTone(rail: true, Builder(builder: (context) => ColoredBox(color: context.tokens.color('app-rail-rule')))))),
              PositionedDirectional(
                key: const ValueKey('shell-side'),
                start: railW + (railed ? 1 : 0),
                top: 0,
                bottom: 0,
                width: hidden ? 0 : side - (railed ? 1 : 0),
                // The list is a panel of its own tone, beside an open page and alone on a folded phone alike.
                child: _sideTone(Offstage(
                  offstage: covered || hidden,
                  child: TickerMode(
                    // A collapsed list stays mounted. Pause its voice meters until it is visible again.
                    enabled: !covered && !hidden,
                    // The list is at the window's left: on the Mac its header leaves the window's three buttons room.
                    child: TopBarLights(child: HeaderCover(
                      covered: !wide && _open != null,
                      // Beside a pane the list is a column of the window: what hangs under its header (the update
                      // banner) is as wide as the list, not laid across list and pane both.
                      // Dial-Up beside a pane: the whole list in the era's raised window border, as its other windows
                      // are (_SideFrame).
                      // Not where the look's windows have no border of their own (`--app-chrome-frames: none`,
                      // Runestone): the list and the pane beside it are then two panels of one frame, their headings
                      // on one line.
                      child: _column(wide, side, _SideFrame(on: dialup && wide && t.raw('app-chrome-frames')?.trim() != 'none', child: _sized(Stack(children: [
                        Positioned.fill(
                          child: NotificationListener<NavigationNotification>(
                            onNotification: (n) {
                              _sideBack.value = n.canHandlePop;
                              return false;
                            },
                            child: _WithFilesSidebar(
                              sidebar: filesSidebar,
                              child: NotificationListener<ScrollNotification>(
                                onNotification: _pillHeard,
                                child: _sidePages ??= AppShell._apart(Navigator(
                                  key: _side,
                                  observers: _sideObservers,
                                  onGenerateRoute: (_) => PageRouteBuilder<void>(pageBuilder: (context, _, _) => const ConversationsScreen()),
                                )),
                              ),
                            ),
                          ),
                        ),
                        // Under the panel, the list's own tone rising out of nothing: what scrolls down to it fades out
                        // and is gone behind it, not drawn at full brightness round the panel. Over the list, under
                        // the call banner that stands above the panel; the rail's
                        // in its own tone below. Not under the bevelled chrome, whose eras drew no fades and whose list
                        // wears a raised frame.
                        if (panel && !dialup)
                          PositionedDirectional(
                            key: const ValueKey('shell-profile-fade-side'),
                            start: 0,
                            end: 0,
                            bottom: 0,
                            height: edges.bottom + panelRoom + ProfilePanel.fadeOf(t),
                            child: IgnorePointer(child: _ProfileFade(solid: edges.bottom + panelRoom - ProfilePanel.gapOf(t))),
                          ),
                        // In a space's call beside the pane the list stays as it is: the call is the top of the space's
                        // page in the pane, its chat under it (SpaceSplit).
                        // The way round floats over the list's end, clear of the bar at the foot of a phone's
                        // screen; the list leaves it room (AppShell.pillRoom). Not on a wide phone, where it
                        // stands at the window's right.
                        // On a phone Settings is a page over the list, with its own way back and no bar under it.
                        PositionedDirectional(
                            start: docked ? null : 0,
                            end: docked ? edges.right : 0,
                            // Dial-Up's taskbar is silver down to the screen's edge, under the bar at its foot.
                            bottom: dialup ? 0 : edges.bottom,
                            child: IgnorePointer(
                              ignoring: !wide && settingsOpen && !style.unified,
                              child: AnimatedOpacity(
                                opacity: !wide && settingsOpen && !style.unified ? 0 : 1,
                                duration: const Duration(milliseconds: 160),
                                // Held to its corner as it shrinks: the foot's middle, or the corner it stands in.
                                // The rail is the navigation: nothing at the list's foot.
                                child: railed
                                        ? const SizedBox.shrink()
                                    : dialup
                                        ? ColoredBox(
                                            key: const ValueKey('taskbar'),
                                            color: DialupColors.of(t).chrome,
                                            child: Padding(padding: EdgeInsets.only(bottom: edges.bottom), child: _pill(upright: false)),
                                          )
                                    : docked
                                        ? ScaleTransition(
                                            key: const ValueKey('pill-scale'),
                                            scale: _pillScale,
                                            alignment: Alignment.bottomRight,
                                            child: _pill(upright: true),
                                          )
                                        // Laid along the list's foot it keeps the list's width as it grows smaller:
                                        // laid out wider by as much as it is scaled down, so the room round it stays
                                        // the same on its sides as under it.
                                        : LayoutBuilder(
                                            key: const ValueKey('pill-scale'),
                                            builder: (context, box) => AnimatedBuilder(
                                              animation: _pillScale,
                                              child: _pill(upright: false),
                                              builder: (context, pill) {
                                                final k = _pillScale.value;
                                                final tall = NavPill.clearance(t) - NavPill.inset(t);
                                                return SizedBox(
                                                  width: box.maxWidth,
                                                  height: tall * k,
                                                  child: OverflowBox(
                                                    minWidth: box.maxWidth / k,
                                                    maxWidth: box.maxWidth / k,
                                                    minHeight: tall,
                                                    maxHeight: tall,
                                                    alignment: Alignment.bottomCenter,
                                                    child: Transform.scale(scale: k, alignment: Alignment.bottomCenter, child: pill),
                                                  ),
                                                );
                                              },
                                            ),
                                          ),
                              ),
                            ),
                          ),
                        // The call you're in: a banner just above the dock; not while the call
                        // itself is open, nor under a page on a phone. Beside a dock stood up, it keeps clear of it.
                        // Beside the call's own space in the pane (SpaceSplit) the call is there to see: the banner is for
                        // looking at another space.
                        // Not where your profile is an island at the sidebar's foot, which holds the call itself
                        // (below): only the bevelled chrome's square panel keeps the bar above it.
                        // And not in a list put away or under a page over the whole window, where nobody sees it: its
                        // faces had the window drawn at the screen's rate while anyone talked (the sixth performance
                        // audit, shell23). It is made as the call then is when the list comes back.
                        if (!hidden && !(panel && !dialup) && _showing != 'voice' && !(!wide && (settingsOpen || _open != null)) && !(wide && (_paneShowsCall || OpenSpaces.isCall(Voice.instance.session))))
                          PositionedDirectional(
                            start: t.space(3),
                            end: docked ? edges.right + NavPill.railWidth(t) : t.space(3),
                            bottom: edges.bottom + (panel ? panelRoom - ProfilePanel.gapOf(t) : railed ? t.space(3) : dialup ? NavPill.taskbarHeight + t.space(2) : docked ? NavPill.inset(t) : (NavPill.clearance(t) - NavPill.inset(t)) * (Sms.computer ? pillScrolledScale : 1) + t.space(2)),
                            child: CallBanner(onOpen: openCall),
                          ),
                      ])))),
                    )),
                  ),
                )),
              ),
              // Under the panel the rail's tone too (the list's is in its own stack, under the call banner): what scrolls
              // down to the panel fades out behind it ([_ProfileFade]).
              if (panel && !dialup)
                PositionedDirectional(
                  key: const ValueKey('shell-profile-fade-rail'),
                  start: 0,
                  width: railW,
                  bottom: 0,
                  height: edges.bottom + panelRoom + ProfilePanel.fadeOf(t),
                  child: Offstage(offstage: covered, child: IgnorePointer(child: _sideTone(rail: true, _ProfileFade(solid: edges.bottom + panelRoom - ProfilePanel.gapOf(t))))),
                ),
              // Your profile and Settings over the foot of the rail and the list together, its face out past its start;
              // under a page that slides over the list, and gone with it.
              if (panel)
                PositionedDirectional(
                  // The face a gap in from the window's edge, as the panel's end is from the list's; the panel's end
                  // where it was.
                  start: edges.left + ProfilePanel.gapOf(t),
                  width: railW + side - ProfilePanel.gapOf(t) * 2 - edges.left,
                  bottom: edges.bottom + ProfilePanel.gapOf(t) + ProfilePanel.standOf(t),
                  // The island holds the call you are in while its bar would be shown: not with the call itself open,
                  // nor under a page on a phone.
                  child: Offstage(
                    offstage: covered,
                    child: TickerMode(
                      enabled: !covered,
                      child: _sideTone(_profilePanel(
                        call: !dialup && _showing != 'voice' && !(!wide && (settingsOpen || _open != null)) && !(wide && (_paneShowsCall || OpenSpaces.isCall(Voice.instance.session)))
                            ? CallBanner(onOpen: openCall, island: true)
                            : null,
                      )),
                    ),
                  ),
                ),
              // Without the rail there is no card: beside an open page the bar over the list is the page's tone, as the
              // rest of it is. A computer's window has no status bar over it (no top padding).
              // On Android the bar is laid across the whole window instead, further up (AppShell.androidBar).
              if (!dialup && edges.top > 0 && wide && !card && !AppShell.androidBar)
                PositionedDirectional(key: const ValueKey('shell-status-bar'), start: 0, top: 0, height: edges.top, width: side, child: IgnorePointer(child: ColoredBox(color: t.color('glacier-bg')))),
              // The line between the list and the pane. Not under Dial-Up, where the list's own raised border ends it
              // (_SideFrame): the strip of teal desktop that stood there is gone.
              if (wide && !dialup && !hidden) PositionedDirectional(key: const ValueKey('shell-rule'), start: railW + side, top: 0, bottom: 0, width: 1, child: ColoredBox(color: t.color('app-rule'))),
              if (!barOver && !covered) ...cardBar,
              if (!wide) ...cardCorner,
              PositionedDirectional(
                key: const ValueKey('shell-pane'),
                start: wide ? railW + side + (dialup || hidden ? 0 : 1) : 0,
                top: 0,
                bottom: 0,
                end: (membersBeside && membersOf != null) || asideBeside ? asideW + 1 : 0,
                // With nothing open on a narrow screen the pane is empty air over the list: touches go through.
                // Over all of a narrow window, a page is at the window's left too.
                // With the list put away the pane is at the window's left, and leaves the Mac's three buttons room.
                child: _lightsIf(!wide || (hidden && !railed), IgnorePointer(
                  ignoring: !wide && _open == null,
                  child: _sized(NotificationListener<NavigationNotification>(
                    onNotification: (n) {
                      _paneBack.value = n.canHandlePop;
                      return false;
                    },
                    child: _panePages ??= AppShell._apart(Navigator(
                      key: _pane,
                      observers: _paneObservers,
                      onGenerateRoute: (_) => PageRouteBuilder<void>(opaque: false, pageBuilder: (context, _, _) => const _Base()),
                    )),
                  )),
                )),
              ),
              // A circle's members in an aside at the window's end (lib/ui/circles/members_drawer.dart): beside the chat
              // on a wide window, a line between them; on a phone over the page's end, the rest of the page dimmed
              // and a touch on it putting the aside away.
              Positioned.fill(
                key: const ValueKey('members-scrim-place'),
                child: Unfold(
                  room: false,
                  rise: 0,
                  child: membersOf == null || membersBeside ? null : GestureDetector(
                    key: const ValueKey('circle-members-scrim'),
                    behavior: HitTestBehavior.opaque,
                    onTap: closeCircleMembers,
                    child: ColoredBox(color: t.sheetScrim),
                  ),
                ),
              ),
              if (membersOf != null && membersBeside) PositionedDirectional(end: asideW, top: 0, bottom: 0, width: 1, child: ColoredBox(color: t.color('app-rule'))),
              // The page takes or gives its room at once; the aside itself comes in from the window's end over it, and
              // leaves the same way (lib/ui/motion/fold.dart).
              PositionedDirectional(
                key: const ValueKey('members-place'),
                end: 0,
                top: 0,
                bottom: 0,
                width: _asideW,
                child: Unfold(
                  room: false,
                  from: Alignment(Directionality.of(context) == TextDirection.rtl ? -1 : 1, 0),
                  rise: 28,
                  child: membersOf == null ? null : (_membersAside ??= CircleMembersAside(
                    key: ValueKey('members-aside-${membersOf.seed}'),
                    seed: membersOf.seed,
                    onClose: closeCircleMembers,
                    // The circle's invite drawer, as Add people at the top of the members drawer opened it; raised from
                    // inside the frame, so what it opens finds the shell.
                    onAddPeople: () {
                      final c = Circles.instance.bySeed(membersOf.seed);
                      if (c != null) unawaited(showCircleInvite(_side.currentContext ?? context, c));
                    },
                  )),
                ),
              ),
              // A thread in the aside (lib/ui/chat/thread_aside.dart): at the window's end beside the page, a line between
              // them, or in the page's place where the pane has no room for both. Told its own size, as the pane is.
              if (asideBeside) PositionedDirectional(end: asideW, top: 0, bottom: 0, width: 1, child: ColoredBox(color: t.color('app-rule'))),
              PositionedDirectional(
                key: const ValueKey('aside-place'),
                end: 0,
                top: 0,
                bottom: 0,
                width: _asideW,
                child: Unfold(
                  room: false,
                  from: Alignment(Directionality.of(context) == TextDirection.rtl ? -1 : 1, 0),
                  rise: 28,
                  child: aside == null
                      ? null
                      : KeyedSubtree(
                          key: const ValueKey('shell-aside'),
                          child: _sized(KeyedSubtree(key: ValueKey('aside-${aside.id}'), child: aside.builder(context, closeAside))),
                        ),
                ),
              ),
              // The line between the list and the pane, dragged to make the list wider or narrower; double clicked,
              // as it was made. Over both, so the pointer finds it on either side of the line. Not while a circle's
              // members are over the page, the list dimmed under them.
              if (wide && !hidden && (membersOf == null || membersBeside))
                PositionedDirectional(
                  key: const ValueKey('shell-split'),
                  start: railW + side + (dialup ? 0 : 0.5) - SplitHandle.widthOf(context) / 2,
                  top: 0,
                  bottom: 0,
                  width: SplitHandle.widthOf(context),
                  child: SplitHandle(
                    label: 'Resize the list',
                    onDrag: (dx) => setState(() => _dragged = AppShell.sideWidthAt(room, (_dragged ?? side) + dx)),
                    onDone: () => PaneWidth.keep(AppState.of(context), 'list', _dragged),
                    onReset: () {
                      setState(() => _dragged = null);
                      PaneWidth.keep(AppState.of(context), 'list', null);
                    },
                  ),
                ),
              // The line between the chat and a circle's members beside it, dragged the same way: toward the chat
              // makes the members wider, whichever side of the window they are at (the end: the left in Arabic or
              // Hebrew; the handle says how far it went toward the end). Not over a phone's page, where the aside is
              // as wide as it is made.
              if (membersOf != null && membersBeside)
                PositionedDirectional(
                  key: const ValueKey('members-split'),
                  end: asideW + 0.5 - SplitHandle.widthOf(context) / 2,
                  top: 0,
                  bottom: 0,
                  width: SplitHandle.widthOf(context),
                  child: SplitHandle(
                    label: 'Resize the members list',
                    onDrag: (dx) => setState(() => _membersDragged = AppShell.membersWidthAt(t, paneRoom, AppShell.membersWidthAt(t, paneRoom, _membersDragged) - dx)),
                    onDone: () => PaneWidth.keep(AppState.of(context), 'members', _membersDragged),
                    onReset: () {
                      setState(() => _membersDragged = null);
                      PaneWidth.keep(AppState.of(context), 'members', null);
                    },
                  ),
                ),
              // The line between the chat and a thread beside it, dragged as the members' is. Not where the thread
              // stands in the page's place.
              if (asideBeside)
                PositionedDirectional(
                  key: const ValueKey('thread-split'),
                  end: asideW + 0.5 - SplitHandle.widthOf(context) / 2,
                  top: 0,
                  bottom: 0,
                  width: SplitHandle.widthOf(context),
                  child: SplitHandle(
                    label: 'Resize the thread',
                    onDrag: (dx) => setState(() => _threadDragged = AppShell.threadWidthAt(paneRoom, AppShell.threadWidthAt(paneRoom, _threadDragged) - dx)),
                    onDone: () => PaneWidth.keep(AppState.of(context), 'thread', _threadDragged),
                    onReset: () {
                      setState(() => _threadDragged = null);
                      PaneWidth.keep(AppState.of(context), 'thread', null);
                    },
                  ),
                ),
              // Under Android's status bar, without the rail (beside it the card's: [cardBar]), one solid strip from edge
              // to edge, over the list, the page and anything beside it, at every width. The list's tone, with the
              // list's hairline under it, not the rail's near-black. Its icons follow the strip, light on a dark one.
              // Not under a call that fills a phone's screen, whose black ground runs under the bar with its light
              // icons.
              if (AppShell.androidBar && !card && !dialup && edges.top > 0 && barOver)
                PositionedDirectional(
                  key: const ValueKey('shell-status-bar'),
                  start: 0,
                  end: 0,
                  top: 0,
                  height: edges.top,
                  child: IgnorePointer(child: _sideTone(const _StatusStrip())),
                ),
              if (barOver) ...cardBar,
              if (wide) ...cardCorner,
              PositionedDirectional(
                start: 0, end: 0, top: 0,
                child: MessageBanner(hasIsland: panel && !dialup && !covered),
              ),
              // The call's picture while its page is not on the screen (GMFB-64, lib/ui/calls/call_float.dart): over the list
              // and the pane, under a call ringing.
              Positioned.fill(child: CallFloatLayer(onOpen: openCall)),
              // A group calling (lib/voice): over everything, until joined or put away.
              const PositionedDirectional(start: 0, end: 0, top: 0, child: RingCard()),
              // A friend's invite into a circle, or a circle's link opened from outside the app: said over everything
              // as it comes, with Join and Not now (lib/ui/circles/circle_invite_card.dart); it gives way to a call.
              // Someone new, asked into the alpha testers' circle: a strip across the whole top, once
              // (lib/ui/circles/alpha_invite.dart); under a call ringing and a friend's invite, which it gives way to.
              if (!StoreBuild.on) const PositionedDirectional(start: 0, end: 0, top: 0, child: AlphaInviteBanner()),
              const PositionedDirectional(start: 0, end: 0, top: 0, child: CircleInviteBanner()),
              // The command palette (KeyCommand.quickSwitch; lib/ui/command_palette/command_palette.dart): it takes no room here and
              // draws over everything while up. What it lists is made only while it is up.
              PositionedDirectional(
                start: 0,
                top: 0,
                width: 0,
                height: 0,
                child: CommandPalette(shell: this, open: _switcher, search: _searchScope, onOpenChange: (v) => setState(() {
                  _switcher = v;
                  if (!v) _searchScope = null;
                })),
              ),
            ]),
          ),
          ),
        )),
      );
    });
  }
}

/// Something shown in the aside at the window's end beside what the pane shows (AppShellState.openAside): a thread
/// (lib/ui/chat/thread_aside.dart), in
/// the place a circle's members have. [builder] is given what puts it away, for its own cross.
@immutable
class ShellAside {
  const ShellAside({required this.id, required this.builder});

  /// What it is, told apart from any other: asking for the same again changes nothing, and [AppShell.asideOf] says it.
  final String id;
  final Widget Function(BuildContext context, VoidCallback close) builder;

  /// How wide the pane must be for the aside to stand beside what it shows. In a narrower one (a small window, the
  /// pane of a folding phone opened out) it stands in the page's place, with its cross back to it.
  static const besideAt = 600.0;

  /// How wide it is beside a page in a pane [pane] wide.
  static double widthIn(double pane) => (pane * 0.4).clamp(least, 420.0);

  /// The narrowest it is made, and dragged (AppShell.threadWidthAt): a reply's line is still read in it.
  static const least = 300.0;
}

/// Keep the conversations navigator and its scroll position alive behind My files.
class _WithFilesSidebar extends StatelessWidget {
  const _WithFilesSidebar({required this.sidebar, required this.child});
  final ValueNotifier<Widget?>? sidebar;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final link = sidebar;
    if (link == null) return child;
    return ValueListenableBuilder<Widget?>(
      valueListenable: link,
      child: child,
      builder: (context, files, conversations) => Stack(fit: StackFit.expand, children: [
        Offstage(
          offstage: files != null,
          child: ExcludeFocus(excluding: files != null, child: TickerMode(enabled: files == null, child: conversations!)),
        ),
        if (files != null)
          Padding(
            padding: EdgeInsets.only(bottom: AppShell.pillRoom(context) + MediaQuery.paddingOf(context).bottom),
            child: GhostPage(title: 'Browse', onBack: AppShell.maybeOf(context)?.close, body: files),
          ),
      ]),
    );
  }
}

/// What a page asks of the frame, one for each of [AppShell]'s static lookups.
enum _Ask { wide, toggle, filesSidebar, aside, rail, pillRoom, docked, thread, showing, status }

/// What the frame tells the pages under it: found by [AppShell]'s static lookups, each of which is told again only
/// when what it asked of changes. Told of everything, the chat being left drew every message on the screen again for
/// the page opened in its place (the sixth performance audit, shell22). A lookup of the scope itself, with no [_Ask],
/// is still told of everything.
class _ShellScope extends InheritedModel<_Ask> {
  const _ShellScope({this.filesSidebar, this.dashboard, required this.shell, required this.wide, required this.canToggle, required this.openingCircle, required this.rail, this.panel = false, required this.docked, required this.open, required this.thread, this.showing, this.aside, this.rings = 5, this.status, required super.child});
  final bool openingCircle;
  final TldrScope? dashboard;

  /// What is in the aside at the window's end, by its [ShellAside.id]; null with nothing there (the members are not
  /// said here).
  final String? aside;

  /// How many rings the pill stood up has, its circle's face among them: what a list leaves room for under it.
  final int rings;

  /// What is kept under the list's search field, as this frame has it ([AppShell.status]). Asked of the [shell], the
  /// frame before would answer with this one's.
  final Widget? status;

  /// What else is open in the pane, by its name ([AppShell.show]'s `showing`): a Signal or Telegram chat is
  /// `inbox:<network>:<chat>`.
  final String? showing;
  final ValueNotifier<Widget?>? filesSidebar;
  final AppShellState shell;
  final bool wide;
  final bool canToggle;
  final bool rail;

  /// Your profile panel is laid over the list's foot (ProfilePanel): a list leaves its room ([AppShell.pillRoom]).
  final bool panel;
  final bool docked;

  /// Whether anything is open in the pane, a page with neither a [thread] nor a name ([showing]) among them: a row that
  /// marks the pane's own dashboard asks the shell (`pageOpen`), and must be told.
  final bool open;
  final int? thread;

  @override
  bool updateShouldNotify(_ShellScope old) => old.dashboard != dashboard || old.open != open || old.openingCircle != openingCircle || old.filesSidebar != filesSidebar || old.wide != wide || old.canToggle != canToggle || old.rail != rail || old.panel != panel || old.docked != docked || old.thread != thread || old.showing != showing || old.aside != aside || old.rings != rings || old.status != status;

  @override
  bool updateShouldNotifyDependent(_ShellScope old, Set<_Ask> asked) => asked.any((ask) => switch (ask) {
        _Ask.wide => old.wide != wide,
        _Ask.toggle => old.canToggle != canToggle,
        // Whether the page asking is the one open is part of the answer.
        _Ask.filesSidebar => old.filesSidebar != filesSidebar || old.showing != showing || old.open != open,
        _Ask.aside => old.aside != aside,
        _Ask.rail => old.rail != rail,
        // All that the pill's and the profile panel's places are worked out from.
        _Ask.pillRoom => old.rail != rail || old.panel != panel || old.docked != docked || old.rings != rings,
        _Ask.docked => old.docked != docked,
        _Ask.thread => old.thread != thread,
        _Ask.showing => old.showing != showing || old.open != open,
        _Ask.status => old.status != status,
      });
}

/// A page open in the pane: it draws its way back only while the list is not beside it.
class _PanePage extends StatelessWidget {
  const _PanePage({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => PaneRoot(isBeside: AppShell.wideOf(context), child: child);
}

/// Under every page in the pane. Beside the list it is what the pane says with nothing open; over the list it is
/// nothing at all, and the list is seen through it.
class _Base extends StatelessWidget {
  const _Base();

  @override
  Widget build(BuildContext context) {
    if (!AppShell.wideOf(context)) return const SizedBox.expand();
    final frame = context.dependOnInheritedWidgetOfExactType<_ShellScope>()!;
    if (frame.openingCircle) {
      return const GhostPage(title: 'Loading space…', back: false, body: SkeletonChat.lines(bottom: 64));
    }
    // Unfolding a phone with a dashboard open must not start a second reader.
    if (frame.shell._page is TldrDashboard) return const SizedBox.expand();
    if (frame.dashboard case final scope?) {
      return TldrDashboard.forScope(scope);
    }
    final own = frame.shell.widget.nothing;
    // The dashboard is the default. Turning it off reveals the logo and the switch to bring it back.
    return TldrPane(nothing: own != null ? own(context) : const _Nothing());
  }
}

/// The pane before a conversation is chosen.
class _Nothing extends StatelessWidget {
  const _Nothing();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    // Dial-Up: with no window open there, the pane is the window's own silver and its words the window's ink; it was
    // the era's teal desktop, which Matt took out with the strip of it beside the list (2026-11-17: "use the normal
    // window colour").
    final dialup = isBevelChrome(t);
    final ink = dialup ? DialupColors.of(t).onChrome : null;
    // The logo as wide as a phone's loading page has it on this screen (lib/ui/shell/launch_gate.dart). That page is the
    // whole window, and in here the screen is the pane's own share of it (_sized), so the window itself is asked: in
    // any window wide enough to have a pane it is the splash's widest, 340.
    final view = View.maybeOf(context);
    final across = view == null ? MediaQuery.sizeOf(context).width : view.physicalSize.width / view.devicePixelRatio;
    return ColoredBox(
      color: dialup ? DialupColors.of(t).chrome : t.color('glacier-bg'),
      child: Center(
        child: Padding(
          padding: EdgeInsets.all(t.space(6)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            // In the page's ink, as the loading page has it, and the words as close under it as a computer's splash
            // has its own.
            PaneLogo(width: PhoneSplash.logoWidth(across), color: ink ?? t.color('app-ink')),
            SizedBox(height: t.space(2)),
            // The Circles tab lists circles, not conversations: it says so.
            ValueListenableBuilder(
              valueListenable: ConversationsScreen.shownTab,
              builder: (context, tab, _) => Text(
                tab == ConversationsScreen.circlesTab ? 'Choose a circle' : 'Choose a conversation',
                textAlign: TextAlign.center,
                style: pageText(t, t.fontSize('lg'), weight: dialup ? 'bold' : 'semibold', color: ink ?? t.color('app-ink-2')),
              ),
            ),
            // The TL;DR dashboard's switch: turned on, the dashboard is the pane in place of all this.
            SizedBox(height: t.space(5)),
            TldrSwitch(ink: ink),
          ]),
        ),
      ),
    );
  }
}

/// The logo in the pane before anything is chosen: the loading page's (lib/art/loading_logo.dart), as wide as the
/// loading page has it and, as there, by itself in the page's ink, and
/// standing, the film's first frame (the same day: "make the logo on this section static"). It was the still mark
/// on its black tile, 56 across; on a computer, the ghost the mark used to be, 40.
///
/// [width] is the loading page's own: a phone's [PhoneSplash.logoWidth] of the window, a computer's splash's
/// (lib/desktop/ui/launch_splash.dart). A pane with less room than that, across or down, has the logo as large as
/// fits and never cut: it takes its place in the pane's column as a [Flexible], and what the words under it leave
/// is what it has. In a window only just wide the pane has 271 across for it, and a small phone held on its side
/// about 250 down.
class PaneLogo extends StatelessWidget {
  const PaneLogo({super.key, required this.width, required this.color});

  /// How wide it is where the pane has the room.
  final double width;

  /// What it is drawn in: the page's ink.
  final Color color;

  @override
  Widget build(BuildContext context) => Flexible(
        child: FittedBox(fit: BoxFit.scaleDown, child: LoadingLogo(key: const ValueKey('pane-logo'), width: width, color: color, turning: false)),
      );
}

/// Dial-Up's list beside a pane in the era's raised window border, two rings of light and shade round all of it, the
/// shade down its right where the pane begins (Bevel's own painter). Always in the tree, drawing nothing where [on] is
/// false (every other look, a phone's narrow screen), so the list keeps its place, and what is open in it, as the
/// window changes.
class _SideFrame extends StatelessWidget {
  const _SideFrame({required this.on, required this.child});
  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final edge = on ? Bevel.edgeOf(context) : 0.0;
    return CustomPaint(
      painter: on ? BevelPainter(colors: DialupColors.of(context.tokens), style: BevelStyle.raised, face: DialupColors.of(context.tokens).chrome, ring: Bevel.ringOf(context)) : null,
      child: Padding(padding: EdgeInsets.all(edge), child: child),
    );
  }
}

/// The strip under Android's status bar (AppShell.androidBar): the tone it is drawn in, the list's under Uplink's own
/// look, the rail's over the card beside it; a hairline of the list's rule along its foot ([rule]); and the bar's icons
/// light on it where it is dark and dark where it is light, whatever is under it.
class _StatusStrip extends StatelessWidget {
  const _StatusStrip({this.rule = true});

  /// Not over the card, whose own edge is the line under the bar.
  final bool rule;

  @override
  Widget build(BuildContext context) {
    final color = context.tokens.color('glacier-bg');
    final dark = color.computeLuminance() < 0.4;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: const Color(0x00000000),
        statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        statusBarBrightness: dark ? Brightness.dark : Brightness.light,
      ),
      child: ColoredBox(
        key: const ValueKey('shell-status-strip'),
        color: color,
        child: !rule ? null : Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(key: const ValueKey('shell-status-rule'), height: 1, width: double.infinity, child: ColoredBox(color: context.tokens.color('app-rule'))),
        ),
      ),
    );
  }
}

/// Under your profile panel: the side's tone, clear at its top and eased to the whole of it where the panel's face
/// begins, then [solid] of it down to the window's foot, so what scrolls behind the panel fades out on its way there.
class _ProfileFade extends StatelessWidget {
  const _ProfileFade({required this.solid});
  final double solid;

  @override
  Widget build(BuildContext context) {
    final ground = context.tokens.color('glacier-bg');
    return Column(children: [
      Expanded(
        child: GradientFill(
          LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            // Eased, not straight: no hard line where the fade starts.
            colors: [for (final a in const [0.0, 0.18, 0.5, 0.82, 1.0]) ground.withValues(alpha: ground.a * a)],
            stops: const [0.0, 0.3, 0.6, 0.85, 1.0],
          ),
          child: const SizedBox.expand(),
        ),
      ),
      SizedBox(
        height: math.max(0.0, solid),
        child: DecoratedBox(
          // Where the fade is poured (GradientShapes) this is put in place of what is beneath it, not over it: the same
          // picture, its edge smoothed as the fade's is, so where the two meet no line of the list shows through.
          decoration: BoxDecoration(color: ground, backgroundBlendMode: GradientShapes.here && ground.a == 1 ? BlendMode.src : null),
          child: const SizedBox.expand(),
        ),
      ),
    ]);
  }
}

/// The card's top corner beside the rail (UnderStrip): the rail's tone outside a quarter circle, and the rail's line
/// round it, joining the line beside the rail to the card's top edge. Mirrored where the app reads right to left.
class _CardCorner extends CustomPainter {
  const _CardCorner({required this.ground, required this.line, required this.rtl});
  final Color ground, line;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width;
    if (rtl) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    final square = Path()..addRect(Offset.zero & size);
    final round = Path()..addOval(Rect.fromCircle(center: Offset(r, r), radius: r));
    canvas.drawPath(Path.combine(PathOperation.difference, square, round), Paint()..color = ground);
    canvas.drawArc(Rect.fromCircle(center: Offset(r, r), radius: r - 0.5), math.pi, math.pi / 2, false, Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1);
  }

  @override
  bool shouldRepaint(_CardCorner old) => old.ground != ground || old.line != line || old.rtl != rtl;
}
