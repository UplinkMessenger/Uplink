import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_notes/uplink_notes.dart' show MarkdownView;

import '../../account/account.dart' show Account;
import '../../analytics/analytics.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../art/pixel_emoji.dart';
import 'package:uplink_plugin_sdk/plugin_icon.dart';
import '../../appearance/backgrounds.dart' show inkOn, lookCorner, lookRim;
import '../../circles/circles.dart';
import '../../claude/claude_network.dart';
import '../../chat/chat.dart';
import '../../app/finding.dart';
import '../../files/drive.dart' show Drive;
import '../../friends/buddies.dart' show Buddies;
import '../../friends/file_card.dart';
import '../../friends/groups.dart';
import '../../inbox/chat_links.dart';
import '../../inbox/human_check.dart' show HumanCheck;
import '../../inbox/inbox.dart';
import '../../inbox/merged_chats.dart';
import '../../inbox/scams.dart';
import '../../inbox/workspaces.dart' show workspaceOnly, workspacesOf;
import '../../app/keys.dart';
import '../../kit/fold.dart';
import '../../kit/graphite.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../notes/notes_doc.dart';
import '../../plugins/codes.dart' show CodesPlugin;
import '../../plugins/human_check.dart' show heldCount, openHeld;
import '../../plugins/list.dart';
import '../../plugins/plugin.dart' show MessageFacts, PluginAction, PluginHost, PluginSource, RowLook;
import '../../plugins/registry.dart' show AppStore, PluginSection;
import '../../plugins/spam.dart' show SpamPlugin;
import '../../plugins/ui.dart' show FilterButton, InboxBarTheme, MarkAllRead, PluginRow;
import '../../sms.dart';
import '../../souls/souls_send.dart' show SoulsCard;
import '../../store_build.dart';
import '../../ai/summaries.dart';
import '../../topics/topics.dart';
import '../../voice/channels.dart';
import '../../voice/voice.dart';
import '../../wallet/pay_card.dart' show walletPreview;
import '../account/account_screens.dart' show ChangePasswordScreen, ShowWordsScreen;
import '../people/blocking.dart';
import '../common/boned.dart' show BonedText, boneWords;
import 'chat_settings.dart' show ChatSettingsScreen;
import '../circles/circle_face.dart';
import '../circles/circle_invite_card.dart' show circleInviteRows;
import '../circles/circle_paid.dart' show MyAccessLink, hasCirclePasses;
import '../circles/circle_screen.dart';
import '../circles/new_circle.dart';
import '../command_palette/command_palette.dart' show ChatSearch;
import '../common/common.dart';
import 'compose.dart';
import '../dialup/dialup.dart';
import '../settings/feedback_screen.dart' show FeedbackButton;
import '../../files/files.dart' show myFilesHere, openMyFiles;
import 'followed_topics.dart';
import '../inbox/group_drawer.dart' show showGroupDrawer;
import '../calls/hangout_screen.dart';
import '../inbox/inbox_selector.dart';
import '../inbox/inbox_ui.dart';
import '../look/interaction_motion.dart';
import '../motion/motion.dart';
import 'list_order.dart';
import 'merged_chat_ui.dart';
import '../people/new_group.dart' show NewGroupScreen;
import 'notes_screen.dart';
import '../account/secure_reminder.dart';
import '../settings/settings.dart';
import '../shell/shell.dart';
import '../shell/sidebar_typing.dart';
import 'skeleton.dart';
import '../people/souls.dart' show SoulsChip;
import '../space_designs/space_design.dart';
import 'swipe_actions.dart';
import '../tldr/tldr_dashboard.dart' show TldrDashboard;
import '../shell/update_banner.dart';
import '../people/username_friends.dart' show PaidRequests;
import '../calls/voice_screen.dart';
import '../calls/watched.dart' show Look;
import '../shell/window_chrome.dart' show MacChrome;

/// Home: every conversation, the newest first, with a search over names, numbers and the last message.
///
/// While Android's store is being read it says so: an arc and "Loading your conversations…" the first time, and a
/// thin bar under the search when a later read takes a moment. A read that fails is said, with a way to try again,
/// never shown as an empty list.
///
/// Several conversations can be chosen at once and deleted or archived together (Matt, the same day: "allow selecting
/// multiple convos to delete them"): a conversation's long press has Select, then a tap adds or takes away, and the
/// bar at the top counts them.
///
/// It is the list of the app's frame (lib/ui/shell/shell.dart), on a phone and on a computer. The way to a new chat, the
/// contacts, the archive and Settings is the frame's pill at the list's foot, as the Mac's sidebar has it; what a row
/// opens goes to the frame's pane, and the conversation open there is marked. Shown with no frame round it (a test of
/// this screen alone) it has New
/// message and Settings in its header and Archived as a row at its foot, and opens pages over itself.
class ConversationsScreen extends StatefulWidget {
  const ConversationsScreen({super.key, this.archived = false, this.selectAll = false});

  /// The Archived page: the same list, of the conversations put away.
  final bool archived;

  /// The Archived page opens with every conversation in it chosen, for the bar at the top to take them back out or
  /// delete them: asked for from the Archive ring's menu (lib/ui/shell/shell.dart).
  final bool selectAll;

  /// The tab the main list is showing (null for Messages): the wide window's empty pane reads it, so it can say
  /// "Choose a circle" while the Circles tab is up (lib/ui/shell/shell.dart).
  static final shownTab = ValueNotifier<String?>(null);

  /// The Circles tab's id among the tabs.
  static const circlesTab = '*circles';

  /// A tab asked for from outside the list (a circle's invite banner pressed, or a circle's link opened from outside the
  /// app: lib/ui/circles/circle_invite_card.dart): the list shows it, and sets this back to null.
  static final wantTab = ValueNotifier<String?>(null);

  /// The main list on the screen, for the keyboard's commands to ask of (GMFB-41, lib/app/keys.dart): its conversations
  /// in the order shown, all of them, opening one, and Mark all as read. Null while there is none; never the
  /// Archived page.
  static ConversationList? live;

  /// How many times the other networks' unread chats have been counted: a test counts by it.
  @visibleForTesting
  static int unreadChatWalks = 0;
  // The palette only observes this while open or running a saved rule.
  static final searchChanges = ValueNotifier<int>(0);

  @override
  State<ConversationsScreen> createState() => _ConversationsScreenState();
}

/// What the keyboard's commands ask of the main list (ConversationsScreen.live): the texts and Uplink's own
/// conversations, which have a thread; another network's chats are not among them.
abstract class ConversationList {
  /// The tab shown, in the order it is drawn, whatever is typed in its search.
  List<Conversation> get order;

  /// Every conversation not archived, of every tab.
  List<Conversation> get every;
  bool get searchReady;
  PluginSection? searchSection(int thread);
  PluginSection? chatSection(String key);
  bool hiddenSection(PluginSection? section);

  void openConversation(Conversation c);

  /// Every unread conversation in the tab shown marked read.
  Future<void> markShownRead();

  // What the command palette asks besides (lib/ui/command_palette/command_palette.dart): each is what a row or a menu
  // of the list already does.

  /// How many conversations, chats and spaces are unread in the tab shown: what [markShownRead] would mark, and the
  /// number on the list's own Mark all read row.
  int get unreadShown;

  /// The conversations, of every tab, whose newest message or unsent draft the list's search finds [query] in, the
  /// newest first: the same folded words its search field looks through, less the names.
  List<Conversation> saying(String query);

  /// The rows the plugins put under the search, as the list has them now (the cleaner's Clean up, while there is
  /// something to clean).
  List<({LucideIcon icon, String label, VoidCallback press})> get quickActions;

  /// Archives [c], or takes it back out, as its menu does: said, with Undo.
  Future<void> archive(Conversation c);

  /// Mutes [c]'s notifications, or lets them sound again, as its menu does.
  Future<void> mute(Conversation c);

  /// Reflect a change in the open chat's settings while its write is in flight.
  void previewPin(int thread, bool pinned);

  /// Opens a space of one's own, as a press on its row in Messages does.
  void openSpace(VoiceChannel v);
}

/// A row brought up in the list: a conversation with something unread that is not muted, a space with unread messages.
bool isUnreadRow(Object row) => switch (row) {
      Conversation c => c.unread && !c.muted,
      InboxChat c => c.unread > 0 && !c.muted,
      VoiceChannel v => !Voice.instance.loadingHistory(v) && Voice.instance.unreadIn(v) > 0,
      _ => false,
    };

/// [row] as the list's order sees it (lib/ui/chat/list_order.dart): its own name, when its newest message was written
/// ([at], for a space, whose time is its newest message's or its call's), and whether it is brought up ([unread],
/// where the list knows better than the row: the conversation open in front of the person is being read).
ListEntry listEntry(Object row, {bool pinned = false, DateTime? at, bool? unread}) => switch (row) {
      Conversation c => ListEntry(row: c, key: ListEntry.textKey(c.id), at: at ?? c.date, unread: unread ?? isUnreadRow(c), pinned: pinned),
      InboxChat c => ListEntry(row: c, key: ListEntry.chatKey(c.network, c.id), at: at ?? c.date, unread: unread ?? isUnreadRow(c), pinned: pinned),
      VoiceChannel v => ListEntry(row: v, key: ListEntry.spaceKey(v.room), at: at ?? DateTime.fromMillisecondsSinceEpoch(0), unread: unread ?? isUnreadRow(v), pinned: pinned),
      _ => throw ArgumentError('not a row of the list: $row'),
    };

class _ConversationsScreenState extends State<ConversationsScreen> with WidgetsBindingObserver implements ConversationList {
  /// The conversations of texts in the order they are drawn: what the keys that step through them go by.
  @override
  List<Conversation> get order => _drawn.isEmpty ? _shown : [for (final r in _drawn) if (r is Conversation) r];

  @override
  bool get searchReady => _feed.items != null && !_feed.more;

  @override
  PluginSection? searchSection(int thread) => _plugins.sectionOfText(thread);

  @override
  PluginSection? chatSection(String key) => _plugins.sectionOfChat(key);

  @override
  bool hiddenSection(PluginSection? section) => section == null
      ? !_plugins.othersShown()
      : section.section.filter && !_plugins.shown(section);

  @override
  List<Conversation> get every => [for (final c in _all ?? const <Conversation>[]) if (!c.archived) c];

  @override
  void openConversation(Conversation c) => unawaited(_open(c));

  @override
  Future<void> markShownRead() => _markAllRead(_section);

  @override
  int get unreadShown => _unreadTexts(_section).length + _unreadChats(_section).length + _unreadSpaces(_section).length;

  @override
  List<Conversation> saying(String query) {
    final q = fold(query.trim());
    if (q.isEmpty) return const [];
    return filterInbox(every, q, (c) => foundBy(_folded(c).$1));
  }

  @override
  List<({LucideIcon icon, String label, VoidCallback press})> get quickActions =>
      _plugins.headerActions(context, ListPlace(section: _section, groups: _plugins.groups(_all ?? const [])));

  @override
  Future<void> archive(Conversation c) => _archive(c);

  @override
  Future<void> mute(Conversation c) => _mute(c);

  @override
  void openSpace(VoiceChannel v) => unawaited(_openVoice(v));

  /// The conversations and how the reading of them stands (lib/chat/conversation_feed.dart): read there, drawn here.
  late final ConversationFeed _feed = ConversationFeed(archived: widget.archived, onRead: (lot) => _plugins.take(lot), stale: () => _besides != _drawnBesides)..addListener(_fed);
  List<Conversation>? get _all => _feed.items;

  /// What the list is drawn by that comes with a reading and is in none of the conversations read: how the plugins have
  /// sorted them, of which nobody is told where it is done as a lot is handed over (TagStore.take: a plugin just switched
  /// on, a long list still being sorted); whether the phone this computer is paired with deletes for one, which it
  /// says once it is reached ([Sms.can], lib/desktop/remote.dart: the chosen ones' bar and the cleaner's Clean up); and
  /// whether this phone's texts are off, which Settings turns on without a word to the list ([Sms.textsOff]).
  (int, bool, bool) get _besides => (_plugins.tags.version, Sms.can('deleteThreads'), Sms.textsOff);

  /// [_besides] as the list was last drawn.
  (int, bool, bool)? _drawnBesides;
  String _query = '';
  StreamSubscription<int>? _changes;
  StreamSubscription<int>? _readsHere;

  /// Why the last read failed, in Android's words; null when it did not.
  String? get _error => _feed.error;

  /// A read has been going for long enough to say so.
  bool get _slow => _feed.slow;

  /// Older conversations are still being read behind the ones shown.
  bool get _more => _feed.more;

  /// How many conversations are archived, for the row that leads to them.
  int _archived = 0;
  int _counted = 0;

  /// The whole readings acted on, and when the last one was asked for.
  int _wholeSeen = 0;
  DateTime _loadedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// The rows held where they are though they have been read (lib/ui/chat/list_order.dart), the view they were held in
  /// (the tab, and whether a search is on), and the rows as last drawn.
  final ListHold _hold = ListHold();
  String? _view;
  List<Object> _drawn = const [];

  /// Lets the rows held go once the list has been left alone ([ListHold.due]); never while a finger is on it.
  Timer? _letGo;

  /// The list was touched: what is held stays a while longer.
  void _touched() => _hold.touch();

  /// Sets [_letGo] for when the rows held are due to go; nothing while none is held.
  void _armLetGo() {
    final due = _hold.due;
    if (due == null) {
      _letGo?.cancel();
      _letGo = null;
      return;
    }
    final wait = due.difference(ListHold.clock());
    _letGo?.cancel();
    _letGo = Timer(wait.isNegative ? Duration.zero : wait + const Duration(milliseconds: 20), () {
      _letGo = null;
      if (!mounted) return;
      // A finger is on the list: once it is off, and the list has been left alone again.
      if (_hold.touching) {
        _hold.touch();
        return _armLetGo();
      }
      setState(() {});
    });
  }

  /// [list] with every touch of it noted: a finger down or up, a wheel turned, the pointer moved over it.
  Widget _watched(Widget list) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _hold.down(),
        onPointerUp: (_) => _hold.up(),
        onPointerCancel: (_) => _hold.up(),
        onPointerHover: (_) => _touched(),
        onPointerSignal: (_) => _touched(),
        child: list,
      );

  /// [row] is being read by something done to it here: held where it is once it comes back read
  /// (lib/ui/chat/list_order.dart).
  void _readHere(Object row) => _hold.readHere(listEntry(row).key);

  /// The conversation open in the frame's pane as the list last knew: its row is read again as it gives way.
  int? _openWas;

  /// The conversations chosen, while several are being chosen. Empty: not choosing.
  final Set<int> _selected = {};

  /// The Archived page that opens with everything chosen has chosen it.
  bool _choseAll = false;

  /// What can be seen of the texting app this one replaced (android/.../Arriving.kt), for the note about RCS.
  Arriving _arriving = const Arriving();

  /// Beside Google Messages (SmsStatus.beside): RCS stays on there on purpose, so the notice about it is not shown.
  bool _beside = false;

  bool get _selecting => _selected.isNotEmpty;

  /// The frame this list is in (lib/ui/shell/shell.dart), which opens what the list asks for in its pane; null where the
  /// list is shown alone.
  AppShellState? _shell;

  PointerDownEvent? _dashboardStart;

  // A chat row owns its horizontal drags (pin, archive and delete). The
  // fixed search strip is a safe place to swipe left to the dashboard.
  Widget _dashboardAccess(Widget search) {
    final shell = _shell;
    if (shell == null || widget.archived || _selecting || AppShell.wideOf(context)) return search;

    void open() {
      if (!mounted || shell.pageOpen || _selecting || AppShell.wideOf(context)) return;
      Keys.searchFocus.unfocus();
      shell.show(const TldrDashboard(key: ValueKey('tldr-dashboard'), standalone: true), showing: 'tldr');
    }

    // Observe the drag without competing with text selection or search taps.
    // The pane's existing swipe-back recognizer dismisses it to the right.
    return Listener(
      key: const ValueKey('messages-dashboard-swipe'),
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        final touch = event.kind == PointerDeviceKind.touch || event.kind == PointerDeviceKind.stylus;
        _dashboardStart = touch && _dashboardStart == null && _query.isEmpty && !Keys.searchFocus.hasFocus ? event : null;
      },
      onPointerCancel: (_) => _dashboardStart = null,
      onPointerMove: (event) {
        final start = _dashboardStart;
        if (start == null || start.pointer != event.pointer) return;
        final delta = event.position - start.position;
        if (delta.dy.abs() > 32 || delta.dx > 16) _dashboardStart = null;
      },
      onPointerUp: (event) {
        final start = _dashboardStart;
        _dashboardStart = null;
        if (start == null || start.pointer != event.pointer || _query.isNotEmpty) return;
        final delta = event.position - start.position;
        if (delta.dx <= -64 && delta.dy.abs() <= 32) open();
      },
      child: Row(children: [
        Expanded(child: search),
        const SizedBox(width: 4),
        IconTap(key: const ValueKey('messages-dashboard'), icon: Lucide.layoutGrid, label: 'Dashboard', box: 44, onPressed: open),
      ]),
    );
  }

  // --- plugins (lib/plugins) -----------------------------------------------------------------------------------------
  // What the plugins that are switched on add to this list: sections with chips under the search field, how a
  // section's rows look, and what fills the list's slots. All of it is asked of [_plugins]; none of it is decided here.
  late final ListPlugins _plugins = ListPlugins(
    changed: () {
      if (mounted && !widget.archived) ConversationsScreen.searchChanges.value++;
      if (mounted) setState(() {});
    },
    open: (thread) {
      final c = _all?.where((c) => c.id == thread).firstOrNull;
      if (c != null) _open(c);
    },
    refresh: _load,
  );

  /// The section whose chip is chosen; null is the main list.
  String? _section;

  /// Back at the list from what was open, or something else opened in its place: the row of the conversation that
  /// was open is read again (it was read, written in, muted, archived or deleted there), with the newest ones and the
  /// archive's count. Everything was read again here, lot after lot, at each conversation opened.
  void _back() {
    _look();
    final was = _openWas;
    _openWas = _shell?.thread;
    _countArchived();
    _feed.changed(was ?? -1);
  }

  /// The reading moved on (lib/chat/conversation_feed.dart): drawn, and what a whole reading says is acted on once.
  void _fed() {
    if (!mounted) return;
    final items = _feed.items ?? const <Conversation>[];
    if (!widget.archived) {
      ChatMapWarmup.instance.textRows(items);
      ConversationsScreen.searchChanges.value++;
    }
    final whole = _feed.whole != _wholeSeen;
    _wholeSeen = _feed.whole;
    setState(() {
      if (!whole) return;
      // A conversation that has gone is no longer chosen.
      _selected.removeWhere((id) => !items.any((c) => c.id == id));
      // Opened to choose them all: once, as they first arrive.
      if (widget.archived && widget.selectAll && !_choseAll) {
        _choseAll = true;
        _selected.addAll(items.map((c) => c.id));
      }
    });
    // The Archive ring's menu says how many are here; its number, how many of them are unread (GMFB-14).
    if (whole && widget.archived) {
      _shell?.archived.value = items.length;
      _shell?.archivedUnread.value = items.where((c) => c.unread).length;
    }
    // One gone from Messages since the last reading (archived from its own settings where the list leaves the archived
    // out, say): the archive is counted again.
    if (!widget.archived) {
      final shown = {for (final c in items) if (!c.archived) c.id};
      final left = _inMessages.any((id) => !shown.contains(id));
      _inMessages = shown;
      if (left) _recountSoon();
    }
  }

  /// The app or its window was left, or come back to. Left: the rows held where they were go to their own places
  /// while nobody is looking (lib/ui/chat/list_order.dart). Come back to after a while: everything is read again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final watching = state == AppLifecycleState.resumed;
    if (watching == _hold.watching) return;
    _hold.watching = watching;
    if (!watching) {
      if (_hold.settle() && mounted) setState(() {});
    } else {
      // If the device clock was corrected while away, the previous read
      // can appear to be in the future. Don't wait for it to catch up.
      final age = ListHold.clock().difference(_loadedAt);
      if (age.isNegative || age > const Duration(minutes: 1)) _load();
    }
  }

  @override
  void initState() {
    super.initState();
    if (!widget.archived) ConversationsScreen.live = this;
    // What was open in the pane has closed, or given way to something else: read again, as on coming back to the
    // list from a page.
    _shell = AppShell.maybeOf(context)?..closed.addListener(_back);
    // How many are archived as the archive's own page last counted them, after each whole reading of it (one moved back
    // out there, say): Messages' row goes by that too. It was counted again only as Messages was read, and said two
    // once the archive was empty (review, 2026-12-04).
    if (!widget.archived) _shell?.archived.addListener(_archivedHeard);
    // Someone blocked, or no longer: what was summed up of their words is on their row no more ([Summaries.ignored]).
    // And the names a circle's row, or a space's, says of friends (CircleRow).
    _blocks = Look(Buddies.instance, () => [for (final b in Buddies.instance.blocked) b.id, for (final c in _spacesHere()) ...namesIn(c)], _summed);
    _untilMidnight();
    // A summary made comes into its row; who is in a voice channel comes into its.
    Summaries.instance.addListener(_summed);
    // Who is in a voice channel comes into its row, and what is said in a space into the space's: only where a row here
    // shows it (a message in a circle's space is nothing of this list's, and drew all of it again). Who is merely in a
    // space is in no row: heard too, every coming, going and greeting in any space of any circle drew the whole list
    // again (the sixth performance audit, list31).
    Voice.instance.shape.addListener(_summed);
    _spoken = Look(Voice.instance, _spokenNow, _summed);
    Snoozed.instance.addListener(_summed);
    // A snooze that ends is said here where the device has no notification for it (GMFB-36).
    if (!widget.archived) Snoozed.back = _snoozeBack;
    Circles.instance.addListener(_summed);
    ConversationsScreen.wantTab.addListener(_wanted);
    _wanted();
    // Telegram's and Bluesky's chats (lib/inbox): each signed-in network is a tab, and its chats come into it.
    _inbox.addListener(_summed);
    _heard = Look(Inbox.instance.changes, _inboxNow, _summed);
    _assisting = Look(ClaudeNetwork.changes, _assistantsNow, _summed);
    WidgetsBinding.instance.addObserver(this);
    _hold.watching = (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) == AppLifecycleState.resumed;
    _openWas = _shell?.thread;
    _load();
    _look();
    // A text came or went: it is among the newest, so those are read again, and its conversation by itself where it
    // is not among them.
    // The archive is counted again too, once the changes stop for a moment, where a change can touch it: some
    // conversation not known (-1, as a computer's archiving says), one this list doesn't hold (it leaves the archived
    // out), or one it holds as archived (a text brings it back out). On every change it read the whole archive twice
    // over on Android (review, 2026-12-04).
    _changes = Sms.instance.changes.stream.listen((thread) {
      final held = thread == -1 ? null : _all?.where((c) => c.id == thread).firstOrNull;
      _feed.changed(thread);
      if (held == null || held.archived) _recountSoon();
    });
    // A conversation was marked read from here: its row alone.
    _readsHere = Sms.instance.reads.stream.listen(_feed.refresh);
  }

  // The links between one person's chats too (lib/inbox/chat_links.dart): a chat linked or let go is drawn again.
  final Listenable _inbox = Listenable.merge([Inbox.instance.switches, ChatLinks.instance]);

  /// The networks themselves, heard only for what this list draws of them ([_inboxNow]). A network tells of
  /// everything (someone typing, a receipt, a message deleted in one chat, a save, a helper being fetched), and each
  /// telling drew the whole list and every row on the screen again (the sixth performance audit, convlist2).
  late final Look _heard;

  /// Everything the list and its rows read of the networks: whether each has a tab and is signed in, its chats shown
  /// and archived as their rows are drawn and sorted, what Uplink's own lists and the Human check say of them, and
  /// for the network whose own tab is shown every chat it has.
  ///
  /// And the day, by which every row says its time ("Yesterday"): nothing tells of midnight, so the first word of a
  /// network in a new day draws the list, as each word did.
  ///
  /// With the list to be drawn again already (a helper tells of all its chats one by one), or with no frames (the
  /// window hidden, the app put away), nothing is looked at: the next frame there is draws the list, as it did for any
  /// word, and the chats are not made and compared for each one.
  List<Object?> _inboxNow() {
    if (!_building && ((context as Element).dirty || !WidgetsBinding.instance.framesEnabled)) return [Object()];
    final tab = widget.archived ? null : inboxOfTab(_section);
    return [
      ListHold.clock().day,
      for (final n in Inbox.instance.networks) ...[
        n.soon,
        n.enabled,
        n.state,
        n.step,
        n.name,
        n.heldIds,
        if (n.state == InboxState.ready) ...[
          ChatsSeen(n.shownChats, apart: workspacesOf(n) != null),
          ChatsSeen(n.archivedChats),
          n.localList('pinned'),
          n.localList('notspam'),
          // As the build read them, where it is the build that asks ([_tabChats]).
          if (identical(n, tab)) ChatsSeen(_tabChats ?? n.chats),
        ],
      ],
    ];
  }

  /// The assistants' chats (lib/claude/claude_network.dart), each shown while its plugin is on, heard only for what
  /// their rows show, as the networks are ([_inboxNow]). A task under way says what it is doing every 2.5 seconds,
  /// which no row says, and each saying drew the whole list again (the sixth performance audit, list33).
  late final Look _assisting;
  List<Object?> _assistantsNow() => [
        ListHold.clock().day,
        for (final n in ClaudeNetwork.visible) ...[n.id, ChatsSeen(n.shownChats), ChatsSeen(n.archivedChats), n.localList('pinned')],
      ];

  /// The chats of the network whose own tab is shown, as the build under way read them; null outside a build.
  List<InboxChat>? _tabChats;

  /// One person's linked chats as this page lists them (lib/inbox/merged_chats.dart: the archived ones on the Archived
  /// page). Each asking walks every linked person's chats, and a build of Messages asked three times: the rows, and
  /// the unread count twice. Asked once for a build now, and never kept past it ([_building]): what they are made
  /// from changes without a word to this list, and a menu or the command palette asks between builds.
  List<InboxChat> get _linkedHere {
    final merged = MergedChats.instance;
    if (!_building) return widget.archived ? merged.archivedChats : merged.shownChats;
    return _linked ??= widget.archived ? merged.archivedChats : merged.shownChats;
  }

  List<InboxChat>? _linked;
  bool _building = false;

  /// The archive's number as the archive's page last counted it (AppShellState.archived), for the Archived row.
  void _archivedHeard() {
    final n = _shell?.archived.value;
    if (n != null) _archivedIs(n);
  }

  /// [n] archived, as the phone or the archive's own page counts them. Where the list carries the archived ones,
  /// flagged (Android's), and holds more of them than that, those rows are read again: one moved out of the archive
  /// from its own page sends no change, and Messages kept it as archived, out of the list and in the row's number
  /// (review, 2026-12-04).
  void _archivedIs(int n) {
    if (!mounted) return;
    if (n != _archived) setState(() => _archived = n);
    final held = [for (final c in _all ?? const <Conversation>[]) if (c.archived) c.id];
    if (held.length <= n) return;
    for (final id in held) {
      _feed.refresh(id);
    }
  }

  /// What Messages showed at the last reading, to tell when one leaves it ([_fed]).
  Set<int> _inMessages = const {};

  /// The archive counted again a moment after the last of a run of changes ([_countArchived]); not on its own page.
  Timer? _recount;
  void _recountSoon() {
    if (widget.archived) return;
    _recount?.cancel();
    _recount = Timer(const Duration(milliseconds: 600), _countArchived);
  }

  /// Who is blocked, whose words are summed up on no row.
  late final Look _blocks;

  /// Every row says its time by the day ("Yesterday"), and nothing tells of midnight: the list is drawn again then.
  Timer? _midnight;
  void _untilMidnight() {
    final now = ListHold.clock();
    _midnight = Timer(DateTime(now.year, now.month, now.day + 1).difference(now) + const Duration(seconds: 1), () {
      _untilMidnight();
      _summed();
    });
  }

  void _summed() {
    if (mounted) setState(() {});
  }

  /// What this list shows of the spaces: the newest message, the counts and how many are in the call of each space of
  /// one's own, and whether it waits for the relay; the call of each group of friends, whose row is its conversation's;
  /// and in the Circles tab every circle's spaces, whose row says the newest of them all. Off the rail that tab's
  /// button counts the circles anyone is talking in. A relay lost empties the calls and tells only the rooms.
  ///
  /// And what tells nothing here, which any word of a space drew: the day, by which every row says its time (after a
  /// sleep such a word may come before the timer, [_untilMidnight]), and what friends are called and look like.
  late final Look _spoken;
  List<Object?> _spokenNow() {
    final v = Voice.instance, tab = _section == circlesTab;
    return [
      ListHold.clock().day,
      // By their ids: whoever was heard from last is put at the end of the friends.
      for (final b in [...Buddies.instance.all]..sort((a, b) => a.id.compareTo(b.id))) (b.id, b.state, b.name, b.username, b.picture),
      ...Groups.instance.all,
      if (!_railed) for (final c in Circles.instance.all) Circles.instance.liveSpaces(c).isNotEmpty,
      for (final c in [...v.channels, if (tab) for (final c in Circles.instance.all) ...c.channels])
        if (!c.hangout) ...[
          c.seed,
          _inCall(c),
        ] else if (c.circle == null || tab) ...[
          c.seed,
          if (c.circle == null) ...[_inCall(c), v.heldHangout(c)?.historyUnavailable] else ...v.inChannel(c),
          if (v.loadingHistory(c)) true else ...[v.lastMessage(c), v.unreadIn(c), v.mentionsIn(c)],
        ],
    ];
  }

  /// The spaces a row here says something of: those that stand by themselves, and every circle's in the Circles tab.
  Iterable<VoiceChannel> _spacesHere() => [
        for (final c in Voice.instance.channels) if (c.hangout && c.circle == null) c,
        if (_section == circlesTab) for (final c in Circles.instance.all) ...c.channels,
      ];

  /// Whether the list was last drawn beside the rail, which has the circles in place of a tab here.
  bool _railed = false;

  void _snoozeBack(String title) {
    if (mounted) toast(context, '$title is back from snooze');
  }

  /// The Circles tab's rows: circles offered and not yet joined, then each circle. Only circles:
  /// spaces of one's own are in Messages among the conversations, a group of friends' in its conversation.
  List<Object> _circlesTabRows() {
    final rest = <Object>[...Circles.instance.all];
    return [
      if (_query.isEmpty && hasCirclePasses) const MyAccessLink(),
      if (_query.isEmpty) ...circleInviteRows(context, Circles.instance.invites, circlesFollow: rest.isNotEmpty),
      ...rest,
    ];
  }

  /// A tab asked for from outside ([ConversationsScreen.wantTab]); not on the Archived page.
  void _wanted() {
    final want = ConversationsScreen.wantTab.value;
    if (want == null || widget.archived) return;
    ConversationsScreen.wantTab.value = null;
    if (mounted) setState(() => _section = want);
  }

  @override
  void dispose() {
    if (identical(ConversationsScreen.live, this)) ConversationsScreen.live = null;
    _blocks.dispose();
    _midnight?.cancel();
    Summaries.instance.removeListener(_summed);
    Voice.instance.shape.removeListener(_summed);
    _spoken.dispose();
    Snoozed.instance.removeListener(_summed);
    if (Snoozed.back == _snoozeBack) Snoozed.back = null;
    Circles.instance.removeListener(_summed);
    ConversationsScreen.wantTab.removeListener(_wanted);
    _inbox.removeListener(_summed);
    _heard.dispose();
    _assisting.dispose();
    _shell?.closed.removeListener(_back);
    _shell?.archived.removeListener(_archivedHeard);
    _recount?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _plugins.dispose();
    _letGo?.cancel();
    _changes?.cancel();
    _readsHere?.cancel();
    _feed
      ..removeListener(_fed)
      ..dispose();
    super.dispose();
  }

  /// Reads what the notices over the list go by: the texting app this one replaced, and (on the phone itself) whether
  /// it stands beside Google Messages. Asked at every page opened or closed, and hardly ever answered otherwise than the
  /// last time: the list is drawn again only where what it draws of them is something else.
  Future<void> _look() async {
    try {
      final a = await Sms.instance.arriving();
      if (mounted && (a.rcsLikely, a.app) != (_arriving.rcsLikely, _arriving.app)) setState(() => _arriving = a);
    } catch (_) {}
    if (Sms.remote) return;
    try {
      final s = await Sms.instance.status();
      if (mounted && s.beside != _beside) setState(() => _beside = s.beside);
    } catch (_) {}
  }

  /// Reads the conversations again, all of them (lib/chat/conversation_feed.dart: the first lot at once, the rest behind
  /// it), and how many are archived.
  Future<void> _load() {
    _loadedAt = ListHold.clock();
    _countArchived();
    return _feed.load();
  }

  /// How many are archived, for the row and the ring that lead to them: asked of the phone, which knows before every
  /// conversation has been read.
  void _countArchived() {
    if (widget.archived) return;
    final asked = ++_counted;
    // One reading of the archive gives both numbers, how many and how many of them are unread: every backend's count
    // is its archive's length (review, 2026-12-04: on Android the two were each a whole reading of it).
    Sms.instance.conversationsPage(archived: true).then((page) {
      if (!mounted || asked != _counted) return;
      final n = page.items.length;
      _archivedIs(n);
      _shell?.archived.value = n;
      _shell?.archivedUnread.value = page.items.where((c) => c.unread).length;
    }).catchError((_) {});
  }

  /// The list's rows in their order: the texts with Telegram's and Bluesky's chats and the spaces among them, every
  /// kind ordered by the one rule (lib/ui/chat/list_order.dart): the
  /// pinned first, what is unread before what is not, the newest first, and a row that has been read held where it
  /// was. While older texts are still being read, a read chat older than the texts held so far waits for them, so the
  /// list does not jump.
  List<Object> _mixed(List<Conversation> shown) {
    // Codes: a Telegram sign-in code is there among the texted ones; any other section is the texts' own.
    final codes = !widget.archived && _codesHost != null;
    final q = _query.toLowerCase();
    // Every other kind the filters sort, as a text is (ListPlugins.sort's chats).
    bool sorted(InboxChat c) => widget.archived || _plugins.showsChat('${c.network}:${c.id}', _section, searching: q.isNotEmpty);
    // Search, archive and network tabs also include workspace channels.
    final workspaceChatsHere = widget.archived || q.isNotEmpty || inboxOfTab(_section) != null;
    // One person's chats on several networks, linked as theirs, are one row in Messages and the Archive (lib/inbox/
    // merged_chats.dart); each chat is still in its own network's tab and a filter's section.
    final merged = MergedChats.instance;
    final folding = _section == null;
    if (folding) {
      merged.noteTexts([...?_all, ...shown]);
      // The linked chats are made from the texts just told of.
      _linked = null;
    }
    final chats = filterInbox([
      for (final n in [...Inbox.instance.ready, if (folding) merged, if (folding) ...ClaudeNetwork.visible])
        for (final c in identical(n, merged) ? _linkedHere : widget.archived ? n.archivedChats : n.shownChats)
          if ((workspaceChatsHere || !workspaceOnly(c)) &&
              !(folding && merged.folds(c)) &&
              switch (_section) {
                CodesPlugin.section => (codes && inboxCode(c) != null) || sorted(c),
                _ => !(codes && inboxCode(c) != null) && sorted(c),
              })
            c,
    ], q, (c) => foundBy(c.title.toLowerCase(), about: c.snippet.toLowerCase(),
        group: c.network == MergedChats.networkId && merged.answers(c.id, q) ? 1 : 0));
    // Spaces: in Messages among the conversations, by their newest message (or now, while anyone is in the call), each
    // with a preview of it. A group's own is not one of them: its conversation stands for it.
    // An archived one is in Archive instead (Voice.archive). A circle's spaces are in their circle (the Circles tab).
    final spaces = _section != null ? const <(DateTime, Object)>[] : [
      for (final v in filterInbox(
        Voice.instance.channels.where((v) => v.hangout && v.circle == null && Voice.instance.archived(v) == widget.archived),
        q, (v) => foundBy(v.name.toLowerCase(), about: Voice.instance.lastMessage(v)?.summary.toLowerCase() ?? ''),
      )) (_spaceDate(v), v as Object),
    ];
    // In a section its own conversations stand newest first whether pinned or not; in the main list the pinned ones
    // head it, a network's among the texts'.
    final main = _section == null;
    bool pinnedChat(InboxChat c) => main && (Inbox.instance.named(c.network)?.isPinned(c) ?? false);
    // The date everything newer than which is held, while older texts are still being read.
    final floor = main ? _feed.floor : null;
    bool here(ListEntry e) => floor == null || e.pinned || e.unread || !e.at.isBefore(floor);
    // The conversation open in the pane with the app in front is being read: it is ordered as read, as its row is
    // drawn, whatever the phone still says of it. It was ordered as unread and drawn as read, so a conversation that
    // could not be marked read (a paired computer whose phone is away) stood at the top looking read.
    final open = _hold.watching ? _shell?.thread : null;
    final entries = <ListEntry>[
      for (final c in shown)
        if (!(folding && merged.foldsText(c))) listEntry(c, pinned: main && c.pinned, unread: c.id == open ? false : null),
      for (final e in [for (final c in chats) listEntry(c, pinned: pinnedChat(c)), for (final v in spaces) listEntry(v.$2, at: v.$1)])
        if (here(e)) e,
    ];
    final held = _hold.follow(entries);
    // What is held is let go once the list has been left alone (ListHold.due).
    _armLetGo();
    return [for (final e in arranged(entries, held: held)) e.row];
  }

  /// Snoozed conversations out of the list until their time, and those back from a snooze at its top until opened
  /// (GMFB-36). A search finds a snoozed one, and the archive is as it was.
  List<Object> _snoozing(List<Object> rows) {
    final z = Snoozed.instance;
    // A space's chat in Messages is snoozed as a conversation is.
    String? keyOf(Object r) => r is Conversation ? Snoozed.text(r.id) : r is VoiceChannel ? Snoozed.space(r.room) : null;
    if (widget.archived || (z.count == 0 && !rows.any((r) => keyOf(r) != null && z.woken(keyOf(r)!)))) return rows;
    final searching = _query.isNotEmpty;
    final woken = <Object>[], rest = <Object>[];
    for (final r in rows) {
      final key = keyOf(r);
      if (key != null && z.hides(key) && !searching) continue;
      (key != null && z.woken(key) ? woken : rest).add(r);
    }
    return [...woken, ...rest];
  }

  /// When the snoozed conversation kept under [key] comes back, in words; null where it isn't snoozed.
  String? _snoozedUntil(String key) {
    final u = Snoozed.instance.until(key);
    return u == null ? null : 'Until ${dayHeading(u)} ${clock(u)}';
  }

  /// The menu's line that snoozes the conversation or the space's chat kept under [key], called [title], or brings it
  /// back (GMFB-36).
  Choice _snoozeChoice(String key, String title) =>
      Choice(Snoozed.instance.hides(key) ? 'Unsnooze' : 'Snooze…', Lucide.clock, () => unawaited(_snooze(key, title)), hint: _snoozedUntil(key));

  /// Snoozes the one kept under [key] until a time chosen from a few; one hidden by a snooze already is brought
  /// straight back instead.
  Future<void> _snooze(String key, String title) async {
    if (Snoozed.instance.hides(key)) {
      Snoozed.instance.unsnooze(key);
      toast(context, 'Back in Messages');
      return;
    }
    await showChoices(context, title: 'Snooze $title: it leaves Messages and comes back at the top${Snoozed.notifies ? ', with a notification' : ''}.', choices: [
      for (final o in Snoozed.choices(DateTime.now()))
        Choice(o.label, Lucide.clock, () {
          Snoozed.instance.snooze(key, o.at, title: title);
          toast(context, 'Snoozed until ${dayHeading(o.at)} ${clock(o.at)}', action: GlacierToastAction(label: 'Undo', onPress: () => Snoozed.instance.unsnooze(key)));
        }),
    ]);
  }

  /// When [v] last had anything happen: now while anyone is in its call, else its newest message or its call's last.
  DateTime _spaceDate(VoiceChannel v) {
    final voice = Voice.instance;
    if (voice.live(v)) return DateTime.now();
    final said = voice.loadingHistory(v) ? 0 : voice.lastMessage(v)?.at ?? 0;
    final active = voice.lastActive(v)?.millisecondsSinceEpoch ?? 0;
    return DateTime.fromMillisecondsSinceEpoch(said > active ? said : active);
  }

  /// Which chat [row] is, and what moves it in the list ([RefreshableList.rowOf]); null for what is no chat. [inbox] is
  /// the network whose own tab is shown.
  ({String key, Object? news})? _rowIn(Object row, InboxNetwork? inbox) => switch (row) {
        Conversation c => (key: ListEntry.textKey(c.id), news: (c.date, c.unread, c.pinned)),
        InboxChat c => (key: ListEntry.chatKey(c.network, c.id), news: (c.date, c.unread, (inbox ?? Inbox.instance.named(c.network))?.isPinned(c))),
        VoiceChannel v => (key: ListEntry.spaceKey(v.room), news: (Voice.instance.lastMessage(v)?.id, Voice.instance.unreadIn(v), _inCall(v) > 0)),
        Circle c => (key: 'c:${c.seed}', news: null),
        _ => null,
      };

  /// How many are in [v]'s call now, this device among them.
  static int _inCall(VoiceChannel v) {
    final voice = Voice.instance;
    final here = voice.session?.channel.room == v.room;
    return here ? 1 + voice.session!.members.length : voice.inChannel(v).length;
  }

  /// How many are in the call of the group of friends whose conversation [c] is; null where it is not one.
  static int? _groupInCall(Conversation c) {
    final g = Groups.instance.ofThread(c.id);
    if (g == null || g.gone) return null;
    return _inCall(VoiceChannel.ofGroup(g.id, g.name));
  }

  /// A space in Messages, drawn as a conversation is: its name, a preview of its newest message, its unread mark, and
  /// how many are in its call in the time's place. Pressed, it opens as a conversation does (HangoutScreen).
  Widget _spaceRow(VoiceChannel v, {required bool selected}) {
    final voice = Voice.instance;
    final loading = voice.loadingHistory(v);
    final last = loading ? null : voice.lastMessage(v);
    final inCall = _inCall(v);
    final me = voice.hangoutFor(v)?.me;
    final String snippet;
    if (last != null) {
      final who = last.from == me ? 'You' : (last.name.isNotEmpty ? last.name : voice.nameOf(last.from));
      snippet = '$who: ${last.summary}';
    } else {
      snippet = loading ? '' : voice.heldHangout(v)?.historyUnavailable == true ? 'Waiting for the relay server…'.t : 'No messages yet';
    }
    final unread = loading ? 0 : voice.unreadIn(v);
    final c = Conversation(
      id: -(v.seed.hashCode & 0x3fffffff) - 1,
      date: _spaceDate(v),
      people: [Person(address: 'space:${v.seed}', name: v.name)],
      snippet: snippet,
      unread: unread > 0,
      error: false,
      archived: false,
    );
    final t = context.tokens;
    return ConversationRow(
      key: ValueKey('space-row-${v.room}'),
      conversation: c,
      typing: SidebarTyping.space(v),
      loadingPreview: loading,
      timed: last != null || voice.lastActive(v) != null,
      unreadCount: unread,
      mentioned: !loading && voice.mentionsIn(v) > 0,
      selected: selected,
      live: inCall,
      // Its kind's mark: headphones, a speech bubble for texting, a folder for files (lib/ui/circles/circle_face.dart).
      badge: AppIcon(spaceKindIcon(v.kind), size: 12, strokeWidth: 2.4, wash: false, color: t.color(inCall > 0 ? 'app-ink' : 'app-ink-2')),
      onPress: () => _openVoice(v),
      // Snoozed from its menu as a conversation is (GMFB-36).
      onLongPress: () => showHangoutMenu(context, v, onOpen: () => _openVoice(v), more: [
        if (!widget.archived) _snoozeChoice(Snoozed.space(v.room), v.name),
        Choice('Leave space', Lucide.logOut, () => confirmLeaveHangout(context, v)),
      ]),
    );
  }

  /// What each signed-in network's chat says of itself, for the filters to sort it with the texts: its newest message,
  /// whether whoever wrote is a contact, a group, unread, muted, and whether the newest message is this account's.
  List<({String key, MessageFacts facts})> _chatFacts(Map<String, bool> networkSpam) {
    final chats = <({String key, MessageFacts facts})>[];
    final checkSpam = _spamHost != null;
    for (final n in Inbox.instance.ready) {
      final trusted = checkSpam ? n.localList('notspam') : const <String>{};
      for (final c in n.shownChats) {
        if (workspaceOnly(c)) continue;
        final key = '${c.network}:${c.id}';
        if (trusted.contains(c.id)) {
          networkSpam[key] = false;
        } else if (checkSpam && scamOf(c) != null) {
          networkSpam[key] = true;
        }
        chats.add((
          key: key,
          facts: MessageFacts(
            thread: ListPlugins.chatThread(key),
            senders: [c.title],
            text: c.snippet,
            contact: !c.stranger && !c.service,
            group: c.group,
            date: c.date,
            unread: c.unread > 0,
            muted: c.muted,
            outgoing: c.lastFromMe,
          ),
        ));
      }
    }
    return chats;
  }

  /// The spam filter's host while it is on: chats that look like scams go to Spam.
  PluginHost? get _spamHost => widget.archived ? null : _plugins.hostFor(context, SpamPlugin.section);

  /// Connected accounts can refuse read receipts independently of the phone.
  Future<bool> _markChatRead(InboxNetwork? network, InboxChat chat, {bool report = true}) async {
    if (network == null) return false;
    try {
      await network.markRead(chat.id);
      return true;
    } catch (_) {
      if (mounted && report) toast(context, 'Couldn\'t mark this chat as read.', tone: GlacierToastTone.danger);
      return false;
    }
  }

  /// A chat in Spam: why it is there, and Not spam to put it back for good.
  void _pluginActions(InboxChat chat, InboxNetwork network, PluginHost host, PluginAction action) {
    showChoices(context, title: chat.title, choices: [
      Choice(action.label, action.icon, () => action.run(host)),
      Choice('Open conversation', Lucide.messageSquare, () => openInboxChat(context, network, chat)),
      if (chat.unread > 0) Choice('Mark as read', Lucide.checkCheck, () => _markChatRead(network, chat)),
    ]);
  }

  Widget _inboxSpamRow(InboxChat chat, InboxNetwork network, String why, PluginHost host) {
    final c = Conversation(
      id: -(chat.id.hashCode & 0x3fffffff) - 1,
      date: chat.date,
      people: [Person(address: '${chat.network}:${chat.id}', name: chat.title, photo: chat.avatar)],
      snippet: chat.snippet,
      unread: chat.unread > 0,
      error: false,
      archived: false,
    );
    final back = PluginAction(label: 'Not spam', icon: Lucide.check, run: (host) {
      network.setLocal('notspam', chat.id, true);
      host.say('Moved to Messages');
    });
    return PluginRow(conversation: c, look: RowLook(caption: why, word: back), host: host, onPress: () => openInboxChat(context, network, chat), onLongPress: () => openInboxChat(context, network, chat), onSecondary: () => _pluginActions(chat, network, host, back));
  }

  /// The Codes plugin's host while it is on: Telegram's codes go to its tab, and are copied by it.
  PluginHost? get _codesHost => widget.archived ? null : _plugins.hostFor(context, CodesPlugin.section);

  /// A Telegram chat in Codes, drawn as a texted code is: the code large, a tap or the button copies it.
  Widget _inboxCodeRow(InboxChat chat, InboxNetwork network, String code, PluginHost host) {
    final copy = PluginAction(
      label: 'Copy $code',
      icon: Lucide.copy,
      run: (host) async {
        host.copy(code, say: 'Copied $code');
        await _markChatRead(network, chat);
      },
    );
    final c = Conversation(
      id: -(chat.id.hashCode & 0x3fffffff) - 1,
      date: chat.date,
      people: [Person(address: '${chat.network}:${chat.id}', name: chat.title, photo: chat.avatar)],
      snippet: chat.snippet,
      unread: chat.unread > 0,
      error: false,
      archived: false,
    );
    return PluginRow(conversation: c, look: RowLook(value: code, end: copy, tap: copy, title: network.name), host: host, onPress: () => openInboxChat(context, network, chat), onLongPress: () => openInboxChat(context, network, chat), onSecondary: () => _pluginActions(chat, network, host, copy));
  }

  /// The conversations the list shows now: this page's (archived or not), the chosen section's, pinned ones first,
  /// and narrowed by the search.
  List<Conversation> get _shown {
    // Pinned conversations first, each group newest first (the order they arrive in).
    final held = (_all ?? const <Conversation>[]).where((c) => c.archived == widget.archived).toList();
    // Plugins: a section's own conversations, the newest first whether pinned or not; else the main list without
    // the ones a section has taken out of it.
    final all = widget.archived ? held : _plugins.pick(held, _section, searching: _query.trim().isNotEmpty);
    final list = _section != null ? all : [...all.where((c) => c.pinned), ...all.where((c) => !c.pinned)];
    if (_query.trim().isEmpty) return list;
    final q = fold(_query.trim());
    final digits = q.replaceAll(_notDigit, '');
    // Each conversation's words and numbers are folded once for as long as it is held, not at every key pressed
    // (docs/reports/performance-audit.md, finding 8): a search of thousands is then a look through strings made already.
    return filterInbox(list, q, (c) {
      final (said, names, numbers) = _folded(c);
      return foundBy(said, about: names, title: numbers);
    }, digits: digits);
  }

  /// What the search looks through of [c], folded once for as long as it is held: what was last said in it and what is
  /// half written ([saying] looks through these alone), its people's names, and their numbers' digits.
  static (String, String, String) _folded(Conversation c) => _searched[c] ??= (
        [fold(c.snippet), if (c.draft != null) fold(c.draft!)].join('\u001f'),
        [for (final p in c.people) fold(p.label)].join('\u001f'),
        [for (final p in c.people) p.address.replaceAll(_notDigit, '')].join('\u001f'),
      );

  static final RegExp _notDigit = RegExp(r'[^0-9]');
  static final Expando<(String, String, String)> _searched = Expando();

  // --- the tabs --------------------------------------------------------------------------------------------------------

  /// The Circles tab, where the Spaces tab was: each circle, which opens in the list's place (AppShell.openCircle),
  /// and nothing else.
  static const circlesTab = ConversationsScreen.circlesTab;

  /// Hops into [c] and shows it.
  Future<void> _openVoice(VoiceChannel c) async {
    _readHere(c);
    Snoozed.instance.opened(Snoozed.space(c.room));
    // A group of friends' space is its conversation (he chose
    // one chat for both): it opens there, where its call is joined from the top.
    final group = c.group == null ? null : Groups.instance.of(c.group!);
    if (group != null && !group.gone && group.thread >= 0 && Voice.instance.session?.channel.room != c.room) {
      final held = (_all ?? const <Conversation>[]).where((x) => x.id == group.thread).firstOrNull;
      await _open(held ?? Conversation(id: group.thread, date: DateTime.now(), people: [for (final m in group.others) m.person], snippet: '', unread: false, error: false, archived: false));
      return;
    }
    // In its call already, where no shell draws it: its page (lib/ui/space_designs).
    if (Voice.instance.session?.channel.room == c.room && openSpaceCall(context)) return;
    // A hangout opens its page: its chat, who is in it, and a way into voice (lib/ui/calls/hangout_screen.dart).
    // In the conversation's place.
    // A Files space opens its files (lib/files/ui/), in the conversation's place.
    if (c.kind == SpaceKind.files) {
      final shell = AppShell.maybeOf(context);
      final page = circleSpacePage(c, key: ValueKey('files-space-${c.seed}'));
      shell != null ? shell.show(page, showing: 'files:${c.seed}') : push<void>(context, (_) => page);
      return;
    }
    if (c.hangout && Voice.instance.session?.channel.room != c.room) {
      final shell = AppShell.maybeOf(context);
      if (shell != null) {
        Voice.instance.view(c);
        shell.go('voice');
      } else {
        push(context, (_) => HangoutScreen(channel: c));
      }
      return;
    }
    try {
      await Voice.instance.join(c);
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t join: $e', tone: GlacierToastTone.danger);
      return;
    }
    if (!mounted) return;
    // Left while it was connecting (the call's banner has Leave from the first moment): there is no call to show.
    if (Voice.instance.session?.channel.room != c.room) return;
    final shell = AppShell.maybeOf(context);
    if (shell != null) {
      shell.go('voice');
    } else {
      push(context, (_) => const VoiceScreen());
    }
  }

  /// One tab's conversations (null: the main list's), whatever is typed in the search: not the archived ones.
  List<Conversation> _of(String? section) {
    // Asked several times a build (the tabs' counts, Mark all read): worked out once for each list held.
    if (!identical(_ofFor, _all)) {
      _ofFor = _all;
      _ofMemo.clear();
    }
    return _ofMemo[section] ??= () {
      final held = (_all ?? const <Conversation>[]).where((c) => !c.archived).toList();
      return _plugins.pick(held, section, searching: false);
    }();
  }

  List<Conversation>? _ofFor;
  final Map<String?, List<Conversation>> _ofMemo = {};

  /// The row under the search field: the tabs as a segmented toggle and, at its end, the filter. With neither there
  /// is no row. Mark all read is at the end of the title row.
  /// An empty list's words under [lead] (the rows and the toggle that scroll with the list), in [padding].
  Widget _withLead(Widget? lead, EdgeInsets padding, List<Widget> children) => ListView(
        padding: RefreshableList.gutter(context),
        children: [?lead, Padding(padding: padding, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children))],
      );

  /// The rows under the search: Mark all read for the tab shown (quiet with nothing unread), and Share feedback (on the
  /// Mac it is in the window's title strip instead).
  Widget _quickRows(Tokens t, int unread) => Padding(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(2), 0, t.space(2), t.space(2)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (FollowedTopics(AppState.of(context)).all.isNotEmpty)
            ListenableBuilder(
              listenable: TopicSuggestions.of(AppState.of(context)),
              builder: (context, _) {
                final n = TopicSuggestions.of(AppState.of(context)).changeCount;
                return QuickRow(
                  key: const ValueKey('followed-topics'),
                  icon: Lucide.bookmark,
                  label: n == 0 ? 'Followed topics' : 'Followed topics · $n to review',
                  onPress: () => openFollowedTopics(context),
                );
              },
            ),
          // A plugin's (the cleaner's Clean up, while there is something to clean). Dial-Up keeps them in its title bar.
          if (!isBevelChrome(t))
            for (final a in quickActions)
              QuickRow(key: ValueKey('quick-${a.label}'), icon: a.icon, label: a.label, onPress: a.press),
          QuickRow(
            key: const ValueKey('quick-mark-read'),
            icon: Lucide.checkCheck,
            label: 'Mark all read',
            count: unread,
            onPress: unread > 0 ? () => _markAllRead(_section) : null,
          ),
          // My files: the account's own drive (GMFB-37, @matt: "A private file drive for each account, not tied to any
          // space"). Here, under the search, where a phone's list and a computer's sidebar both have it. Only with an
          // account here or on the phone this computer is paired with (the drive is made from its key; myFilesHere), and
          // not in a browser whose build has no Files. Not beside the rail, which has it as a folder under Contacts (Matt,
          // 2026-12-10: "Move the \"your files\" to a file folder under the friends icon in the navigation rail instead of
          // in the sidebar"; lib/ui/shell/shell.dart).
          if (!widget.archived && Sms.filesHere && !AppShell.railOf(context))
            ListenableBuilder(
              listenable: Account.instance,
              builder: (context, _) => myFilesHere() ? QuickRow(key: const ValueKey('my-files'), icon: Lucide.hardDrive, label: Drive.name, onPress: () => openMyFiles(context)) : const SizedBox.shrink(),
            ),
          // In a browser too, words alone (it can't choose a picture yet), sent by the page's own fetch.
          if (!MacChrome.stripEnabled)
            QuickRow(key: const ValueKey('share-feedback'), icon: LucideMore.messageSquareWarning, label: 'Share feedback', onPress: () => FeedbackButton.open(context)),
          // An unreviewed pack's rows look like any other's, so the list says while one runs.
          if (_devPluginOn())
            QuickRow(key: const ValueKey('dev-plugins-on'), icon: Lucide.flaskConical, label: 'A plugin in development is on · Settings › Developer', onPress: () => _shell?.settings('developer', 'Plugins in development')),
        ]),
      );

  void _messageActions(int unread) {
    showChoices(context, title: 'Messages', choices: [
      if (FollowedTopics.owner != null) Choice('Followed topics', Lucide.bookmark, () => openFollowedTopics(context)),
      if (unread > 0) Choice('Mark all read', Lucide.checkCheck, () => _markAllRead(_section)),
      Choice('Share feedback', LucideMore.messageSquareWarning, () => FeedbackButton.open(context)),
      for (final a in quickActions) Choice(a.label, a.icon, a.press),
    ]);
  }

  /// What tells a row of the list from every other, for the ones that move when the order changes.
  static Object _rowId(Object row) => switch (row) {
    Conversation c => ('text', c.id),
    InboxChat c => (c.network, c.id),
    VoiceChannel v => ('space', v.room),
    Circle c => ('circle', c.seed),
    Widget w => w.key ?? w.runtimeType,
    _ => row,
  };

  /// Leave keyboard traversal, returned snoozes and the search order intact.
  Iterable<Object> _grouped(Tokens t, List<Object> rows) sync* {
    if (!t.graphite || !AppShell.railOf(context) || _section != null || _query.isNotEmpty || widget.archived || _selecting) {
      yield* rows;
      return;
    }
    bool pinned(Object row) => switch (row) {
      Conversation c => c.pinned,
      InboxChat c => Inbox.instance.named(c.network)?.isPinned(c) ?? false,
      _ => false,
    };
    Widget heading(String text) => Padding(
      key: ValueKey('heading-$text'),
      padding: const EdgeInsetsDirectional.fromSTEB(18, 11, 12, 7),
      child: Text(text.toUpperCase(), style: t.sectionLabel),
    );
    final start = rows.indexWhere(pinned);
    final end = rows.lastIndexWhere(pinned);
    for (final (i, row) in rows.indexed) {
      if (i == start) yield heading('Pinned'.t);
      if (start >= 0 && i == end + 1) yield heading('Recent'.t);
      yield row;
    }
  }

  /// Whether a plugin in development (lib/plugins/pack) is switched on in the list's registry.
  bool _devPluginOn() {
    final store = AppStore(AppState.of(context));
    return _plugins.registry.plugins.any((p) => p.source == PluginSource.dev && _plugins.registry.isOn(p, store));
  }

  bool _hasNetworkTab(InboxNetwork n) => !n.soon && n.enabled;

  /// The row under the search field: the sections' toggle and the plugins' kinds; null where there is neither.
  Widget? _tabsRow(Tokens t) {
    // Workspaces have their own rail entries, but the service also owns DMs.
    // Keep the tab in place through startup and reconnects.
    final services = [
      if (t.graphite)
        for (final network in Inbox.instance.networks)
          if (_hasNetworkTab(network)) network,
    ];
    final tabs = _plugins.tabs(_section, (section) => setState(() => _section = section), onMenu: _tabMenu,
      marks: {for (final n in services) inboxTab(n): inboxMark(n, size: 17)},
      extra: [
      for (final n in services) (id: inboxTab(n), icon: Lucide.messageSquare, label: n.name, count: 0),
      // Counted by how many circles have anyone in voice now, and the invites not yet answered or put off. Not under
      // the rail, which shows the circles itself; their invites are then atop Messages.
      if (!AppShell.railOf(context)) (id: circlesTab, icon: Lucide.circleDot, label: 'Circles', count: Circles.instance.all.where((c) => Circles.instance.liveSpaces(c).isNotEmpty).length + Circles.instance.invites.where((i) => !i.later).length + Circles.instance.blends.offers.where((o) => !o.later).length),
    ]);
    final kinds = _plugins.kinds;
    // The chats the Human check holds, a line in the filter's menu (lib/plugins/human_check.dart): the button is there
    // for them even where no plugin has a kind.
    final held = heldCount(Inbox.instance);
    if (tabs == null && kinds.isEmpty && held == 0) return null;
    final only = _section != null && (_section == ListPlugins.hiddenView || kinds.any((k) => k.id == _section));
    return Padding(
      // From the search field's edge, which is the cards' edge too.
      padding: t.graphite ? const EdgeInsets.symmetric(horizontal: 10) : EdgeInsetsDirectional.fromSTEB(t.space(2), 0, t.space(2), t.space(2)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _heldWatched((context) {
          final filter = kinds.isEmpty && heldCount(Inbox.instance) == 0
              ? null
              : FilterButton(hidden: _plugins.hiddenCount + heldCount(Inbox.instance), only: only, rows: (context) => _filterRows(kinds));
          final theme = context.dependOnInheritedWidgetOfExactType<InboxBarTheme>();
          if (t.graphite && tabs != null && theme == null) {
            return SplitInboxSelector(tabs: tabs, filter: filter);
          }
          final standard = Container(
            decoration: t.graphite ? BoxDecoration(color: t.color('glacier-segment-track'), borderRadius: BorderRadius.circular(9)) : null,
            height: MarkAllRead.size(t),
            child: Row(children: [
              Expanded(child: tabs ?? const SizedBox.shrink()),
              if (filter != null) ...[
                if (tabs != null && !t.graphite) SizedBox(width: t.space(2)),
                filter,
              ],
            ]),
          );
          return tabs == null || theme == null ? standard : theme.builder(tabs, filter, standard);
        }),
        // One kind shown alone: which, and the way back to everything.
        if (only)
          Padding(
            padding: EdgeInsetsDirectional.only(top: t.space(2), start: t.space(2)),
            child: Row(children: [
              Expanded(
                child: Text(_section == ListPlugins.hiddenView ? 'Hidden by the filter' : 'Only ${_plugins.tabName(_section)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink-2'))),
              ),
              GlacierPressable(
                onPressed: () => setState(() => _section = null),
                builder: (context, state) => Padding(
                  padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(1)),
                  child: Text('Show all', style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color(state.pressed ? 'app-ink-3' : 'app-ink'))
                      .copyWith(decoration: state.focused ? TextDecoration.underline : null)),
                ),
              ),
            ]),
          ),
      ]),
    );
  }

  /// [build] drawn again whenever what the Human check holds changes; once where it isn't running.
  Widget _heldWatched(WidgetBuilder build) {
    final check = HumanCheck.instance;
    return check == null ? Builder(builder: build) : ListenableBuilder(listenable: check, builder: (context, _) => build(context));
  }

  /// The filter's menu: All at the top, and under it each kind of text with its
  /// icon, how many there are, and a tick while it is shown in Messages. A press ticks or unticks it; All ticks every
  /// kind, or, with all ticked, unticks them. Last, while the Human check holds any chats, a line for them that opens
  /// their page, where a row over Messages said so. Where no plugin has a kind, that line alone.
  List<Widget> _filterRows(List<PluginSection> kinds) {
    final app = AppState.of(context);
    final t = context.tokens;
    bool on(PluginSection k) => ListPlugins.kindShown(app, k);
    final others = ListPlugins.othersShownFor(app);
    final all = others && kinds.every(on);
    Widget tick(bool shown) => shown ? AppIcon(Lucide.check, size: 16, color: t.color('app-ink')) : const SizedBox(width: 16, height: 16);
    Widget row(String label, int n, bool shown) => Opacity(
          opacity: shown ? 1 : 0.5,
          child: Row(children: [
            Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
            if (n > 0) ...[SizedBox(width: t.space(3)), Opacity(opacity: 0.6, child: Text('$n')), SizedBox(width: t.space(2))],
          ]),
        );
    final held = heldCount(Inbox.instance);
    final heldRows = [
      if (held > 0) ...[
        if (kinds.isNotEmpty) const GlacierMenuSeparator(),
        GlacierMenuItem(
          key: const ValueKey('humancheck-held-filter'),
          icon: const AppIcon(Lucide.shieldCheck, size: 16),
          shortcut: AppIcon(Lucide.chevronRight, size: 16, color: t.color('app-ink-3')),
          ariaLabel: '$held held for a human check. Show them.',
          onSelect: () => openHeld(context, Inbox.instance),
          child: row('Held for a human check'.t, held, true),
        ),
      ],
    ];
    if (kinds.isEmpty) return heldRows;
    return [
      GlacierMenuItem(
        icon: const AppIcon(Lucide.listFilter, size: 16),
        shortcut: tick(all),
        closes: false,
        ariaLabel: all ? 'All, shown' : 'All',
        onSelect: () {
          for (final k in kinds) {
            app.setFlag('filter_${k.id}', !all);
          }
          app.setFlag(ListPlugins.othersKey, !all);
        },
        child: row('All', 0, true),
      ),
      const GlacierMenuSeparator(),
      // Everything no kind has: personal texts above all.
      GlacierMenuItem(
        icon: const AppIcon(LucideMore.messageCircle, size: 16),
        shortcut: tick(others),
        closes: false,
        ariaLabel: 'Personal & other, ${others ? 'shown' : 'hidden'}',
        onSelect: () => app.setFlag(ListPlugins.othersKey, !others),
        child: row('Personal & other', _plugins.othersCount, others),
      ),
      for (final k in kinds)
        GlacierMenuItem(
          icon: AppIcon(k.section.icon, size: 16),
          shortcut: tick(on(k)),
          closes: false,
          ariaLabel: '${k.section.label}, ${on(k) ? 'shown' : 'hidden'}',
          onSelect: () => app.setFlag('filter_${k.id}', !on(k)),
          child: row(k.section.label, _plugins.countOf(k.id), on(k)),
        ),
      ...heldRows,
    ];
  }

  /// The texts of a tab that are unread: none in a network's own tab, which holds that network's chats alone.
  List<Conversation> _unreadTexts(String? section) =>
      inboxOfTab(section) != null || section == circlesTab ? const [] : _of(section).where((c) => c.unread && !(section == null && MergedChats.instance.foldsText(c))).toList();

  /// Marks every unread conversation of a tab as read, texts and chats alike: from the button at the title row's
  /// end, or a tab's own menu.
  Future<void> _markAllRead(String? section) async {
    final unread = _unreadTexts(section);
    // A space's chat is one of the list's chats here: counted and read with them.
    final spaces = _unreadSpaces(section);
    final chats = [..._unreadChats(section), ...spaces];
    // Read by this button: each stays where it is (lib/ui/chat/list_order.dart).
    for (final row in [...unread, ...chats]) {
      _readHere(row);
    }
    final receipts = Future.wait([
      for (final c in chats.whereType<InboxChat>()) _markChatRead(Inbox.instance.named(c.network), c, report: false),
    ]);
    for (final v in spaces) {
      Voice.instance.markRead(v);
    }
    if (unread.isEmpty && chats.isEmpty) {
      toast(context, 'Nothing is unread in ${inboxOfTab(section)?.name ?? _plugins.tabName(section)}');
      return;
    }
    // Shown at once: the dots go as the button is let go, not as the phone gets round to each.
    final ids = {for (final c in unread) c.id};
    if (ids.isNotEmpty) _feed.patchAll(ids, (c) => c.copyWith(unread: false));
    var failed = 0;
    for (final c in unread) {
      try {
        await Sms.instance.markRead(c.id);
      } catch (_) {
        failed++;
      }
    }
    if (unread.isNotEmpty && mounted) _load();
    failed += (await receipts).where((read) => !read).length;
    if (!mounted) return;
    final count = unread.isEmpty ? '${chats.length}' : _count(unread.length + chats.length);
    toast(
      context,
      failed == 0 ? '$count marked as read' : '${unread.length + chats.length - failed} marked as read. $failed could not be marked.',
      tone: failed == 0 ? GlacierToastTone.neutral : GlacierToastTone.danger,
    );
  }

  /// Every unread chat of Signal's, Telegram's and the rest that [section] holds, whether or not it is drawn yet: it
  /// once took only the rows the list had drawn, which left out a chat older than the oldest text
  /// read so far, one a filter hid, and every chat where the tab was a network's own. Messages is all of them.
  /// The spaces with unread messages that [section] holds: the main list's.
  List<VoiceChannel> _unreadSpaces(String? section) =>
      section != null || widget.archived ? const [] : [for (final v in Voice.instance.channels) if (v.hangout && v.circle == null && !Voice.instance.archived(v) && Voice.instance.unreadIn(v) > 0) v];

  /// The other networks' chats with unread messages that [section] holds; the archived ones on the Archived page.
  List<InboxChat> _unreadChats(String? section) {
    ConversationsScreen.unreadChatWalks++;
    // One person's linked chats count once in Messages and the Archive, as their one row (lib/inbox/merged_chats.dart).
    final merged = MergedChats.instance;
    if (widget.archived) return [for (final n in [...Inbox.instance.ready, merged]) for (final c in identical(n, merged) ? _linkedHere : n.archivedChats) if (c.unread > 0 && !merged.folds(c)) c];
    if (section == circlesTab) return const [];
    final net = inboxOfTab(section);
    if (net != null) return net.state == InboxState.ready ? [for (final c in net.shownChats) if (c.unread > 0) c] : const [];
    return [
      for (final n in [...Inbox.instance.ready, if (section == null) merged, if (section == null) ...ClaudeNetwork.visible])
        for (final c in identical(n, merged) ? _linkedHere : n.shownChats)
          // Use the same eligibility as the main list and its filters.
          if (c.unread > 0 &&
              !workspaceOnly(c) &&
              !(section == null && merged.folds(c)) &&
              switch (section) {
                null => true,
                CodesPlugin.section => inboxCode(c) != null || _plugins.sectionOfChat('${c.network}:${c.id}')?.id == section,
                _ => _plugins.showsChat('${c.network}:${c.id}', section, searching: false),
              })
            c,
    ];
  }

  /// A tab's menu: a press with the
  /// other button on it, or a long press where there is no other button.
  void _tabMenu(String? section) {
    if (section == circlesTab) return;
    final network = inboxOfTab(section);
    if (network != null) {
      final unread = _unreadChats(section).length;
      showChoices(context, title: '${network.name} · ${unread == 0 ? 'nothing unread' : '$unread unread'}', choices: [
        Choice('Mark all as read', Lucide.checkCheck, () => _markAllRead(section)),
      ]);
      return;
    }
    final all = _of(section);
    final unread = all.where((c) => c.unread).length + _unreadChats(section).length + _unreadSpaces(section).length;
    final name = _plugins.tabName(section);
    // The plugin a tab is from, so a puzzling new tab leads back to it: its page in Settings › Plugins, its settings,
    // Report and Remove (Plugins since 2026-12-04).
    final from = section == null ? null : _plugins.registry.sections(AppStore(AppState.of(context))).where((s) => s.id == section).firstOrNull?.plugin;
    showChoices(context, title: '$name · ${unread == 0 ? 'nothing unread' : '$unread unread'}', choices: [
      Choice('Mark all as read', Lucide.checkCheck, () => _markAllRead(section)),
      // Every conversation of the tab chosen at once, for the bar at the top to archive or delete.
      if (all.isNotEmpty)
        Choice('Select all', Lucide.listChecks, () {
          setState(() {
            _section = section;
            _selected
              ..clear()
              ..addAll(all.map((c) => c.id));
          });
        }),
      if (from != null && _shell != null) Choice('About ${from.name}', pluginIcon, () => _shell?.plugins(plugin: from.id)),
    ]);
  }

  /// Opens a conversation: in the frame's pane, or as a page over the list, which is read again on coming back.
  Future<void> _open(Conversation c) async {
    _readHere(c);
    Snoozed.instance.opened(Snoozed.text(c.id));
    final shell = _shell;
    if (shell != null) {
      shell.openThread(c.id, c.people);
      return;
    }
    await push<void>(context, (_) => conversationPage(thread: c.id, people: c.people));
    // Back from it: its row as it stands now, and the newest ones.
    _countArchived();
    _feed.changed(c.id);
  }

  Future<void> _compose() async {
    final shell = _shell;
    if (shell != null) return shell.compose();
    await push<void>(context, (_) => const ComposeScreen());
    _load();
  }

  void _toggle(Conversation c) => setState(() => _selected.contains(c.id) ? _selected.remove(c.id) : _selected.add(c.id));

  void _selectionMenu(Conversation c) {
    if (!_selecting) return _menu(c);
    final n = _count(_selected.length);
    showChoices(context, choices: [
      if (!_selected.contains(c.id))
        Choice('Add to selection', Lucide.circleCheck, () => setState(() => _selected.add(c.id)))
      else ...[
        Choice(widget.archived ? 'Unarchive $n' : 'Archive $n',
            widget.archived ? Lucide.archiveRestore : Lucide.archive, _archiveSelected),
        Choice('Clear selection', Lucide.x, () => setState(_selected.clear)),
        if (Sms.can('deleteThreads')) Choice('Delete $n', Lucide.trash2, _confirmDeleteSelected, danger: true),
      ],
    ]);
  }

  void _backgroundMenu(List<Conversation> shown) {
    final section = _section;
    final name = inboxOfTab(section)?.name ?? _plugins.tabName(section);
    showChoices(context, title: name, choices: [
      Choice('New chat', Lucide.messageSquarePlus, _compose),
      Choice('New group', Lucide.users, () {
        const page = NewGroupScreen(key: ValueKey('new-group'));
        if (_shell != null) return _shell!.show(page, showing: 'new');
        push<void>(context, (_) => page);
      }),
      if (!widget.archived && unreadShown > 0 && _query.isEmpty)
        Choice('Mark all as read in $name', Lucide.checkCheck, () => _markAllRead(section)),
      if (shown.isNotEmpty) Choice('Select all', Lucide.listChecks, () => setState(() {
        _selected..clear()..addAll(shown.map((c) => c.id));
      })),
      if (_selecting) Choice('Clear selection', Lucide.x, () => setState(_selected.clear)),
    ]);
  }

  /// A long press on a conversation: its menu.
  void _menu(Conversation c) {
    showChoices(context, title: c.title, choices: [
      // Plugins: where a tap on the row is a section's own (a code's tap copies it), opening it is offered here.
      if (_section != null && _plugins.look(context, c, section: _section)?.$1.tap != null) Choice('Open conversation', Lucide.messageSquare, () => _open(c)),
      Choice('Select', Lucide.circleCheck, () => _toggle(c)),
      ?ChatSearch.text(context, c, () => _open(c)),
      Choice('Chat settings', Lucide.settings, () async {
        await push<void>(context, (_) => ChatSettingsScreen(thread: c.id, people: c.people));
        if (mounted) _feed.changed(c.id);
      }),
      if (c.unread)
        Choice('Mark as read', Lucide.checkCheck, () async {
          _readHere(c);
          // Shown at once, and read again where the phone would not have it.
          _feed.patch(c.id, (x) => x.copyWith(unread: false));
          try {
            await Sms.instance.markRead(c.id);
          } catch (_) {
            _feed.refresh(c.id);
          }
        }),
      // Plugins: their own lines for this conversation ("Not spam").
      if (!widget.archived) ..._plugins.menu(context, c),
      Choice(c.pinned ? 'Unpin' : 'Pin to top', c.pinned ? Lucide.pinOff : Lucide.pin, () => _pin(c)),
      // Snooze (GMFB-36): out of Messages until a time, then back at the top.
      if (!widget.archived) _snoozeChoice(Snoozed.text(c.id), c.title),
      Choice(c.muted ? 'Unmute' : 'Mute notifications', c.muted ? Lucide.bell : GhostIcons.bellOff, () => _mute(c)),
      Choice(c.archived ? 'Unarchive' : 'Archive', c.archived ? Lucide.archiveRestore : Lucide.archive, () => _archive(c)),
      // A conversation with one person linked to their chats elsewhere (lib/ui/chat/merged_chat_ui.dart).
      if (c.people.length == 1 && !c.group) combineChoice(context, ChatLinks.text(c.people.first.address), c.title),
      // On a computer, blocking and deleting are offered when the phone it is paired with does them for one.
      if (!c.group && c.people.isNotEmpty && Sms.can('setBlocked'))
        blockChoice(context, BlockTarget.number(c.people.first.address, c.title, thread: c.id), blocked: c.blocked, done: _load),
      if (Sms.can('deleteThreads')) Choice('Delete conversation', Lucide.trash2, () => _confirmDelete(c), danger: true),
    ]);
  }

  /// What the list holds of one conversation is changed at once, before Android has answered: the row moves as the
  /// finger lets go, not when the read that follows comes back.
  void _patch(int id, Conversation Function(Conversation) change) => _feed.patch(id, change);

  /// Mutes [c]'s notifications, or lets them sound again: from its menu, or the command palette.
  Future<void> _mute(Conversation c) async {
    try {
      await Sms.instance.threadFlag('muted', c.id, !c.muted);
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t ${c.muted ? 'unmute' : 'mute'}: $e', tone: GlacierToastTone.danger);
      return;
    }
    if (!mounted) return;
    await _load();
    if (mounted) toast(context, c.muted ? 'Notifications on' : 'Muted. Messages still arrive, quietly.');
  }

  /// Archives [c], or takes it back out: from its menu, or by dragging its row to the left.
  Future<void> _archive(Conversation c) => _changeArchive([c.id], !c.archived);

  /// One write per thread, including for Undo. Keep refused rows selected and
  /// only offer to reverse moves that actually reached the phone.
  Future<void> _changeArchive(List<int> ids, bool to, {bool selection = false, bool undo = false}) async {
    final moved = <int>[];
    Object? failure;
    if (ids.length == 1 && mounted) _patch(ids.single, (x) => x.copyWith(archived: to));
    for (final id in ids) {
      try {
        await Sms.instance.archive(id, to);
        moved.add(id);
      } catch (e) {
        failure ??= e;
        if (ids.length == 1 && mounted) _patch(id, (x) => x.copyWith(archived: !to));
      }
    }
    if (!mounted) return;
    if (selection) setState(() => _selected.removeAll(moved));
    await _load();
    if (!mounted || (undo && failure == null)) return;
    final action = undo || moved.isEmpty ? null : GlacierToastAction(label: 'Undo', onPress: () => _changeArchive(moved, !to, undo: true));
    if (failure != null) {
      final failed = selection || ids.length > 1 ? ' ${_count(ids.length - moved.length)}' : '';
      toast(context, 'Couldn\'t ${to ? 'archive' : 'unarchive'}$failed: $failure', tone: GlacierToastTone.danger, action: action);
      return;
    }
    final message = selection
        ? '${_count(moved.length)} ${to ? 'archived' : 'moved back to Messages'}'
        : (to ? 'Archived' : 'Moved back to Messages');
    toast(context, message, action: action);
  }

  @override
  void previewPin(int thread, bool pinned) => _patch(thread, (x) => x.copyWith(pinned: pinned));

  /// Pins [c] to the top, or lets it go: from its menu, or by dragging its row to the right.
  Future<void> _pin(Conversation c) async {
    previewPin(c.id, !c.pinned);
    try {
      await Sms.instance.threadFlag('pinned', c.id, !c.pinned);
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t ${c.pinned ? 'unpin' : 'pin'}: $e', tone: GlacierToastTone.danger);
    }
    _load();
  }

  /// Asks before deleting [c], unless it was [slid] and "Don't ask again" was chosen once (deleteAskOff).
  void _confirmDelete(Conversation c, {bool slid = false}) {
    // A swipe can ask for this where the menu would not offer it: a computer paired with a phone that is behind.
    if (!Sms.can('deleteThreads')) {
      toast(context, 'Update Uplink on your phone to delete from here.');
      return;
    }
    Future<void> delete() async {
      try {
        await Sms.instance.deleteThread(c.id);
        // Gone from the list at once, where it used to stay until every conversation had been read again.
        _feed.remove([c.id]);
        if (mounted) toast(context, 'Conversation deleted');
      } catch (e) {
        if (mounted) toast(context, 'Couldn\'t delete: ${e is PlatformException ? (e.message ?? e.code) : e}', tone: GlacierToastTone.danger);
      }
      _load();
    }

    final app = AppState.of(context);
    if (slid && deleteAskOff(app)) {
      delete();
      return;
    }
    showChoices(context, title: 'Delete every message with ${c.title}? This can\'t be undone.', choices: [
      Choice('Delete', Lucide.trash2, delete, danger: true),
      if (slid) dontAskAgainChoice(app, delete),
    ]);
  }

  // --- several at once ------------------------------------------------------------------------------------------------

  String _count(int n) => '$n ${n == 1 ? 'conversation' : 'conversations'}';

  /// Asked first, with how many: a deleted conversation is gone from the phone, for every app.
  void _confirmDeleteSelected() {
    final ids = _selected.toList();
    showChoices(
      context,
      title: 'Delete ${_count(ids.length)}? Every message in ${ids.length == 1 ? 'it' : 'them'} is deleted from this phone, for every app. This can\'t be undone.',
      choices: [
        Choice('Delete ${_count(ids.length)}', Lucide.trash2, () async {
          try {
            await Sms.instance.deleteThreads(ids);
            if (mounted) {
              setState(_selected.clear);
              _feed.remove(ids);
            }
            await _load();
            if (mounted) toast(context, '${_count(ids.length)} deleted');
          } catch (e) {
            if (mounted) toast(context, 'Couldn\'t delete: $e', tone: GlacierToastTone.danger);
          }
        }, danger: true),
      ],
    );
  }

  /// Archives the selected conversations (or, on the Archived page, moves them back), with an Undo in the toast.
  Future<void> _archiveSelected() => _changeArchive(_selected.toList(), !widget.archived, selection: true);

  void _settings([String? section]) async {
    final shell = _shell;
    if (shell != null) return shell.settings(section);
    await push<void>(context, (_) => section == null ? const SettingsScreen() : SettingsSectionScreen(section));
    _look();
    _load();
  }

  /// What usage events call the list as it stands (lib/analytics): `home` for Messages, and each tab by a name of
  /// the app's own. A network's id is the app's; a section's is said only where its label is one of the app's words.
  String get _usagePage {
    if (widget.archived) return 'home/archived';
    final tab = _section;
    if (tab == null) return 'home';
    if (tab == circlesTab) return 'home/circles';
    if (tab == ListPlugins.hiddenView) return 'home/hidden';
    if (tab.startsWith('*inbox-')) return 'home/${Analytics.slug(tab.substring(7))}';
    final own = Analytics.instance.named('home', _plugins.tabName(tab), bare: false);
    return own.isEmpty ? 'home/section' : own;
  }

  @override
  Widget build(BuildContext context) {
    _building = true;
    try {
      final page = UsageScreen(
        _usagePage,
        // Keep a stable accessibility boundary when a menu closes at the
        // same time as the list and the controls above it change.
        child: Semantics(container: true, child: _listPage(context)),
      );
      // What the networks, the assistants and the spaces say now is what is drawn ([_heard], [_assisting], [_spoken]).
      _heard.drawn();
      _assisting.drawn();
      _spoken.drawn();
      return page;
    } finally {
      _tabChats = null;
      _linked = null;
      _building = false;
    }
  }

  Widget _listPage(BuildContext context) {
    final t = context.tokens;
    final app = AppState.of(context);
    // What a tab holds is worked out again for each build (the filters may have changed), once ([_of]).
    _ofMemo.clear();
    // Plugins: given the person's choices, then asked which section each conversation is in. A section that has
    // emptied gives way to the main list.
    if (!widget.archived) {
      _plugins.bind(app);
      // The filter: which kinds of text Messages shows, as the person chose or as each kind starts.
      _plugins.shown = (k) => ListPlugins.kindShown(app, k);
      _plugins.othersShown = () => ListPlugins.othersShownFor(app);
    }
    final networkSpam = <String, bool>{};
    final sorted = _plugins.sort(widget.archived ? null : _all,
        chats: widget.archived ? const [] : _chatFacts(networkSpam), networkSpam: networkSpam);
    _drawnBesides = _besides;
    final network = widget.archived ? null : inboxOfTab(_section);
    final inbox = network != null && (t.graphite ? _hasNetworkTab(network) : network.state == InboxState.ready) ? network : null;
    // Under the rail there is no Circles tab: what was on it is the rail's, and its invites are atop Messages.
    final railed = _railed = AppShell.railOf(context);
    final graphite = railed && t.graphite;
    if (!sorted.has(_section) && !(_section == ListPlugins.hiddenView && _plugins.hiddenCount > 0) && !(_section == circlesTab && !widget.archived && !railed) && inbox == null) _section = null;
    if (!widget.archived && ConversationsScreen.shownTab.value != _section) {
      final now = _section;
      WidgetsBinding.instance.addPostFrameCallback((_) => ConversationsScreen.shownTab.value = now);
    }
    final shown = _shown;
    // Another tab, or a search begun or ended: the rows held where they were are let go, each to its own place.
    final view = '$_section\u001f${_query.trim().isEmpty}';
    if (view != _view) {
      _view = view;
      _hold.settle();
    }
    _drawn = const [];
    // What the list holds: conversations, the voice channels in their tab, or a network's chats in its.
    final List<Object> rows = inbox != null
        // A network's own tab leaves out what the filters hide from Messages, as Messages does; a search finds it.
        ? filterInbox<InboxChat>([
            for (final c in inbox.state == InboxState.ready ? (_tabChats = inbox.chats) : const <InboxChat>[])
              // Held by the Human check (lib/inbox/human_check.dart, GMFB-23): on its page, from the filter's menu, not here.
              if (!inbox.heldIds.contains(c.id) &&
                  !_plugins.hidesChat('${c.network}:${c.id}', searching: _query.isNotEmpty))
                c,
          ], _query.toLowerCase(), (c) => foundBy(c.title.toLowerCase(), about: c.snippet.toLowerCase()))
        : _section == circlesTab
            // Circles offered and not yet joined at the top (lib/ui/circles/circle_invite_card.dart), then each circle.
            ? _circlesTabRows()
            : [
                // Circle invites waiting, at the top of Messages where the rail has taken the Circles tab's place.
                if (railed && _section == null && _query.isEmpty && !widget.archived && !_selecting) ...circleInviteRows(context, Circles.instance.invites),
                ..._grouped(t, _snoozing(_drawn = _mixed(shown))),
              ];
    // How many are archived: the backend's own count (Sms.archivedCount), which knows before every conversation has been
    // read and is the only one to count a friend's chat where the list leaves the archived out (a computer with no
    // phone, an iPhone, the web), or the list's own where it is more (one archived here a moment ago). The spaces put
    // away are in the archive too, and counted with the rest: beside the rail its row is the way to them.
    final listedArchived = (_all ?? const <Conversation>[]).where((c) => c.archived).length;
    final archivedCount = widget.archived
        ? 0
        : (_archived > listedArchived ? _archived : listedArchived) +
            Inbox.instance.ready.fold<int>(0, (n, net) => n + net.archivedChats.length) +
            Voice.instance.channels.where((v) => v.hangout && v.circle == null && Voice.instance.archived(v)).length;
    // Older conversations still arriving: said at the foot of the list, and in place of "Nothing found".
    final texts = _section != circlesTab && inbox == null;
    final more = texts && _more && !widget.archived;
    // Another network still starting (signed in, its chats not listed yet: Telegram takes seconds as the app opens):
    // its chats are coming, and the list says so with a few rows in bones at its foot, as it does for older texts.
    // They used to arrive into a list that looked complete.
    bool starting(InboxNetwork n) => !n.soon && n.state == InboxState.signingIn && n.step == InboxStep.none;
    final netsComing = !widget.archived && _query.isEmpty && !_selecting && (inbox != null ? starting(inbox) : (_section == null && Inbox.instance.networks.any(starting)));
    final coming = more || netsComing;
    final gutter = t.space(4);
    // Texts from people who use RCS may still be going to the app this one replaced: said until it is dismissed.
    final notice = !widget.archived && _query.isEmpty && !_selecting && _section == null && _arriving.rcsLikely && !_beside && app.flag('rcs_notice');
    // An account with neither its recovery words backed up nor a password (lib/ui/account/secure_reminder.dart): reminded
    // here when it is due.
    final wordsDue = !widget.archived && _query.isEmpty && !_selecting && _section == null && secureReminderDue(app);
    // The conversations another device handed over were cut short (Friends.historyKind's `e: 2`): said once, here.
    final partDue = !widget.archived && _query.isEmpty && !_selecting && _section == null && app.flag('history_partial', fallback: false);
    // The conversation open in the pane, and whether that is beside the list: its row is marked for it there.
    final open = AppShell.threadOf(context);
    // Noted for when it gives way (_back): one opened into an empty pane closes nothing, so nothing else says it.
    if (open != null) _openWas = open;
    final beside = AppShell.wideOf(context) ? open : null;
    // A Signal or Telegram chat open beside the list is marked as a conversation of texts is.
    final besideChat = AppShell.wideOf(context) ? AppShell.showingOf(context) : null;
    final framed = _shell != null;
    // Dial-Up: the list is a window called Chat List (the era's own name for it is another company's mark), its rows flat in a white well (lib/ui/dialup/), still newest
    // first (the design's critique: "ship v1 as a pure re-skin of the recency list ... and add groups later").
    final dialup = isBevelChrome(t);
    // The cards' shape, as ConversationRow and PluginRow draw it: the actions show inside it. Dial-Up's rows are
    // flat across the well, so its actions are too.
    final card = dialup ? (inset: EdgeInsets.zero, radius: 0.0) : (inset: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.lenOf('0.1875rem')), radius: t.lenOf('1rem'));

    // The Messages ring's number (GMFB-17): what is unread in Messages itself, whichever tab is open here.
    final inMessages = widget.archived || _all == null ? null : _unreadTexts(null).length + _unreadChats(null).length + _unreadSpaces(null).length;
    // While Messages is the tab shown that is this tab's count too: every network's chats are walked once for it.
    final unreadHere = _section == null && inMessages != null ? inMessages : unreadShown;
    if (inMessages != null) {
      final shell = _shell;
      if (shell != null && shell.messagesUnread.value != inMessages) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) shell.messagesUnread.value = inMessages;
        });
      }
    }
    // Mark all read, Share feedback and the tabs' toggle scroll away with the list, the search staying: the list's
    // first row. Dial-Up's list is a well sunk into the window, so there they stay over it.
    final lead = widget.archived || _selecting || dialup || graphite
        ? null
        : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _quickRows(t, unreadHere),
            ?_tabsRow(t),
          ]);

    Widget body;
    // Whether the list still stands in bones: what it holds comes up through them.
    var waiting = false;
    // The way to the archive, a row at the foot of Messages: alone (a test of this screen), and in the frame beside the
    // rail, which has no Archive ring. Under the pills the
    // way is their Archive ring, with its number and its menu. Under an empty list too: archiving the last conversation
    // must not lose the way back to it.
    final archivedTail = (!framed || railed) && !widget.archived && archivedCount > 0 && _query.isEmpty && !_selecting && _section == null;
    Widget archivedRow() {
      final shell = _shell;
      TextStyle said(bool pressed) => pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color(pressed ? 'app-ink-4' : 'app-ink-3'));
      return UsageName(
        'Archived',
        child: GlacierPressable(
          key: const ValueKey('archived-row'),
          // In the frame the archive opens in the list's place, as the Archive ring opens it; alone, over the list.
          onPressed: shell != null
              ? () => shell.go('archive')
              : () async {
                  await push<void>(context, (_) => const ConversationsScreen(archived: true));
                  _load();
                },
          // The Archive ring's own menu, which the rail no longer has: everything in the archive read, or chosen.
          onLongPress: shell == null
              ? null
              : () => showChoices(context, title: 'Archived', choices: [
                    Choice('Mark all as read', Lucide.checkCheck, () => unawaited(shell.markArchiveRead())),
                    Choice('Select all', Lucide.listChecks, () => shell.go('archive', selectAll: true)),
                  ]),
          builder: (context, state) => insetRow(t, state, vertical: graphite ? 12 : t.space(4),
            child: Row(mainAxisAlignment: graphite ? MainAxisAlignment.start : MainAxisAlignment.center, children: [
              AppIcon(Lucide.archive, size: 16, color: t.color(state.pressed ? 'app-ink-4' : 'app-ink-3')),
              SizedBox(width: t.space(2)),
              // The word cut short where a language's is long, never how many, nor the red count after it (review,
              // 2026-12-04).
              Flexible(
                child: Text('Archived'.t, key: const ValueKey('archived-row-label'), maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: said(state.pressed)),
              ),
              Text(' ($archivedCount)', key: const ValueKey('archived-row-count'), maxLines: 1, softWrap: false, style: said(state.pressed)),
              // How many of them are unread, in the red count the Archive ring wore (GMFB-14, GMFB-17): beside the
              // rail this row is the one place it is seen, so the Mac's dock does not count them there
              // (AppShellState.dockCount).
              if (shell != null)
                ValueListenableBuilder<int>(
                  valueListenable: shell.archivedUnread,
                  builder: (context, _, _) {
                    final n = shell.archiveUnread;
                    if (n <= 0) return const SizedBox.shrink();
                    return Padding(
                      padding: EdgeInsetsDirectional.only(start: t.space(2)),
                      child: Container(
                        key: const ValueKey('archived-row-unread'),
                        constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: t.danger, borderRadius: BorderRadius.circular(10)),
                        child: Text(n > 99 ? '99+' : '$n', style: t.textAt(12, weight: 'bold', height: 1.15, color: const Color(0xFFFFFFFF))),
                      ),
                    );
                  },
                ),
            ]),
          ),
        ),
      );
    }

    // Keep the notices we already know about above the first row during the phone read.
    void secure(WidgetBuilder page) {
      secureReminderLater(app);
      push(context, page).then((_) {
        if (mounted) setState(() {});
      });
    }
    final headers = <Widget>[
      ?lead,
      if (notice) _RcsNotice(app: _arriving.app, onFix: () => _settings('android'), onDismiss: () => app.setFlag('rcs_notice', false)),
      if (wordsDue)
        _SecureNotice(
          onWords: () => secure((_) => const ShowWordsScreen()),
          onPassword: () => secure((_) => const ChangePasswordScreen()),
          onLater: () => secureReminderLater(app),
        ),
    ];

    // The Circles and network tabs don't depend on the phone's SMS read.
    if (rows.isEmpty && _section == circlesTab && Circles.instance.loadingList) {
      waiting = true;
      body = _withLead(lead, EdgeInsets.zero, [const SkeletonCards(label: 'Loading circles…', most: 8, shrink: true)]);
    } else if (texts && _error == null && (_all == null || (rows.isEmpty && _section == null && netsComing))) {
      // The list in bones while it is read (lib/ui/chat/skeleton.dart), where an arc turned in the middle of an empty page.
      const bones = SkeletonCards(label: 'Loading your conversations…');
      waiting = true;
      body = Padding(
        padding: RefreshableList.gutter(context),
        child: headers.isEmpty
            ? bones
            : CustomScrollView(
                slivers: [
                  for (final header in headers) SliverToBoxAdapter(child: header),
                  const SliverFillRemaining(child: bones),
                ],
              ),
      );
    } else if (texts && _error != null && rows.isEmpty) {
      body = _withLead(lead, EdgeInsets.fromLTRB(gutter, t.space(10), gutter, 0), [
        SettingsEmpty(
          icon: AppIcon(Lucide.circleAlert, size: 28, color: t.danger),
          title: 'Couldn\'t read your messages',
          body: Text('Android didn\'t hand them over: $_error\nNothing has been deleted. They are still in Android\'s store.'),
          action: SettingsEmptyAction('Try again', _load),
        ),
      ]);
    } else if (rows.isEmpty && inbox != null && netsComing) {
      // The network's own tab while it starts: its chats in bones, not "Not signed in".
      waiting = true;
      body = _withLead(lead, EdgeInsets.zero, [SkeletonCards(label: 'Loading ${inbox.name} chats…', most: 8, shrink: true)]);
    } else if (rows.isEmpty && inbox != null) {
      body = _withLead(lead, EdgeInsets.fromLTRB(gutter, t.space(10), gutter, 0), [inboxEmpty(context, inbox)]);
    } else if (rows.isEmpty && _section == circlesTab) {
      body = _withLead(lead, EdgeInsets.fromLTRB(gutter, t.space(10), gutter, 0), [
        SettingsEmpty(
          icon: AppIcon(Lucide.circleDot, size: 28, color: t.color('app-ink-3')),
          title: 'No circles yet',
          body: const Tr('A circle keeps a few people and their spaces together: for chat and voice, for texting, or for files.'),
          action: SettingsEmptyAction('New circle', () => _shell != null ? _shell!.show(const NewCircleScreen(key: ValueKey('new-circle')), showing: 'new') : push(context, (_) => const NewCircleScreen())),
        ),
      ]);
    } else if (rows.isEmpty && _section == CodesPlugin.section && _query.isEmpty) {
      // Its tab is there before any code is, so it says what will be here.
      body = _withLead(lead, EdgeInsets.fromLTRB(gutter, t.space(10), gutter, 0), [
        SettingsEmpty(
          icon: AppIcon(Lucide.keyRound, size: 28, color: t.color('app-ink-3')),
          title: 'No codes yet',
          body: const Tr('Sign-in codes sent to you wait here, the newest first. A tap copies one.'),
        ),
      ]);
    } else if (rows.isEmpty) {
      final rcs = _query.isEmpty && !widget.archived && _arriving.rcsLikely;
      body = _withLead(lead, EdgeInsets.fromLTRB(gutter, t.space(10), gutter, 0), [
        SettingsEmpty(
          // The app's own mark, as it is on the home screen, where a drawn outline of a ghost stood.
          icon: const GhostLogo(),
          title: _query.isNotEmpty ? (more ? 'Nothing found yet' : 'Nothing found') : (widget.archived ? 'Nothing archived' : 'No conversations yet'),
          body: Text(_query.isNotEmpty
              ? (more ? 'Older conversations are still being read. Nothing so far matches "$_query".' : 'No name, number or message matches "$_query".')
              : widget.archived
                  ? 'Conversations you archive wait here.'
                  : rcs
                      ? 'There are no texts in Android\'s store. Chats that were RCS in ${_arriving.app} stay in that app, where no other app can read them: they are not deleted.'
                      // Texts passed by (lib/app/first_start.dart): the list is friends' chats alone until they are turned on.
                      : Sms.textsOff && !Sms.remote && !Sms.standalone
                          ? 'Your texts are off, so chats with friends on Uplink show here. Turn texts on to see your texts too.'
                          // Beside the rail New is its plus, under the circles, and below the list
                          // is the Archived row, not the pill.
                          : railed
                          ? 'Start one with New, the plus under the circles in the rail.'
                          : framed
                          ? 'Start one with New chat, the first button below.'
                          : 'Start one with the new message button at the top.'),
          action: rcs
              ? SettingsEmptyAction('What to do', () => _settings('android'))
              : _query.isEmpty && !widget.archived && Sms.textsOff && !Sms.remote && !Sms.standalone
                  ? SettingsEmptyAction('Turn on texts', () => _settings('texts'))
                  : null,
        ),
        if (archivedTail && !graphite) Padding(padding: EdgeInsets.only(top: t.space(4)), child: archivedRow()),
      ]);
    } else {
      final extras = headers.length;
      final tail = archivedTail && !graphite;
      // What the filter hides, said at the list's foot with the way to see it: nothing is lost quietly.
      final hiddenNow = !widget.archived && _query.isEmpty && !_selecting && _section == null ? _plugins.hiddenCount : 0;
      final foot = hiddenNow > 0;
      body = RefreshableList(
        filter: _section ?? '',
        firstResult: extras,
        order: [for (final row in rows) _rowId(row)],
        // Pulled down to read it again: put straight too (lib/ui/chat/list_order.dart).
        onRefresh: () {
          _hold.settle();
          return _load();
        },
        itemCount: extras + rows.length + (foot ? 1 : 0) + (tail ? 1 : 0) + (coming ? 1 : 0) + 1,
        rowOf: (i) => i < extras || i >= extras + rows.length ? null : _rowIn(rows[i - extras], inbox),
        itemBuilder: (context, i) {
          if (i < extras) return headers[i];
          final at = i - extras;
          if (at < rows.length && rows[at] is InboxChat) {
            final chat = rows[at] as InboxChat;
            final network = inbox ?? Inbox.instance.named(chat.network);
            if (network == null) return const SizedBox.shrink();
            if (!widget.archived) ChatMapWarmup.instance.inboxInView(network.id, chat.id);
            final code = _section == CodesPlugin.section ? inboxCode(chat) : null;
            final codesHost = code == null ? null : _codesHost;
            final why = _section == SpamPlugin.section ? scamOf(chat) : null;
            final spamHost = why == null ? null : _spamHost;
            final pinned = network.isPinned(chat);
            // Slid as a conversation of texts is: left archives, further deletes (asked first), right
            // pins, each on the network itself where it can.
            return SwipeActions(
              key: ValueKey('swipe-inbox-${chat.network}-${chat.id}'),
              enabled: !_selecting,
              archiveLabel: widget.archived ? 'Unarchive' : 'Archive',
              archiveIcon: widget.archived ? Lucide.archiveRestore : Lucide.archive,
              pinLabel: pinned ? 'Unpin' : 'Pin',
              pinIcon: pinned ? Lucide.pinOff : Lucide.pin,
              onArchive: () => network.archive(chat.id, !widget.archived),
              onDelete: () => confirmInboxDelete(context, network, chat, slid: true),
              onPin: () => network.pin(chat.id, !pinned),
              card: card,
              child: code != null && codesHost != null
                  ? _inboxCodeRow(chat, network, code, codesHost)
                  : why != null && spamHost != null
                  ? _inboxSpamRow(chat, network, why, spamHost)
                  : InboxChatRow(
                      key: ValueKey('inbox-${chat.network}-${chat.id}'),
                      chat: chat,
                      selected: besideChat == 'inbox:${chat.network}:${chat.id}',
                      onPress: () {
                        _readHere(chat);
                        openInboxChat(context, network, chat);
                      },
                      // A mouse can't slide the row as a finger does: its other button has what the slides do, and
                      // the chat's own menu besides. A finger's hold still opens the chat.
                      onMenu: () => showChoices(context, title: chat.title, choices: [
                        Choice('Open', LucideMore.messageCircle, () {
                          _readHere(chat);
                          openInboxChat(context, network, chat);
                        }),
                        ?ChatSearch.inbox(context, network, chat),
                        if (network is MergedChats)
                          for (final m in network.membersOf(chat.id))
                            Choice('Open on ${MergedChats.placeName(m.address)}', Lucide.messageSquare, () => openMember(context, m.address)),
                        if (chat.unread > 0)
                          Choice('Mark as read', Lucide.checkCheck, () {
                            _readHere(chat);
                            _markChatRead(network, chat);
                          }),
                        Choice(pinned ? 'Unpin' : 'Pin', pinned ? Lucide.pinOff : Lucide.pin, () => network.pin(chat.id, !pinned)),
                        Choice(widget.archived ? 'Unarchive' : 'Archive', widget.archived ? Lucide.archiveRestore : Lucide.archive, () => network.archive(chat.id, !widget.archived)),
                        if (chat.group) Choice('Group details', Lucide.users, () => showGroupDrawer(context, network, chat.id)),
                        // One person's chats as one (lib/ui/chat/merged_chat_ui.dart): linked from here, or let go.
                        if (network is MergedChats) Choice('Linked chats…', Lucide.link, () => showMergedMenu(context, chat.id, title: chat.title)),
                        if (linkable(chat)) combineChoice(context, chatAddressOf(network, chat), chat.title),
                        if (!chat.group && !chat.service && network.canBlock) Choice('Block', Lucide.ban, () => showPersonBlock(context, BlockTarget.network(network, chat.id, chat.title)), danger: true),
                        Choice('Delete', Lucide.trash2, () => confirmInboxDelete(context, network, chat),
                            hint: network is MergedChats ? 'All linked chats on every network' : chat.group ? 'Leave and delete on ${network.name}' : 'On ${network.name}', danger: true),
                      ]),
                    ),
            );
          }
          // A circle's invite, or the heading over those put off: drawn already.
          if (at < rows.length && rows[at] is Widget) return rows[at] as Widget;
          if (at < rows.length && rows[at] is Circle) {
            final c = rows[at] as Circle;
            return CircleRow(key: ValueKey('circle-row-${c.seed}'), circle: c);
          }
          if (at < rows.length && rows[at] is VoiceChannel) {
            final v = rows[at] as VoiceChannel;
            final archived = Voice.instance.archived(v);
            if (!archived) ChatMapWarmup.instance.spaceInView(v.room);
            // Slid left as a conversation is: archived, further deleted (asked first). To the right a conversation is
            // pinned, which a space can't be: leaving it is in its menu.
            return SwipeActions(
              key: ValueKey('swipe-space-${v.room}'),
              enabled: !_selecting,
              archiveLabel: archived ? 'Unarchive' : 'Archive',
              archiveIcon: archived ? Lucide.archiveRestore : Lucide.archive,
              onArchive: () => setState(() => Voice.instance.archive(v, !archived)),
              onDelete: () => confirmDeleteHangout(context, v),
              card: card,
              // Selected only while the pane beside the list shows it: a space opened before and left for another chat
              // stays Voice's viewing one, and was drawn as open with that chat beside it.
              child: _spaceRow(v, selected: besideChat == 'voice' && (Voice.instance.viewing ?? Voice.instance.session?.channel)?.seed == v.seed),
            );
          }
          if (at < rows.length) {
            // The one that is open is being read: its row does not say unread, however it came to be opened (a
            // tap here, a notification, another app's "text this number").
            final held = rows[at] as Conversation;
            if (!widget.archived) ChatMapWarmup.instance.textInView(held);
            final c = held.id == open && held.unread ? held.copyWith(unread: false) : held;
            // Plugins: in a section, the row is drawn as the section's plugin describes it (a code large, with Copy).
            final look = _section == null ? null : _plugins.look(this.context, c, section: _section);
            final selected = _selecting ? _selected.contains(c.id) : c.id == beside;
            // Dragged left it archives, further it deletes (asked first), right it pins: lib/ui/chat/swipe_actions.dart.
            return SwipeActions(
              key: ValueKey('swipe-${c.id}'),
              enabled: !_selecting,
              archiveLabel: c.archived ? 'Unarchive' : 'Archive',
              archiveIcon: c.archived ? Lucide.archiveRestore : Lucide.archive,
              pinLabel: c.pinned ? 'Unpin' : 'Pin',
              pinIcon: c.pinned ? Lucide.pinOff : Lucide.pin,
              onArchive: () => _archive(c),
              onDelete: () => _confirmDelete(c, slid: true),
              onPin: () => _pin(c),
              card: card,
              child: look != null
                  ? PluginRow(conversation: c, look: look.$1, host: look.$2, selecting: _selecting, selected: selected, onPress: () => _selecting ? _toggle(c) : _open(c), onSecondary: () => _selectionMenu(c), onLongPress: () => _selecting ? _toggle(c) : _menu(c))
                  : ConversationRow(
                      conversation: c,
                      typing: SidebarTyping.conversation(c),
                      // A group of friends' call, while anyone is in it: its space is its conversation's.
                      live: _groupInCall(c),
                      // Unread texts summed up by the phone's own model, made as the row is first shown.
                      summary: widget.archived ? null : (Summaries.instance..want(c)).of(c),
                      selecting: _selecting,
                      selected: selected,
                      onPress: () => _selecting ? _toggle(c) : _open(c),
                      onSecondary: () => _selectionMenu(c), onLongPress: () => _selecting ? _toggle(c) : _menu(c),
                    ),
            );
          }
          if (foot && at == rows.length) {
            return GlacierPressable(
              onPressed: () => setState(() => _section = ListPlugins.hiddenView),
              semanticLabel: '$hiddenNow hidden by the filter. Show them.',
              builder: (context, state) => insetRow(t, state, vertical: t.space(4),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  AppIcon(LucideMore.funnel, size: 15, color: t.color(state.pressed ? 'app-ink-4' : 'app-ink-3')),
                  SizedBox(width: t.space(2)),
                  Text('$hiddenNow hidden · Show', style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color(state.pressed ? 'app-ink-4' : 'app-ink-3'))),
                ]),
              ),
            );
          }
          if (tail && at == rows.length + (foot ? 1 : 0)) return archivedRow();
          if (coming && at == rows.length + (foot ? 1 : 0) + (tail ? 1 : 0)) {
            // The next few in bones while they are read (lib/ui/chat/skeleton.dart).
            return SkeletonCards(label: more ? 'Loading older conversations…' : 'Loading chats…', most: 3, shrink: true);
          }
          // Clear of the bar at the foot of the phone's screen, and of the frame's pill floating over the list's end.
          // Dial-Up's well already ends above both.
          if (dialup) return SizedBox(height: t.space(1));
          return SizedBox(height: MediaQuery.paddingOf(context).bottom + (framed ? AppShell.pillRoom(context) : t.space(4)));
        },
      );
    }

    // The header's buttons: a plugin's (the cleaner), and Mark all read while anything is unread. With neither, and
    // nothing else there, the page has no bar.
    // A plugin's buttons (the cleaner's Clean up) are rows under the search now (_quickRows), but in Dial-Up's title bar.
    // A history handover can finish while the user is reading the list.
    // Keep the first visible conversation anchored when the notice arrives.
    Widget messages() => MenuTarget(
      open: _section == circlesTab || _all == null ? null : () => _backgroundMenu(shown),
      child: LayoutBuilder(builder: (context, box) => Column(children: [
        Expanded(child: Arrived(waiting: waiting, child: _watched(body))),
        if (partDue)
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: box.maxHeight * 0.45),
            child: SingleChildScrollView(
              padding: EdgeInsets.only(bottom: dialup ? 0 : MediaQuery.paddingOf(context).bottom + (framed ? AppShell.pillRoom(context) : 0)),
              child: HistoryPartNotice(onDismiss: () => app.setFlag('history_partial', false)),
            ),
          ),
      ])),
    );
    final headerButtons = widget.archived || _selecting || !dialup ? const <Widget>[] : _plugins.header(context, ListPlace(section: _section, shown: shown.length, groups: _plugins.groups(_all ?? const [])));
    final scope = graphite ? inbox?.name ?? _plugins.tabName(_section) : 'Messages';
    final page = GhostPage(
      // Mark all read and Share feedback are rows under the search now (_quickRows): the bar holds a plugin's buttons alone.
      noBar: !graphite && !dialup && !widget.archived && !_selecting && framed && headerButtons.isEmpty,
      title: widget.archived ? 'Archived' : (dialup ? 'Chat List' : scope),
      back: widget.archived && !_selecting,
      // A newer version waiting: above the title and the search.
      // Never in the App Store build (lib/store_build.dart), which the App Store updates.
      // Nor on a computer, whose window says it across its top.
      top: widget.archived || StoreBuild.on || UpdateUnder.of(context) ? null : const UpdateCard(),
      // While several are being chosen the bar counts them, and holds what can be done with them. Dial-Up's bar draws
      // its own words, so there the count is the title and the way out its first button.
      subtitle: dialup && _selecting ? '${_selected.length} selected' : null,
      // No "Messages" over the list: the row keeps its buttons. The archive keeps its name, and Dial-Up its title bar's.
      titleWidget: !_selecting
          ? (widget.archived || dialup ? null : graphite
              ? Text(scope.t, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textAt(t.lenOf('1.25rem'), weight: 'bold', tracking: -0.65, color: t.color('app-ink')))
              : const SizedBox.shrink())
          : Row(children: [
              if (!widget.archived) const SizedBox(width: 0) else SizedBox(width: t.space(3)),
              IconTap(icon: Lucide.x, label: 'Stop selecting', onPressed: () => setState(_selected.clear)),
              SizedBox(width: t.space(1)),
              Expanded(child: RollText('${_selected.length} selected', value: _selected.length, style: pageText(t, t.fontSize('lg'), weight: 'semibold', color: t.color('app-ink')))),
            ]),
      actions: [
        if (_selecting) ...[
          for (final (i, tool) in [
            if (dialup) IconTap(icon: Lucide.x, label: 'Stop selecting', onPressed: () => setState(_selected.clear)),
            IconTap(icon: Lucide.checkCheck, label: 'Select all', onPressed: () => setState(() => _selected.addAll(shown.map((c) => c.id)))),
            IconTap(icon: widget.archived ? Lucide.archiveRestore : Lucide.archive, label: widget.archived ? 'Unarchive' : 'Archive', onPressed: _archiveSelected),
            if (Sms.can('deleteThreads')) IconTap(icon: Lucide.trash2, label: 'Delete', color: t.danger, onPressed: _confirmDeleteSelected),
          ].indexed)
            // One after the other, from the count they act on.
            Unfold(key: ValueKey('select-tool-$i'), from: Alignment.centerLeft, axis: Axis.horizontal, room: false, onInsert: true, rise: 6.0 * (i + 1), child: tool),
        ] else if (!widget.archived) ...[
          // Plugins: their buttons for the list's header, in the frame and out of it.
          ...headerButtons,
          if (graphite) ...[
            IconTap(icon: Lucide.ellipsis, label: 'More options', size: 18, box: 34, color: t.color('app-ink-2'), onPressed: () => _messageActions(unreadHere)),
            IconTap(icon: Lucide.squarePen, label: 'New message', size: 20, box: 34, color: t.color('app-ink-2'), onPressed: _compose),
          ],
          // Shown alone, with no frame and so no pill: the two it would hold.
          // The same plain plus as the pill's, that says New.
          if (!framed) IconTap(icon: Lucide.plus, label: 'New', onPressed: _compose),
          if (!framed) IconTap(icon: Lucide.settings, label: 'Settings', onPressed: _settings),
        ],
      ],
      body: Stack(
        children: [
          if (dialup) Positioned.fill(child: ColoredBox(color: DialupColors.of(t).chrome)),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // As wide as the cards under it, edge to edge with them.
              Padding(
                padding: graphite ? const EdgeInsets.fromLTRB(12, 0, 12, 10) : EdgeInsetsDirectional.fromSTEB(t.space(2), dialup ? t.space(2) : 0, t.space(2), t.space(2)),
                child: _dashboardAccess(Builder(builder: (context) {
                  if (graphite && !widget.archived && _shell != null) {
                    final shortcut = t.touchLayout ? null : Keys.instance.of(KeyCommand.quickSwitch)?.label;
                    return GlacierPressable(
                      key: const ValueKey('messages-open-palette'),
                      semanticLabel: 'Search messages'.t,
                      onPressed: _shell!.quickSwitch,
                      builder: (context, state) => GlacierFocusRing(
                        visible: state.focused,
                        radius: 10,
                        child: Container(
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 11),
                          decoration: BoxDecoration(
                            color: t.color('app-paper-2'),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: t.controlRule),
                          ),
                          child: Row(children: [
                            AppIcon(Lucide.search, size: 16, color: t.color('app-ink-3')).onActivation(context, ControlEffect.search, state.focused || state.pressed),
                            const SizedBox(width: 9),
                            Expanded(child: Text('Search messages'.t, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, 13, color: t.color('app-ink-3')))),
                            if (shortcut != null) Text(shortcut, style: pageText(t, 11, color: t.color('app-ink-3'))),
                          ]),
                        ),
                      ),
                    );
                  }
                  final field = GlacierSearchField(
                    // Where the Search command puts the cursor (lib/app/keys.dart): the conversations' own, not the archive's.
                    focusNode: widget.archived ? null : Keys.searchFocus,
                    placeholder: widget.archived ? 'Search archived' : 'Search messages',
                    size: graphite ? GlacierFieldSize.sm : GlacierFieldSize.md,
                    onValueChange: (v) {
                      // That the list was searched, once for each search begun: never what was typed.
                      if (_query.trim().isEmpty && v.trim().isNotEmpty) Analytics.instance.capture(UsageEvent.searched, {'where': widget.archived ? 'archived' : 'conversations'});
                      setState(() => _query = v);
                    },
                  );
                  final search = dialup ? DialupWell(child: field) : field;
                  // On the Mac it is in the window's title strip instead (lib/desktop/ui/desk_title_bar.dart).
                  // No Stardust in the App Store build (lib/store_build.dart): the search alone.
                  if (graphite || widget.archived || MacChrome.stripEnabled || StoreBuild.on) return search;
                  // Share feedback is a row under the search now (_quickRows).
                  // Share feedback beside the search, at the top of the list on a phone and beside a pane, there
                  // whether or not the page has a bar over it.
                  return Row(children: [
                    Expanded(child: search),
                    // Souls, with their flame, beside Share feedback (lib/ui/people/souls.dart).
                    Padding(padding: EdgeInsetsDirectional.only(start: t.space(2)), child: const SoulsChip()),
                  ]);
                })),
              ),
              // Mark all read and Share feedback, as a list of rows with their marks under the search, as Discord lists
              // its places.
              // In the list's first row (lead above), but in Dial-Up's window, where they stay.
              if (dialup && !widget.archived && !_selecting) _quickRows(t, unreadHere),
              // What the frame keeps under the search: on a computer, how the phone is connected.
              const _FrameStatus(),
              // The tabs: "Messages" and each section that has conversations in it, as one toggle, and beside them
              // the button that marks the tab shown as read (_tabsRow).
              if (graphite && !widget.archived && _devPluginOn())
                QuickRow(key: const ValueKey('dev-plugins-on'), icon: Lucide.flaskConical, label: 'A plugin in development is on · Settings › Developer', onPress: () => _shell?.settings('developer', 'Plugins in development')),
              if ((dialup || graphite) && !widget.archived && !_selecting) ?_tabsRow(t),
              // The search is this page's header too.
              const HeaderEnd(),
              // A read of Android's store that is taking a moment: a thin bar, where the list already shows.
              SizedBox(
                height: 3,
                child: _slow && _all != null ? const GlacierProgressBar(indeterminate: true, ariaLabel: 'Loading your conversations') : null,
              ),
              // Plugins: what they put between the search field and the list.
              if (!widget.archived)
                ..._plugins.above(
                  context,
                  ListPlace(section: _section, shown: shown.length, counts: _plugins.counts, unread: _plugins.unreadSections, show: (section) => setState(() => _section = section)),
                ),
              // Requests paid to reach this account (GMFB-161): here, above the conversations, not in Contacts.
              if (!widget.archived && !_selecting) const PaidRequests(),
              Expanded(
                child: !dialup
                    ? messages()
                    // The rows in a white well sunk into the window, which ends above the taskbar (or the screen's
                    // foot where there is none).
                    : Padding(
                        padding: EdgeInsetsDirectional.fromSTEB(t.space(1), 0, t.space(1), t.space(1) + (framed ? AppShell.pillRoom(context) + MediaQuery.paddingOf(context).bottom : MediaQuery.paddingOf(context).bottom)),
                        child: Sunken(child: messages()),
                      ),
              ),
              if (graphite && archivedTail)
                SafeArea(top: false, child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 9),
                  decoration: BoxDecoration(border: Border(top: BorderSide(color: t.color('app-rule')))),
                  child: archivedRow(),
                )),
            ],
          ),
        ],
      ),
    );
    // Android's back leaves choosing before it leaves the page.
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selecting) setState(_selected.clear);
      },
      child: page,
    );
  }
}

/// A network's chats as the list drew them ([_ConversationsScreenState._inboxNow]): equal to another while every
/// row they give is drawn the same and stands in the same place. The chats are copied, since some networks hand back
/// the one list they keep and change it in place.
@visibleForTesting
class ChatsSeen {
  ChatsSeen(List<InboxChat> chats, {bool apart = false})
      : chats = List.of(chats, growable: false),
        apart = apart ? [for (final c in chats) workspaceOnly(c)] : null;
  final List<InboxChat> chats;

  /// Which of them are a workspace's own, out of Messages ([workspaceOnly]), for a network that has workspaces: a
  /// workspace hidden or no longer synced changes that, and nothing of the chat.
  final List<bool>? apart;

  @override
  bool operator ==(Object other) {
    if (other is! ChatsSeen || other.chats.length != chats.length || (other.apart == null) != (apart == null)) return false;
    for (var i = 0; i < chats.length; i++) {
      if (apart != null && apart![i] != other.apart![i]) return false;
      final a = chats[i], b = other.chats[i];
      if (identical(a, b)) continue;
      if (a.network != b.network ||
          a.id != b.id ||
          a.title != b.title ||
          a.snippet != b.snippet ||
          a.unread != b.unread ||
          a.date != b.date ||
          a.avatar != b.avatar ||
          a.lastFromMe != b.lastFromMe ||
          a.group != b.group ||
          a.pinned != b.pinned ||
          a.muted != b.muted ||
          a.service != b.service ||
          a.stranger != b.stranger ||
          a.cold != b.cold ||
          a.flag != b.flag) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => chats.length;
}

/// A list that refreshes when pulled past its top. Its rows are built as they come into view, so a phone with
/// thousands of conversations opens as fast as one with ten.
///
/// **A row keeps what it has on the screen as others pass it** ([rowOf]). A row was its place: a message that took a
/// chat to the top made every row down to where it had stood anew, each unread mark among them popped in again as if
/// its own chat had just been written in, and a row held half way by a finger let go (the sixth performance audit,
/// list34). One whose own news moved it is made anew where it goes, as it always was: its mark pops there, and one slid
/// to its pin stands at rest.
class RefreshableList extends StatefulWidget {
  const RefreshableList({super.key, required this.itemCount, required this.itemBuilder, required this.onRefresh, this.filter, this.firstResult = 0, this.order, this.rowOf});

  /// Leave the same space for the scrollbar before and after the first read.
  static EdgeInsetsGeometry gutter(BuildContext context) => context.tokens.graphite ? const EdgeInsetsDirectional.only(end: 7) : EdgeInsets.zero;
  final String? filter;
  final int firstResult;

  /// The results' ids in the order they stand: a row whose place changes glides to it (lib/ui/motion/settle.dart).
  final List<Object>? order;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final Future<void> Function() onRefresh;

  /// The row at a place: its name in the list, and what of its own moves it there, compared with `==`. Null for a place
  /// that is no row's (a heading, the foot), and past either end.
  final ({String key, Object? news})? Function(int i)? rowOf;

  @override
  State<RefreshableList> createState() => _RefreshableListState();
}

class _RefreshableListState extends State<RefreshableList> {
  bool _armed = false;

  /// The rows as last built: where each stood, and its news then.
  Map<String, ({int at, Object? news})> _stood = const {};

  /// The first and the last place there is a row for on the screen or just off it, as the list was last laid out.
  (int, int) _here = (0, -1);

  /// While another section is first drawn: the places that had a row as it was chosen. Those come in one after another;
  /// a place that comes into view later is in already.
  (int, int)? _entering;

  @override
  void didUpdateWidget(RefreshableList old) {
    super.didUpdateWidget(old);
    if (widget.filter == old.filter || old.filter == null) return;
    _entering = (math.max(_here.$1, old.firstResult), _here.$2);
    WidgetsBinding.instance.addPostFrameCallback((_) => _entering = null);
  }

  /// Where each row that was on the screen goes ([SliverChildBuilderDelegate.findChildIndexCallback]), of those that
  /// [stood] there: null for one to be made anew (its own news moved it, or it is out of sight now), and for every one
  /// as another section comes in.
  ChildIndexGetter _placesOf(Map<String, ({int at, Object? news})> stood) {
    final rowOf = widget.rowOf!;
    late final places = {
      // Only where there are rows now: one taken further would have every row between built too.
      for (var i = _here.$2; i >= _here.$1; i--)
        if (rowOf(i) case final row?) row.key: (at: i, news: row.news),
    };
    return (key) {
      if (_entering != null || key is! ValueKey<String>) return null;
      final was = stood[key.value];
      if (was == null) return null;
      if (rowOf(was.at)?.key == key.value) return was.at;
      final now = places[key.value];
      return now == null || now.news != was.news ? null : now.at;
    };
  }

  @override
  Widget build(BuildContext context) {
    final rowOf = widget.rowOf, stood = _stood, now = _stood = <String, ({int at, Object? news})>{};
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n is OverscrollNotification && n.overscroll < 0 && n.metrics.pixels <= 0) _armed = true;
        if (n is ScrollUpdateNotification && n.metrics.pixels < -60) _armed = true;
        if (n is ScrollEndNotification && _armed) {
          _armed = false;
          widget.onRefresh();
        }
        return false;
      },
      child: TravelScope(
        child: GlideScope(
          group: widget.filter,
          order: widget.order ?? const [],
          child: ListView.custom(
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: RefreshableList.gutter(context),
            semanticChildCount: widget.itemCount,
            childrenDelegate: _Rows(
              (context, i) {
                final row = widget.itemBuilder(context, i);
                if (widget.filter == null || i < widget.firstResult) return row;
                final own = rowOf?.call(i), entering = _entering;
                final at = i - widget.firstResult, order = widget.order;
                return MotionCue(
                  // One name, one row, were a chat ever in the list twice.
                  key: own != null && (now[own.key] ??= (at: i, news: own.news)).at == i ? ValueKey(own.key) : null,
                  value: widget.filter,
                  onInsert: entering != null && i >= entering.$1 && i <= entering.$2,
                  delay: at.clamp(0, 6) * 22,
                  ms: 180,
                  child: order == null ? row : GlideRow(id: at < order.length ? order[at] : ('after', at - order.length), child: row),
                );
              },
              childCount: widget.itemCount,
              findChildIndexCallback: rowOf == null ? null : _placesOf(stood),
              laidOut: (first, last) => _here = (first, last),
            ),
          ),
        ),
      ),
    );
  }
}

/// The rows of a [RefreshableList], which says after each layout which of them there are.
class _Rows extends SliverChildBuilderDelegate {
  const _Rows(super.builder, {super.childCount, super.findChildIndexCallback, required this.laidOut});
  final void Function(int first, int last) laidOut;

  @override
  void didFinishLayout(int firstIndex, int lastIndex) => laidOut(firstIndex, lastIndex);
}

/// Over the list until it is dismissed, where the app this one replaced keeps RCS chats: why some people's texts may
/// not be arriving, and the way to what to do about it (Settings › Android).
/// The other device handed over only the newest conversations. Keep this
/// below the list until dismissed, including during the initial read.
class HistoryPartNotice extends StatelessWidget {
  const HistoryPartNotice({super.key, required this.onDismiss});
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      key: const ValueKey('history-part-notice'),
      padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(1), t.space(4), t.space(2)),
      child: Container(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(3), t.space(1), t.space(3)),
        decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(t.radius('lg')), border: Border.all(color: t.color('app-rule'))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: AppIcon(Lucide.history, size: 18, color: t.color('app-ink-2'))),
          SizedBox(width: t.space(3)),
          Expanded(child: Text('Your newest conversations came from your other device. Older conversations stay on your other device.', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.4))),
          IconTap(icon: Lucide.x, label: 'Dismiss', size: 16, box: t.lenOf('2.25rem'), onPressed: onDismiss),
        ]),
      ),
    );
  }
}

/// What the frame keeps under the search ([AppShell.statusOf]), if anything: asked for here and not by the list, so that
/// it comes and goes by itself, whatever else the list is drawn for.
class _FrameStatus extends StatelessWidget {
  const _FrameStatus();

  @override
  Widget build(BuildContext context) {
    final status = AppShell.statusOf(context);
    if (status == null) return const SizedBox.shrink();
    final t = context.tokens;
    return Padding(padding: EdgeInsetsDirectional.fromSTEB(t.space(4), 0, t.space(4), t.space(2)), child: status);
  }
}

/// The recovery words, put off at sign-up, still to be written down (GMFB-3): the way to them, or put away.
/// The reminder to back up the account (lib/ui/account/secure_reminder.dart): its recovery words, or a password, or Later.
class _SecureNotice extends StatefulWidget {
  const _SecureNotice({required this.onWords, required this.onPassword, required this.onLater});
  final VoidCallback onWords;
  final VoidCallback onPassword;
  final VoidCallback onLater;

  @override
  State<_SecureNotice> createState() => _SecureNoticeState();
}

class _SecureNoticeState extends State<_SecureNotice> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) {
        Analytics.instance.capture(UsageEvent.backupReminder, {'action': 'shown'});
      }
    });
  }

  VoidCallback _action(String action, VoidCallback callback) => () {
    Analytics.instance.capture(UsageEvent.backupReminder, {'action': action});
    callback();
  };

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget link(String words, VoidCallback onPress, {bool quiet = false}) => GlacierPressable(
          onPressed: onPress,
          semanticLabel: words,
          builder: (context, state) => Text(words, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color(state.pressed || quiet ? 'app-ink-3' : 'app-ink')).copyWith(decoration: TextDecoration.underline)),
        );
    return Padding(
      key: const ValueKey('secure-notice'),
      padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(1), t.space(4), t.space(2)),
      child: Container(
        padding: EdgeInsets.all(t.space(3)),
        decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(t.radius('lg')), border: Border.all(color: t.color('app-rule'))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: AppIcon(Lucide.keyRound, size: 18, color: t.color('app-ink-2'))),
          SizedBox(width: t.space(3)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text('Back up your account'.t, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink'))),
              SizedBox(height: t.lenOf('0.15rem')),
              Text('If you lose this device, your recovery words or a password bring your account back.'.t, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.4)),
              SizedBox(height: t.space(2)),
              Wrap(spacing: t.space(4), runSpacing: t.space(2), children: [
                link('Back up your recovery words'.t, _action('words', widget.onWords)),
                link('Set a password'.t, _action('password', widget.onPassword)),
                link('Later'.t, _action('later', widget.onLater), quiet: true),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _RcsNotice extends StatelessWidget {
  const _RcsNotice({required this.app, required this.onFix, required this.onDismiss});
  final String app;
  final VoidCallback onFix;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(1), t.space(4), t.space(2)),
      child: Container(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(3), t.space(1), t.space(3)),
        decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(t.radius('lg')), border: Border.all(color: t.color('app-rule'))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: AppIcon(Lucide.triangleAlert, size: 18, color: t.warn)),
          SizedBox(width: t.space(3)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text('Texts from some people not arriving?', style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink'))),
              SizedBox(height: t.lenOf('0.15rem')),
              Text('If RCS chats were on in $app, people who use RCS are still sending you chats there, not texts. Your old RCS chats are kept there too.', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.4)),
              SizedBox(height: t.space(2)),
              GlacierPressable(
                onPressed: onFix,
                semanticLabel: 'What to do',
                builder: (context, state) => Text('What to do', style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color(state.pressed ? 'app-ink-3' : 'app-ink')).copyWith(decoration: TextDecoration.underline)),
              ),
            ]),
          ),
          IconTap(icon: Lucide.x, label: 'Dismiss', size: 16, box: t.lenOf('2.25rem'), onPressed: onDismiss),
        ]),
      ),
    );
  }
}

/// One conversation in the list: its face, its name, its last words and when. The Mac's list (lib/desktop) draws its
/// rows with it too.
/// What Notes' row says to a screen reader for its preview (which says nothing itself): the note's first words with
/// their Markdown marks off, a heading's hashes, a list's bullets and boxes, a quote's bar, emphasis.
String notePreviewWords(String note, {int most = 200}) {
  // Line by line, and no further than the words it says: a row reads this at every key typed in the note.
  String? words;
  for (var from = 0; from < note.length && (words?.length ?? 0) <= most;) {
    final end = note.indexOf('\n', from);
    final line = note.substring(from, end < 0 ? note.length : end);
    from += line.length + 1;
    assert(() {
      notePreviewRead += line.length;
      return true;
    }());
    final w = line.replaceFirst(_noteLead, '').trim();
    if (w.isEmpty || w.startsWith('```') || _noteRule.hasMatch(w)) continue;
    final plain = MessageFormat.plain(w);
    words = (words == null ? plain : '$words $plain').replaceAll(_noteSpaces, ' ');
  }
  if (words == null) return '';
  return words.length <= most ? words : '${words.substring(0, most).trimRight()}…';
}

final _noteLead = RegExp(r'^\s*(#{1,6}\s+|[-*+]\s+(\[[ xX]\]\s+)?|\d+[.)]\s+|>\s*)+');
final _noteRule = RegExp(r'^[-|: ]+$');
final _noteSpaces = RegExp(r'\s+');

/// How many characters of notes [notePreviewWords] has read: for a test to count, in debug builds alone.
@visibleForTesting
int notePreviewRead = 0;

/// As much of [note] as Notes' row draws, of which [ConversationRow.notePeekLines] lines show: its first forty lines
/// (front matter is never longer), and on from there to the first at which whatever stands above it is over: a blank
/// one, a heading, an item of a list. So nothing below the cut has a say in how what is above it is drawn. The whole
/// note where there is no such line by the sixty-fifth, and where a block that runs on over blank lines is in the way:
/// a code block still open there, and any formula on lines of its own, HTML, or code block in a quote or a list.
///
/// The whole of a note was parsed and laid out here at every key typed on the page beside the list (the sixth
/// performance audit, list22): a key typed below the cut now leaves the row the words it has drawn.
String notePreviewHead(String note) {
  const least = 40, most = 64;
  // The marks the code block at this line was opened with.
  String? fence;
  for (var from = 0, n = 0; n <= most; n++) {
    final end = note.indexOf('\n', from);
    final line = note.substring(from, end < 0 ? note.length : end);
    // Another way to end a line, which the note's drawing knows and this does not.
    if (line.contains('\r')) return note;
    if (fence != null) {
      if (_noteFenceEnd.firstMatch(line)?[1]?.startsWith(fence) ?? false) fence = null;
    } else if (n >= least && _noteBreak.hasMatch(line)) {
      return note.substring(0, from - 1);
    } else if (_noteFence.firstMatch(line) case final open?) {
      fence = open[1];
    } else if (_noteRunsOn.hasMatch(line)) {
      return note;
    }
    if (end < 0) return note;
    from = end + 1;
  }
  return note;
}

final _noteBreak = RegExp(r'^[ \t]*$|^ {0,3}(#{1,6}( |$)|[-+*][ \t]+[^\s|:-])');
final _noteFence = RegExp(r'^(`{3,}(?=[^`]*$)|~{3,})');
final _noteFenceEnd = RegExp(r'^ {0,3}(`{3,}|~{3,})[ \t]*$');
final _noteRunsOn = RegExp(r'^[\s>*+\-\d.)]*(<|```|~~~)|^\s*\$\$\s*$');

/// What a conversation's row says of its newest message, from its [snippet]: a reaction in words, a card without the
/// line that is the app's, the marks of formatting gone, all on one line.
///
/// A row worked this out at every build and at every move of the pointer onto it or off it (three patterns matched,
/// a look for links, a dozen strings made and dropped: the sixth performance audit, convlist8). The words are kept
/// for the snippets last asked about, by the whole snippet. Nothing in them follows the language or the reading
/// direction: [ownWords] is the row's own to add.
String previewWords(String snippet) {
  // A long one is worked out each time, as before, so nothing large is held.
  if (snippet.length > 500) return _previewOf(snippet);
  final had = _previews[snippet];
  if (had != null) return had;
  if (_previews.length >= 512) _previews.clear();
  return _previews[snippet] = _previewOf(snippet);
}

String _previewOf(String snippet) =>
    (reactionSnippet(snippet) ?? MessageFormat.plain(FileCard.preview(walletPreview(SoulsCard.preview(snippet))))).replaceAll('\n', ' ');

final Map<String, String> _previews = {};

class ConversationRow extends StatelessWidget {
  const ConversationRow({super.key, required this.conversation, required this.onPress, required this.onLongPress, this.onSecondary, this.selecting = false, this.selected = false, this.summary, this.badge, this.nameBadge, this.unreadCount, this.live, this.face, this.timed = true, this.mentioned = false, this.notes, this.typing, this.loadingPreview = false});
  final Conversation conversation;
  final Widget? typing;
  final bool loadingPreview;

  /// The note Notes to self opens on, for its row's preview: [NotesDoc.instance] where the note is kept here
  /// ([NotesDoc.ready]) and null is given; a test hands its own.
  final NotesDoc? notes;

  /// Notes' row draws the note itself, a few lines of it as Markdown, as Ghost.md's note card does (its NotePeek:
  /// MarkdownView in uplink_notes). Null for any other row, and for Notes while the note isn't kept here
  /// (a computer that follows its phone), which still shows its last words.
  NotesDoc? get _note {
    final c = conversation;
    if (c.people.length != 1 || !isNotes(c.people.first.address)) return null;
    return notes ?? (NotesDoc.ready ? NotesDoc.instance : null);
  }

  /// Texts to this number go sealed (Uplink's own encryption), as those to most numbers don't. What is written to a
  /// username or a group of friends always is, and has no mark for it.
  bool get _sealedTexts => conversation.encrypted && conversation.groupId == null && !conversation.people.any((p) => p.address.startsWith('@'));

  /// How many of the note's lines its preview may be tall: Ghost.md's dense card's (its own default is 6.2).
  static const double notePeekLines = 4.2;

  /// Its face at a size, in place of the people's: a circle's own (the Circles tab draws its circles as conversations,
  /// so they get the same card, line, time and unread dot, Dial-Up's transcript line among them).
  final Widget Function(double size)? face;

  /// The time is shown at its end; off where there is none to show (a circle nobody has written in yet).
  final bool timed;

  /// How many are in its call now, where it has one (a space, a group of friends): said in green in the time's place.
  final int? live;

  /// How many are unread, where that is known (a chat on Telegram or Signal): Dial-Up's row says it after the name,
  /// "Maya (3)". A conversation of texts knows only that some are, and says "(new)".
  final int? unreadCount;

  /// Something unread in it mentions the person (a space's, a circle's): an "@" on its mark.
  final bool mentioned;

  /// A mark on the face's corner: the network a chat from Telegram or Bluesky is on (lib/ui/inbox/inbox_ui.dart).
  final Widget? badge;

  /// The outgoing service beside a linked contact's name.
  final Widget? nameBadge;

  /// What its unread texts come to, in a line, by the phone's own model (lib/ai/summaries.dart): shown in place of the
  /// last words, marked as a summary.
  final String? summary;
  final VoidCallback? onPress;
  final VoidCallback? onLongPress;

  /// A mouse's other button, where it is not the long press: a network's chat, which a finger slides and does not
  /// hold, has a menu for a mouse alone (2026-11-29).
  final VoidCallback? onSecondary;

  /// Several conversations are being chosen: the face gives way to a tick, and a tap chooses.
  final bool selecting;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = conversation;
    final unread = c.unread;
    if (isBevelChrome(t)) return _dialup(context, t);
    final face = t.lenOf(t.graphite ? '2.1875rem' : '3rem');
    return MenuTarget(open: onSecondary ?? onLongPress, child: GestureDetector(
      onLongPress: onLongPress,
      // A press with the other button, as a computer's lists have it, where a phone has a long press.
      child: GlacierPressable(
        onPressed: onPress,
        semanticLabel: selecting ? '${c.title}, ${selected ? 'selected' : 'not selected'}' : null,
        // Each conversation is a card, and the one chosen (the one open on a computer, the ones ticked on a phone)
        // wears a line round it in the page's ink, white on the dark page. The line's room is always kept, so choosing
        // one moves nothing.
        //
        // Uplink's own look rules its rows instead (`--app-rows: rule`, ink.css; Matt, 2026-12-03, choosing the
        // Graphite look): flat on the list's tone, the chosen row a solid fill, one under
        // the pointer a fainter fill. That fill is a card with soft corners, a hair in from the list's sides, and no
        // line between the rows; a row is
        // as tall as it was, its words where they were.
        builder: (context, state) {
          final ruled = t.raw('app-rows')?.trim() == 'rule';
          final fill = selected && (t.graphite || t.raw('app-selection-mark') != null) ? t.selection : !ruled
              ? t.color(state.pressed ? 'app-paper-3' : 'app-paper-2')
              : (selected || state.pressed ? t.color('app-paper-2') : null);
          final inset = t.lenOf(t.graphite ? '0.5625rem' : '0.375rem');
          // The open chat's ground is the list's one mark, and travels to the next chat opened (lib/ui/motion/).
          // Ticked rows are many, and each keeps its own.
          final marked = ruled && !selecting;
          final row = Container(
            foregroundDecoration: ruled ? t.rowMark(selected, lookCorner(t, '0.75rem')) : null,
            decoration: ruled
                ? BoxDecoration(color: marked && selected ? null : fill)
                : BoxDecoration(
                    color: fill,
                    // Its corners under the look's radius scale (square in Dial-Up), and in a look that rules its
                    // shapes (Sharp) a line round the card where Uplink keeps the room for one clear.
                    borderRadius: BorderRadius.circular(lookCorner(t, '1rem')),
                    border: Border.all(color: selected ? t.color('app-ink') : (lookRim(t) == null ? const Color(0x00000000) : t.color('glacier-border-subtle')), width: 2),
                  ),
            padding: t.graphite ? const EdgeInsetsDirectional.fromSTEB(10, 9, 10, 9) : ruled ? EdgeInsetsDirectional.fromSTEB(t.space(4) - inset, t.space(3) - 1, t.space(4) - inset, t.space(3) - 1) : EdgeInsets.symmetric(horizontal: t.space(3) - 2, vertical: t.space(3) - 2),
            child: Row(
              children: [
                if (selecting)
                  PickMark(
                    on: selected, side: face, ground: t.chosen, edge: t.color('app-ink-4'), line: 2,
                    // In whichever of black and white reads on it: Graphite's picked ground is nearly white.
                    tick: PickTick(on: selected, size: 22, width: 2.6, color: inkOn(t.chosen), child: AppIcon(Lucide.check, size: 22, strokeWidth: 2.6, wash: false, color: inkOn(t.chosen))),
                  )
                else
                  MotionCue(
                    key: ValueKey(c.id),
                    value: selected,
                    enabled: selected,
                    cue: Cue.pulse,
                    child: this.face?.call(face) ?? Avatar(people: c.people, size: face, badge: badge, badgeRing: fill, inSidebar: true),
                  ),
                SizedBox(width: t.graphite ? 11 : t.space(3)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                          child: Row(children: [
                            Flexible(child: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.graphite ? t.lenOf('0.875rem') : t.fontSize('md'), weight: unread ? 'bold' : 'semibold', color: t.color('app-ink')))),
                            ?nameBadge,
                            ?typing,
                            if (_sealedTexts) ...[
                              SizedBox(width: t.space(1)),
                              Semantics(label: 'Encrypted', child: AppIcon(Lucide.lock, size: 12, strokeWidth: 2.4, wash: false, color: t.color('app-ink-3'))),
                            ],
                          ]),
                        ),
                        if (c.pinned) ...[SizedBox(width: t.space(1)), AppIcon(Lucide.pin, size: 13, color: t.color('app-ink-3'))],
                        if (c.muted) ...[SizedBox(width: t.space(1)), AppIcon(GhostIcons.bellOff, size: 13, color: t.color('app-ink-3'))],
                        if (c.blocked) ...[SizedBox(width: t.space(1)), AppIcon(Lucide.ban, size: 13, color: t.danger)],
                        SizedBox(width: t.space(2)),
                        if ((live ?? 0) > 0)
                          Semantics(
                            label: '$live in voice',
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              Container(width: 7, height: 7, decoration: BoxDecoration(shape: BoxShape.circle, color: t.online)),
                              SizedBox(width: t.space(1)),
                              AppIcon(LucideMore.headphones, size: 12, strokeWidth: 2.4, wash: false, color: t.online),
                              SizedBox(width: 3),
                              Text('$live', style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.online)),
                            ]),
                          )
                        else if (timed)
                          Text(listWhen(c.date), style: t.graphite ? t.textAt(t.lenOf('0.6875rem'), color: t.color('app-ink-3')) : pageText(t, t.fontSize('xs'), weight: unread ? 'semibold' : 'regular', color: t.color(unread ? 'app-ink' : 'app-ink-3'))),
                      ]),
                      SizedBox(height: t.lenOf('0.15rem')),
                      if (_note case final note?)
                        // The note as it stands, drawn again as it changes; its last words until it has any. The
                        // preview takes no taps, so a press anywhere on the row still opens Notes.
                        ListenableBuilder(
                          listenable: note,
                          builder: (context, _) => note.text.trim().isEmpty
                              ? _words(context, t, c, unread)
                              : Padding(
                                  padding: EdgeInsets.only(top: t.lenOf('0.15rem')),
                                  child: Semantics(
                                    label: notePreviewWords(note.text),
                                    child: MarkdownView(key: const ValueKey('notes-peek'), markdown: notePreviewHead(note.text), lines: notePeekLines),
                                  ),
                                ),
                        )
                      else
                        _words(context, t, c, unread),
                    ],
                  ),
                ),
              ],
            ),
          );
          return Padding(
            padding: ruled ? EdgeInsets.symmetric(horizontal: inset, vertical: 1) : EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.lenOf('0.1875rem')),
            child: ruled
                ? TravelMark(
                    on: marked && selected,
                    color: fill ?? t.selection,
                    radius: lookCorner(t, '0.75rem'),
                    child: ClipRRect(borderRadius: BorderRadius.circular(lookCorner(t, '0.75rem')), child: row),
                  )
                : row,
          );
        },
      ),
    ));
  }

  /// The row's last words under its name: a draft, a summary, or what was said last, and the unread mark.
  Widget _words(BuildContext context, Tokens t, Conversation c, bool unread) => Row(children: [
      if (c.error) ...[AppIcon(Lucide.circleAlert, size: 14, color: t.danger), SizedBox(width: t.space(1))],
      Expanded(
        child: loadingPreview
            ? BonedText(boneWords(22, c.id), label: null, style: pageText(t, t.graphite ? t.lenOf('0.78125rem') : t.fontSize('sm'), height: 1.35))
            : Text.rich(
          c.draft != null && c.draft!.trim().isNotEmpty
              ? TextSpan(children: [
                  TextSpan(text: 'Draft: ', style: TextStyle(color: t.danger, fontWeight: t.weight('medium'))),
                  TextSpan(text: c.draft!.replaceAll('\n', ' ')),
                ])
              : summary != null && !c.error
                  // A summary, as Apple marks one: the model's mark, then its line.
                  ? TextSpan(children: [
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(
                          padding: EdgeInsetsDirectional.only(end: t.space(1)),
                          child: Semantics(label: 'Summary', child: AppIcon(Lucide.brain, size: 13, strokeWidth: 2.2, wash: false, color: t.color('app-ink-2'))),
                        ),
                      ),
                      TextSpan(text: summary),
                    ])
                  : TextSpan(text: c.error ? 'Not sent' : ownWords(previewWords(c.snippet))),
          maxLines: t.graphite ? 1 : 2,
          overflow: TextOverflow.ellipsis,
          style: pageText(t, t.graphite ? t.lenOf('0.78125rem') : t.fontSize('sm'), weight: unread ? (t.graphite ? 'semibold' : 'medium') : 'regular', color: t.color(unread ? 'app-ink' : t.graphite ? 'app-ink-3' : 'app-ink-2'), height: 1.35),
        ),
      ),
      _unreadMark(context, t, c, unread),
    ]);

  // Only the visible badge is delayed. Marking a whole section read still
  // updates the data and the accessibility label straight away.
  Widget _unreadMark(BuildContext context, Tokens t, Conversation c, bool unread) {
    final motion = UiMotion.of(context);
    final index = context.findAncestorWidgetOfExactType<IndexedSemantics>()?.index ?? 0;
    final delay = (index % 8) * 24;
    return AnimatedSwitcher(
      key: ValueKey((c.id, c.title)),
      duration: motion.time(150),
      reverseDuration: motion.time(150 + delay),
      switchOutCurve: Interval(0, 150 / (150 + delay), curve: Curves.easeOutCubic),
      transitionBuilder: (child, a) {
        // A mark leaves by the place its row has now, not by the one it had as the mark came.
        if (a case CurvedAnimation(parent: final AnimationController clock) when a.status != AnimationStatus.reverse) {
          clock.reverseDuration = motion.time(150 + delay);
          a.reverseCurve = Interval(0, 150 / (150 + delay), curve: Curves.easeOutCubic);
        }
        return FadeTransition(
          opacity: a,
          child: SizeTransition(axis: Axis.horizontal, sizeFactor: a, child: ScaleTransition(scale: a, child: child)),
        );
      },
      layoutBuilder: (current, previous) => Stack(alignment: AlignmentDirectional.centerEnd, children: [
        for (final old in previous) ExcludeSemantics(child: old),
        ?current,
      ]),
      child: unread ? Padding(
        padding: EdgeInsetsDirectional.only(start: t.space(2)),
        child: UnreadBadge(count: unreadCount, mentioned: mentioned, color: t.graphite ? t.unreadBlue : t.unread, compact: t.graphite),
      ) : null,
    );
  }

  /// Dial-Up's row, as a buddy list had them: flat across the well with a line under it, a small square face in a
  /// sunken frame, the name (bold with how many are unread after it, "Maya (3)", where a dot was), the time at the
  /// end, and the last words on one line under the name. The one chosen is the era's navy with white words; a press
  /// shows the well's grey. The network's mark, too small for the corner of so small a face, follows the name.
  Widget _dialup(BuildContext context, Tokens t) {
    final c = conversation;
    final unread = c.unread;
    final d = DialupColors.of(t);
    return MenuTarget(open: onSecondary ?? onLongPress, child: GestureDetector(
      onLongPress: onLongPress,
      child: GlacierPressable(
        onPressed: onPress,
        semanticLabel: selecting ? '${c.title}, ${selected ? 'selected' : 'not selected'}' : null,
        builder: (context, state) {
          final ink = selected ? d.onHighlight : d.ink;
          final soft = selected ? d.onHighlight : d.inkSoft;
          final count = unread ? (unreadCount != null && unreadCount! > 0 ? ' (${mentioned ? '@' : ''}$unreadCount)' : (mentioned ? ' (@)' : ' (new)')) : '';
          final words = c.draft != null && c.draft!.trim().isNotEmpty
              ? TextSpan(children: [
                  TextSpan(text: 'Draft: ', style: TextStyle(color: selected ? d.onHighlight : t.danger)),
                  TextSpan(text: c.draft!.replaceAll('\n', ' ')),
                ])
              : summary != null && !c.error
                  // A summary, marked as the design has it: a soft italic line after a » .
                  ? TextSpan(text: '» $summary', style: const TextStyle(fontStyle: FontStyle.italic))
                  : c.error
                      ? TextSpan(text: 'Not sent', style: TextStyle(color: selected ? d.onHighlight : t.danger))
                      : TextSpan(text: previewWords(c.snippet));
          return DecoratedBox(
            decoration: BoxDecoration(
              color: selected ? d.highlight : (state.pressed ? t.color('app-paper-3') : const Color(0x00000000)),
              border: Border(bottom: BorderSide(color: t.color('app-rule'), width: 1)),
            ),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(8, 6, 8, 6),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: selecting ? Padding(padding: const EdgeInsets.all(2), child: DialupCheck(checked: selected)) : (face?.call(24) ?? Avatar(people: c.people, size: 24, inSidebar: true)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(
                        child: Row(children: [
                          Flexible(
                            child: Text.rich(
                              TextSpan(children: [TextSpan(text: c.title), if (count.isNotEmpty) TextSpan(text: count)]),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: pageText(t, 16, weight: unread ? 'bold' : 'regular', color: ink),
                            ),
                          ),
                          ?nameBadge,
                          ?typing,
                          if (badge != null) ...[const SizedBox(width: 4), SizedBox.square(dimension: 14, child: FittedBox(child: badge))],
                          if (_sealedTexts) ...[const SizedBox(width: 4), Semantics(label: 'Encrypted', child: AppIcon(Lucide.lock, size: 12, strokeWidth: 2.4, wash: false, color: soft))],
                        ]),
                      ),
                      if (c.pinned) ...[const SizedBox(width: 4), AppIcon(Lucide.pin, size: 13, color: soft)],
                      if (c.muted) ...[const SizedBox(width: 4), AppIcon(GhostIcons.bellOff, size: 13, color: soft)],
                      if (c.blocked) ...[const SizedBox(width: 4), AppIcon(Lucide.ban, size: 13, color: selected ? d.onHighlight : t.danger)],
                      if ((live ?? 0) > 0) ...[
                        const SizedBox(width: 6),
                        AppIcon(LucideMore.headphones, size: 12, strokeWidth: 2.4, wash: false, color: selected ? d.onHighlight : t.online),
                        const SizedBox(width: 2),
                        Text('$live', style: pageText(t, 12, weight: 'bold', color: selected ? d.onHighlight : t.online)),
                      ] else if (timed) ...[
                        const SizedBox(width: 6),
                        Text(listWhen(c.date), style: pageText(t, 12, color: soft)),
                      ],
                    ]),
                    // Its emoji in square pixels where the look draws them so (lib/art/pixel_emoji.dart).
                    if (loadingPreview)
                      BonedText(boneWords(22, c.id), label: null, style: pageText(t, 15, height: 1.3))
                    else Text.rich(
                      pixelEmojiOn(t) ? TextSpan(children: pixelEmojiSpans([words], pageText(t, 15, color: soft, height: 1.3))) : words,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: pageText(t, 15, color: soft, height: 1.3),
                    ),
                  ]),
                ),
              ]),
            ),
          );
        },
      ),
    ));
  }
}

/// A row under the search: its mark and its name
/// in the page's quieter ink, a wash under the pointer, and a count at its end where it has one. Quiet where it has
/// nothing to do.
class QuickRow extends StatelessWidget {
  const QuickRow({super.key, required this.icon, required this.label, this.onPress, this.count = 0});
  final LucideIcon icon;
  final String label;
  final VoidCallback? onPress;
  final int count;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final on = onPress != null;
    return GlacierPressable(
      onPressed: onPress,
      semanticLabel: count > 0 ? '$label, $count unread' : label,
      builder: (context, state) => GlacierFocusRing(
        visible: state.focused,
        radius: t.radius('md'),
        child: AnimatedContainer(
          duration: t.duration('glacier-duration-fast'),
          height: t.lenOf('2.75rem'),
          padding: EdgeInsets.symmetric(horizontal: t.space(3)),
          decoration: BoxDecoration(
            color: on && state.pressed ? t.color('app-paper-2') : null,
            borderRadius: BorderRadius.circular(t.radius('md')),
          ),
          child: Opacity(
            opacity: on ? 1 : 0.5,
            child: Row(children: [
              AppIcon(icon, size: 20, color: t.color('app-ink-2'), wash: false),
              SizedBox(width: t.space(3)),
              Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'medium', color: t.color('app-ink-2')))),
              if (count > 0)
                // A small circle, a short pill for 10 and up: its height is its own, where centring its number had
                // stretched it to the row's.
                Container(
                  key: const ValueKey('quick-row-count'),
                  height: 20,
                  constraints: const BoxConstraints(minWidth: 20),
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: t.danger, borderRadius: BorderRadius.circular(10)),
                  child: Text(count > 99 ? '99+' : '$count', style: t.textAt(11, weight: 'bold', height: 1.1, color: const Color(0xFFFFFFFF))),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
