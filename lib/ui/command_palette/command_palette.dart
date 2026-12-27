/// The command palette: one field, on Cmd+K (KeyCommand.quickSwitch, whose keys Settings changes), that goes anywhere
/// in the app and runs what the app can do. It grew from the quick switcher (GMFB-41), which listed the newest
/// conversations and the app's places.
///
/// The preview supports quick filters, saved searches and local automation.
/// The classic palette opens it with the Quick filters command. Classic groups:
///
/// - **With nothing typed**: the newest conversations ("Recent"), then what can be done ("Do"), then the app's places
///   ("Go to").
/// - **With something typed**: "People and circles" (every conversation by its name, its people and their numbers;
///   the circles and their spaces; spaces of one's own; and friends and contacts with no conversation yet), "Do", "Go
///   to" (the places and Settings' pages by name), and "In messages" (conversations whose newest message or draft
///   says it, using the same words as the list's search field).
///
/// Graphite desktop uses the preview panel in command_preview.dart. Other layouts keep the kit's palette
/// (packages/glacier), where within a group a name that starts with what was
/// typed is before one that only holds it, and both are before a hit on a number or another keyword. Each group is a
/// band of its own, so the groups stay whole and in this order. The rows are narrowed here first, by their words and
/// keywords alone: the kit also matches a row's heading, which would bring every conversation up for "an" under
/// "People and circles".
///
/// The classic list is made while the palette is up, and again at each letter, using the conversations held
/// (strings made once for each, [_hay]), never a read of the phone. The phone's contacts are the one thing asked for,
/// a moment after the typing stops, and are added when they come.
library;

import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart' show CupertinoTextField;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../motion/motion.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import 'package:uplink_plugin_sdk/plugin_icon.dart';
import '../../circles/circles.dart';
import '../../app/finding.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../../files/drive.dart';
import '../../files/files_store.dart';
import '../../friends/buddies.dart';
import '../../friends/file_card.dart';
import '../../inbox/inbox.dart';
import '../../inbox/linked_account.dart' show LinkedAccount;
import '../../app/keys.dart';
import '../../app/searches.dart';
import '../../kit/fold.dart';
import '../../kit/graphite.dart';
import '../../kit/settings_type.dart' show pageText;
import '../../l10n/words.dart';
import '../../market/listing_plugin.dart' show ListingPlugin;
import '../../market/market_state.dart' show MarketState;
import '../../net/net.dart' show Net;
import '../../net/tunnel/tunnel.dart';
import '../../plugins/registry.dart' show PluginRegistry;
import '../../sms.dart';
import '../../standalone/chats.dart' show UsernameChats;
import '../../chat/snooze.dart';
import '../../store_build.dart';
import '../../topics/followed_topics.dart' show FollowedTopics;
import '../../voice/channels.dart';
import '../../voice/hangout_message.dart' show HangoutMessage;
import '../../voice/voice.dart' show VoiceChannel, SpaceKind;
import '../../vpn/vpn.dart';
import '../common/boned.dart';
import '../circles/circle_face.dart' show CircleFace;
import '../circles/circle_list.dart' show CircleBanner;
import '../circles/circle_screen.dart' show openCircleSpaceSeed;
import '../circles/members_drawer.dart' show CircleMemberFace, memberSearchTerms;
import '../circles/new_circle.dart' show CirclePerson, circlePeople, circlePersonMenu;
import '../common/common.dart';
import '../chat/conversations.dart';
import '../settings/feedback_screen.dart' show FeedbackButton;
import '../../files/files.dart' show myFilesHere, openMyFiles;
import '../../files/ui/file_preview.dart' show openSpaceFile;
import '../chat/followed_topics.dart';
import '../network/hide_from_relay.dart' show chooseTunnel, tunnelSays;
import '../inbox/inbox_ui.dart' show openInboxChat;
import '../plugins_page/plugins_page.dart' show marketPlugins, pluginSearchText;
import '../settings/settings.dart';
import '../settings/settings_panes.dart' show settingsSections;
import '../shell/shell.dart';
import '../calls/watched.dart' show Look;
import '../chat/skeleton.dart' show SkeletonPicture;
import '../chat/thread.dart' show callFriend, callableFriend;
import '../network/tor_chip.dart' show TorChip;
import '../calls/watched.dart' show DrawnFor;

part 'command_results.dart';
part 'command_preview.dart';
part 'command_filters.dart';
part 'command_tasks.dart';

/// One row of the palette: what the kit lists ([command]), the icon at its start, and what choosing it does.
@immutable
class PaletteRow {
  const PaletteRow(this.command, VoidCallback run, {this.icon, this.conversation, this.person, this.channel, this.circle}) : _action = run;

  /// A search scope or loading placeholder has a label, but no command to run.
  const PaletteRow._label(this.command, {this.icon, this.channel, this.circle}) : _action = null, conversation = null, person = null;
  final CommandDescriptor command;
  final VoidCallback? _action;
  void run() => _action?.call();
  final LucideIcon? icon;
  final Conversation? conversation;
  final Person? person;
  final VoiceChannel? channel;
  final Circle? circle;

  String get id => command.id;
}

/// What Settings › Keyboard shortcuts calls each command the palette has a row for (lib/app/keys.dart), in the language
/// drawn. Each is written out here because the words file is made from words written in the code (tool/l10n.dart),
/// which the commands' own names, handed on by name, are not; so a row here and the same command's row in Settings
/// are both translated by it. test/ui/command_palette/command_palette_test.dart holds the two to the same English.
String keyCommandLabel(KeyCommand c) => switch (c) {
      KeyCommand.quickSwitch => 'Command palette'.t,
      KeyCommand.search => 'Search'.t,
      KeyCommand.closePage => 'Close the page'.t,
      KeyCommand.toggleSidebar => 'Show or hide the list'.t,
      KeyCommand.back => 'Back'.t,
      KeyCommand.forward => 'Forward'.t,
      KeyCommand.nextChat => 'Next conversation'.t,
      KeyCommand.previousChat => 'Previous conversation'.t,
      KeyCommand.toggleMute => 'Mute or unmute'.t,
      KeyCommand.toggleDeafen => 'Deafen or undeafen'.t,
      KeyCommand.leaveCall => 'Leave the call'.t,
      KeyCommand.miniWindow => 'Mini window'.t,
      _ => c.label.t,
    };

class CommandPalette extends StatefulWidget {
  const CommandPalette({super.key, required this.shell, required this.open, required this.onOpenChange, this.search});
  final ChatSearch? search;

  /// The app's frame: where everything chosen is opened, and what says which conversation is open.
  final AppShellState shell;
  final bool open;
  final ValueChanged<bool> onOpenChange;

  static final _limits = core.paletteLimits();

  /// How many of the newest conversations are listed with nothing typed.
  static final recentMost = _limits.recent;

  /// The most rows of people, circles and spaces a search lists: more than anyone reads down, with the names that
  /// start with what was typed kept first.
  static final peopleMost = _limits.people;

  /// Which commands answer what is typed. The kit still draws the words around a keyword, and moves the cursor.
  @visibleForTesting
  static List<CommandMatch<CommandDescriptor>> matches(List<CommandDescriptor> commands, String query) {
    final words = wordsOf(query);
    final found = core.searchRows(
      rows: [for (final c in commands) foundBy(c.label.trim().toLowerCase(), about: '${c.group ?? ''} ${c.keywords ?? ''}'.trim().toLowerCase(), group: c.band)],
      matching: Matching.menu, query: query, words: words, limit: 0,
    );
    final about = found.about.toSet();
    return [
      for (final (index, place) in found.places.indexed)
        CommandMatch(item: commands[place], index: index, matchedKeyword: about.contains(place) ? commandKeywordSnippet(commands[place].keywords ?? '', words) : null),
    ];
  }

  /// The most hits in messages a search lists, and the fewest letters it looks for.
  static final messagesMost = _limits.messages;
  static final messagesFrom = _limits.letters;

  /// The most of the phone's contacts a search adds.
  static final contactsMost = _limits.contacts;

  /// The palette on the screen, for a test to read its rows.
  @visibleForTesting
  static CommandPaletteState? live;

  @override
  State<CommandPalette> createState() => CommandPaletteState();
}

class CommandPaletteState extends State<CommandPalette> {
  /// What is typed, trimmed.
  String _query = '';
  late final _tasks = _PaletteTasks(this);

  /// Looks in one place alone, while the preview is there to do it.
  void Function(_Hit)? _searchIn;

  // A slow local source can span many frames. Tests advance a per-palette
  // clock without sleeping or changing the production scan budget.
  @visibleForTesting
  Stopwatch Function() scanStopwatch = Stopwatch.new;

  bool _expanded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tasks.bind(AppState.of(context));
  }

  /// The phone's contacts that answer [_contactsFor], as the phone gave them; asked a moment after the typing stops.
  List<Map<String, String?>> _contacts = const [];
  String _contactsFor = '';
  Timer? _debounce;

  /// Counts the contact searches begun, so an answer that comes after a newer one was asked is dropped.
  int _asked = 0;

  /// The rows as last listed, by id: what [_run] runs.
  Map<String, PaletteRow> _rows = const {};

  /// Settings' pages, read once each time the palette opens.
  List<PaletteRow>? _pages, _plugins;

  AppShellState get _shell => widget.shell;
  Tunnel get _tunnel => Tunnel.instance;
  Vpn get _vpn => Vpn.instance;

  /// A conversation's name, its people and their addresses, lower-cased once for as long as it is held: what a search
  /// of thousands looks through at each letter.
  static final Expando<String> _hay = Expando();

  @override
  void initState() {
    super.initState();
    CommandPalette.live = this;
  }

  @override
  void didUpdateWidget(CommandPalette oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open == oldWidget.open) return;
    // Opened or put away: nothing typed, nothing asked of the phone, and Settings' pages read afresh next time.
    _debounce?.cancel();
    _asked++;
    _query = '';
    _expanded = false;
    _contacts = const [];
    _contactsFor = '';
    _pages = null;
    _plugins = null;
    if (!widget.open) _rows = const {};
    _tasks.follow();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _modelHeld?.dispose();
    _tasks.dispose();
    if (identical(CommandPalette.live, this)) CommandPalette.live = null;
    super.dispose();
  }

  // --- what is typed ---------------------------------------------------------------------------------------------------

  void _typed(String typed, {bool contacts = true}) {
    final q = typed.trim();
    if (q == _query && contacts == _lookingForPeople) return;
    _lookingForPeople = contacts;
    if (context.tokens.graphite || widget.search != null || _expanded) {
      // The preview already refreshed from the field. Only rebuild it for
      // new contact results, rather than running every search twice.
      _query = q;
    } else {
      setState(() => _query = q);
    }
    _debounce?.cancel();
    if (!contacts || q.length < CommandPalette.messagesFrom) {
      _asked++;
      if (_contacts.isNotEmpty) setState(() => _contacts = const []);
      return;
    }
    // The phone's contacts, once the typing has stopped for a moment (as the Contacts page asks, lib/ui/people/contacts.dart):
    // typing never waits for them.
    _debounce = Timer(Duration(milliseconds: CommandPalette._limits.wait), () => unawaited(_lookContacts(q)));
  }

  bool _lookingForPeople = true;

  Future<void> _lookContacts(String q) async {
    final asked = ++_asked;
    List<Map<String, String?>> found;
    try {
      found = await Sms.instance.searchContacts(q);
    } catch (_) {
      found = const [];
    }
    if (!mounted || asked != _asked || !widget.open || q != _query || !_lookingForPeople) return;
    setState(() {
      _contacts = found;
      _contactsFor = q;
    });
  }

  // --- the rows --------------------------------------------------------------------------------------------------------

  /// The palette's rows as they stand, for a test: none while it is put away.
  @visibleForTesting
  List<PaletteRow> get rows => !widget.open ? const [] : (context.tokens.graphite || _expanded || widget.search != null) ? _rows.values.toList() : _list();

  /// Chooses the row [id], as the kit does on Enter or a press: the palette is told to close, then the row is run.
  @visibleForTesting
  void choose(String id) {
    widget.onOpenChange(false);
    _run(id);
  }

  List<PaletteRow> _answering(List<PaletteRow> rows, List<String> terms, {int limit = 0}) =>
      select(rows, Matching.words, _query,
          (r) => foundBy(r.command.label.toLowerCase(), about: (r.command.keywords ?? '').toLowerCase()),
          words: terms, limit: limit).items;

  List<PaletteRow> _list() {
    final terms = wordsOf(_query);
    final list = ConversationsScreen.live;
    if (terms.isEmpty) return [..._recent(list), ..._actions(list, typed: false), ..._places()];
    return [
      ..._people(list, terms),
      ..._answering([..._actions(list, typed: true), ..._places(), ...(_pages ??= _settingsPages()), ..._pluginRows()], terms),
      ..._inMessages(list),
    ];
  }

  String get _peopleGroup => 'People and circles'.t;

  PaletteRow _conversation(ConversationList list, Conversation c, String group) => PaletteRow(
        CommandDescriptor(
          id: 'c:${c.id}',
          label: c.title,
          group: group,
          // A group by its people's names too; anyone by their number or username.
          keywords: [if (c.group) for (final p in c.people) p.label, for (final p in c.people) p.address].join(' '),
          detail: c.unread ? 'Unread'.t : null,
        ),
        () => list.openConversation(c),
        icon: c.group ? Lucide.users : Lucide.userRound,
        conversation: c,
      );

  /// With nothing typed: the newest conversations, which are the ones gone back to.
  List<PaletteRow> _recent(ConversationList? list) {
    if (list == null) return const [];
    final group = 'Recent'.t;
    return [for (final c in list.every.take(CommandPalette.recentMost)) _conversation(list, c, group)];
  }

  /// Everyone and everywhere that answers what is typed: conversations, circles and their spaces, spaces of one's own,
  /// and friends and contacts not yet written to.
  List<PaletteRow> _people(ConversationList? list, List<String> terms, {bool limit = true, int? after}) {
    final group = _peopleGroup;
    final out = <PaletteRow>[];
    // Who has a conversation already, by their number's digits or their username.
    final written = <String>[];
    if (list != null) {
      final candidates = <Conversation>[];
      for (final c in list.every) {
        if (after != null && c.date.millisecondsSinceEpoch <= after) continue;
        if (c.people.length == 1 && !c.group) written.add(c.people.first.address);
        candidates.add(c);
      }
      final matching = terms.isEmpty ? candidates : select(candidates, Matching.words, _query, (c) {
        final hay = _hay[c] ??= '${c.title}\n${[for (final p in c.people) '${p.label} ${p.address}'].join(' ')}'.toLowerCase();
        return foundBy(hay);
      }, words: terms).items;
      for (final c in matching) {
        out.add(_conversation(list, c, group));
      }
    }
    final voice = Voice.instance;
    String? standing(bool live, int unread) => live ? 'In a call'.t : (unread > 0 ? '{n} unread'.tf({'n': unread}) : null);
    for (final c in Circles.instance.all) {
      final channels = c.channels;
      out.add(PaletteRow(
        CommandDescriptor(id: 'circle:${c.seed}', label: c.name, group: group, detail: standing(channels.any(voice.live), Circles.instance.unread(c)) ?? 'Circle'.t),
        () => _shell.openCircle(c),
        icon: Lucide.circle,
        circle: c,
      ));
      for (final v in channels) {
        // A circle's space by its own name, and by its circle's: where it is, said at the row's end.
        out.add(PaletteRow(
          CommandDescriptor(id: 'space:${v.seed}', label: v.name, group: group, keywords: c.name, detail: c.name),
          () => _shell.openSpace(v),
          icon: v.hasVoice ? LucideMore.headphones : Lucide.hash,
          circle: c,
          channel: v,
        ));
      }
    }
    if (list != null) {
      // Spaces of one's own, which stand in Messages among the conversations (a group's is its conversation).
      for (final v in voice.channels) {
        if (!v.hangout || v.circle != null || voice.archived(v)) continue;
        out.add(PaletteRow(
          CommandDescriptor(id: 'space:${v.seed}', label: v.name, group: group, detail: standing(voice.live(v), voice.unreadIn(v)) ?? 'Space'.t),
          () => list.openSpace(v),
          icon: v.hasVoice ? LucideMore.headphones : Lucide.hash,
          channel: v,
        ));
      }
    }
    // Friends by username with no conversation yet: writing to one starts it.
    final friends = Buddies.instance.shownFriends;
    final contacts = limit && _contactsFor == _query ? _contacts : const <Map<String, String?>>[];
    final add = core.palettePeople(
      written: written, friends: [for (final b in friends) '@${b.username}'],
      contacts: [for (final c in contacts) c['address'] ?? ''], preview: false,
    );
    for (final i in add.friends) {
      final b = friends[i], address = '@${b.username}';
      out.add(PaletteRow(
        CommandDescriptor(id: 'person:$address', label: b.shown, group: group, keywords: '$address ${b.username}', detail: address),
        () => unawaited(_write(Person(address: address, name: b.shown))),
        icon: Lucide.userRound,
        person: Person(address: address, name: b.shown),
      ));
    }
    // The phone's contacts that answered this search, less those written to already.
    for (final i in add.contacts) {
      final c = contacts[i], address = c['address']!, name = c['name'];
      out.add(PaletteRow(
        CommandDescriptor(id: 'person:$address', label: name == null || name.isEmpty ? address : name, group: group, keywords: address, detail: 'Contacts'.t),
        () => unawaited(_write(Person(address: address, name: name, photo: c['photo']))),
        icon: Lucide.userRound,
        person: Person(address: address, name: name, photo: c['photo']),
      ));
    }
    if (!limit && terms.isEmpty) return out;
    return _answering(out, terms, limit: limit ? CommandPalette.peopleMost : 0);
  }

  /// Opens the conversation with [person], made where there is none yet, as a press on them in Contacts does.
  Future<void> _write(Person person) async {
    try {
      final thread = await Sms.instance.threadFor([person.address]);
      if (_shell.mounted) _shell.openThread(thread, [person]);
    } catch (e) {
      if (_shell.mounted) toast(_shell.context, 'Couldn\'t open that conversation: $e', tone: GlacierToastTone.danger);
    }
  }

  /// What can be done from here. With nothing typed, the ones worth a look; once something is typed, the commands that
  /// are a key's alone as well (Next conversation, Back and the like), each with the keys it is on.
  List<PaletteRow> _actions(ConversationList? list, {required bool typed}) {
    final group = 'Do'.t;
    final keys = Keys.instance;
    final shell = _shell;
    PaletteRow row(String id, String label, LucideIcon icon, VoidCallback run, {String? detail, String? keywords, KeyCommand? on, bool disabled = false}) =>
        PaletteRow(CommandDescriptor(id: id, label: label, group: group, band: 1, detail: detail, keywords: keywords, shortcut: on == null ? null : keys.of(on)?.label, disabled: disabled), run, icon: icon);
    PaletteRow key(KeyCommand c, LucideIcon icon) => row('key:${c.name}', keyCommandLabel(c), icon, () => shell.runCommand(c), on: c);

    final unread = shell.workspaceUnread ?? list?.unreadShown;
    final open = list == null || shell.thread == null ? null : list.every.where((c) => c.id == shell.thread).firstOrNull;
    final friend = Sms.callsHere && open != null ? callableFriend(open.people, group: open.group) : null;
    final choices = core.menuChoices((
      topics: FollowedTopics.owner != null, unread: unread, list: list != null, open: open != null, callable: friend != null,
      remote: Sms.remote, group: open?.group ?? false, address: open?.people.firstOrNull?.address, muted: open?.muted ?? false,
      inCall: Voice.instance.session != null, tor: TorChip.offered(_tunnel), vpn: _vpn.offered, typed: typed,
      hasChats: typed && list != null && list.order.isNotEmpty, page: shell.pageOpen, sidebar: shell.canToggleSide,
      back: shell.history.canBack, forward: shell.history.canForward,
    ));
    final out = <PaletteRow>[];
    final name = open?.title ?? '';
    for (final choice in choices) {
      switch (choice.action) {
        case core.MenuAction.newMessage:
          out.add(row('do:new-message', 'New message'.t, Lucide.messageSquarePlus, shell.compose, keywords: 'New chat'.t));
        case core.MenuAction.topics:
          final topics = FollowedTopics(AppState.of(context));
          out.add(row('do:topics', 'Followed topics'.t, Lucide.bookmark, () => openFollowedTopics(shell.context, store: topics),
              keywords: ['TL;DR', for (final t in topics.all) t.name].join(' ')));
        case core.MenuAction.markRead:
          out.add(row('do:mark-read', 'Mark all read'.t, Lucide.checkCheck, () => shell.runCommand(KeyCommand.markRead),
              detail: choice.disabled ? null : '{n} unread'.tf({'n': unread!}), keywords: 'Mark all as read'.t, on: KeyCommand.markRead, disabled: choice.disabled));
        case core.MenuAction.plugins:
          for (final a in list!.quickActions) {
            out.add(row('do:plugin:${a.label}', a.label.t, a.icon, a.press));
          }
        case core.MenuAction.feedback:
          out.add(row('do:feedback', 'Share feedback'.t, LucideMore.messageSquareWarning, () => FeedbackButton.open(shell.context)));
        case core.MenuAction.voiceCall:
          out.add(row('do:call', 'Call {name}'.tf({'name': name}), LucideMore.phoneCall, () => unawaited(callFriend(shell.context, friend!, video: false, shell: shell)), keywords: 'Voice call'.t));
        case core.MenuAction.videoCall:
          out.add(row('do:video-call', 'Video call {name}'.tf({'name': name}), Lucide.video, () => unawaited(callFriend(shell.context, friend!, video: true, shell: shell))));
        case core.MenuAction.dial:
          out.add(row('do:call', 'Call {name}'.tf({'name': name}), Lucide.phone, () => unawaited(Sms.instance.dial(open!.people.first.address))));
        case core.MenuAction.archive:
          out.add(row('do:archive', 'Archive {name}'.tf({'name': name}), Lucide.archive, () => unawaited(list!.archive(open!))));
        case core.MenuAction.mute:
          out.add(row('do:mute', 'Mute {name}'.tf({'name': name}), GhostIcons.bellOff, () => unawaited(list!.mute(open!)), keywords: 'Mute notifications'.t));
        case core.MenuAction.unmute:
          out.add(row('do:mute', 'Unmute {name}'.tf({'name': name}), Lucide.bell, () => unawaited(list!.mute(open!))));
        case core.MenuAction.callKeys:
          for (final (c, icon) in const [(KeyCommand.toggleMute, Lucide.mic), (KeyCommand.toggleDeafen, LucideMore.headphoneOff), (KeyCommand.leaveCall, LucideMore.phoneOff), (KeyCommand.miniWindow, LucideMore.pictureInPicture)]) {
            if (Keys.offered(c)) out.add(key(c, icon));
          }
        case core.MenuAction.tor:
          final on = _tunnel.way == TunnelWay.tor;
          out.add(row('do:tor', on ? 'Turn Tor off'.t : 'Turn Tor on'.t, Lucide.onion, () => unawaited(_tor(!on)), keywords: on ? 'Through Tor'.t : 'Route through Tor'.t));
        case core.MenuAction.vpn:
          final on = _vpn.wanted || _vpn.on;
          out.add(row('do:vpn', on ? 'Turn the VPN off'.t : 'Turn the VPN on'.t, Lucide.globe, () => unawaited(on ? _vpn.turnOff() : _vpn.turnOn())));
        case core.MenuAction.search: out.add(key(KeyCommand.search, Lucide.search));
        case core.MenuAction.nextChat: out.add(key(KeyCommand.nextChat, Lucide.arrowDown));
        case core.MenuAction.previousChat: out.add(key(KeyCommand.previousChat, Lucide.arrowUp));
        case core.MenuAction.closePage: out.add(key(KeyCommand.closePage, Lucide.x));
        case core.MenuAction.toggleSidebar: out.add(key(KeyCommand.toggleSidebar, Lucide.panelLeft));
        case core.MenuAction.back: out.add(key(KeyCommand.back, Lucide.arrowLeft));
        case core.MenuAction.forward: out.add(key(KeyCommand.forward, Lucide.arrowRight));
      }
    }
    return out;
  }

  /// Goes through Tor, or stops: what the title strip's onion does (lib/ui/network/tor_chip.dart), saying why where it can't.
  Future<void> _tor(bool on) async {
    final problem = await chooseTunnel(_shell.mounted ? _shell.context : null, on ? TunnelWay.tor : TunnelWay.off, tunnel: _tunnel);
    if (problem != null && _shell.mounted) toast(_shell.context, tunnelSays(problem), tone: GlacierToastTone.danger);
  }

  /// The app's places, each with the keys it is on: the rail's rings, and the two of Settings' pages that have keys.
  List<PaletteRow> _places() {
    final group = 'Go to'.t;
    final keys = Keys.instance;
    final shell = _shell;
    PaletteRow place(String id, String label, LucideIcon icon, VoidCallback run, [KeyCommand? on]) =>
        PaletteRow(CommandDescriptor(id: 'go:$id', label: label, group: group, band: 2, shortcut: on == null ? null : keys.of(on)?.label), run, icon: icon);
    return [
      place('new', 'Start something new'.t, Lucide.plus, () => shell.go('new'), KeyCommand.newChat),
      place('messages', 'Messages'.t, Lucide.messageSquare, () => shell.go('messages'), KeyCommand.messages),
      place('contacts', 'Contacts'.t, Lucide.users, () => shell.go('contacts'), KeyCommand.contacts),
      place('archive', 'Archive'.t, Lucide.archive, () => shell.go('archive'), KeyCommand.archive),
      place('voice', 'Spaces'.t, LucideMore.headphones, () => shell.go('voice'), KeyCommand.voice),
      // The wallet's own page, where the rail has its ring: not in the App Store build.
      if (!StoreBuild.on) place('wallet', 'Wallet'.t, LucideMore.wallet, shell.openWallet),
      place('settings', 'Settings'.t, Lucide.settings, shell.settings, KeyCommand.settings),
      // Only the places this device has (Keys.offered): no Plugins in a browser.
      if (Keys.offered(KeyCommand.plugins)) place('plugins', 'Plugins'.t, pluginIcon, shell.plugins, KeyCommand.plugins),
      place('shortcuts', 'Keyboard shortcuts'.t, LucideMore.keyboard, () => shell.settings('shortcuts'), KeyCommand.shortcuts),
    ];
  }

  SettingsModel get _model => _modelHeld ??= SettingsModel(AppState.of(context));
  SettingsModel? _modelHeld;

  List<PaletteRow> _pluginRows() {
    if (!Keys.offered(KeyCommand.plugins)) return const [];
    return _plugins ??= marketPlugins(PluginRegistry.instance, MarketState.instance).map((p) {
      final listing = p is ListingPlugin;
      return PaletteRow(
        CommandDescriptor(
          id: listing ? 'plugin:listing:${p.id}' : 'plugin:${p.id}',
          label: p.name.t, group: 'Plugins'.t, band: 2, detail: p.tagline.t,
          keywords: '${p.id} ${pluginSearchText(p)}',
        ),
        () => _shell.plugins(plugin: p.id, arg: listing ? 'listing' : null), icon: p.icon,
      );
    }).toList();
  }

  /// Settings' pages by name, as this device has them: each section in its list, and each part of a section's page
  /// (Notifications, Keyboard shortcuts), opened by the id `settings('…')` takes. Listed once a name is typed.
  List<PaletteRow> _settingsPages() {
    final group = 'Go to'.t;
    final model = _model;
    final sections = [for (final s in settingsSections) if (settingsHere(s, model) && (s.listed || s.inside != null)) s];
    // The places have these already, with their keys.
    final said = <String>{'Settings'.t, 'Plugins'.t, 'Keyboard shortcuts'.t};
    final out = <PaletteRow>[];
    // A section before the parts of its page, so of two with one name the section's own row is the one kept.
    for (final s in [...sections.where((s) => s.inside == null), ...sections.where((s) => s.inside != null)]) {
      if (!said.add(s.label)) continue;
      final icon = s.icon;
      out.add(PaletteRow(
        CommandDescriptor(id: 'settings:${s.id}', label: s.label, group: group, band: 2, keywords: 'Settings'.t, detail: 'Settings'.t),
        () => _shell.settings(s.id),
        icon: icon is AppIcon ? icon.icon : Lucide.settings,
      ));
    }
    return out;
  }

  /// Conversations whose newest message, or what is half written in them, says what is typed: what the list's search
  /// field finds beyond the names. Each opens its conversation, where that message is the one at the foot.
  List<PaletteRow> _inMessages(ConversationList? list) {
    if (list == null || _query.length < CommandPalette.messagesFrom) return const [];
    final group = 'In messages'.t;
    final messages = list.saying(_query).take(CommandPalette.messagesMost).toList();
    final snippets = select(messages, Matching.phrase, fold(_query), (c) => foundBy(fold(c.snippet))).items.toSet();
    return [
      for (final c in messages)
        PaletteRow(
          CommandDescriptor(
            id: 'm:${c.id}',
            label: around(snippets.contains(c) ? c.snippet : (c.draft ?? c.snippet), _query),
            group: group,
            band: 3,
            // What was typed, so the kit keeps the row where the message says it another way (a curly apostrophe).
            keywords: _query,
            detail: c.title,
          ),
          () => list.openConversation(c),
          icon: Lucide.messageSquare,
        ),
    ];
  }

  /// [said] on one line, begun a few words before where [query] is found in it, so a hit far into a long message is
  /// in sight on the row.
  @visibleForTesting
  static String around(String said, String query) => core.commandContext(said, query);

  // --- choosing --------------------------------------------------------------------------------------------------------

  void _run(String id) => _rows[id]?.run();

  @override
  Widget build(BuildContext context) {
    if (!widget.open) {
      _modelHeld?.dispose();
      _modelHeld = null;
    }
    if (context.tokens.graphite || widget.search != null || _expanded) {
      return widget.open ? _CommandPreview(key: const ValueKey('quick-switcher'), owner: this) : const SizedBox.shrink();
    }
    // Made only while it is up: closed, the kit is given nothing and nothing is read.
    final rows = widget.open ? _list() : const <PaletteRow>[];
    // Two rows of one id (a space listed twice) are one: the first.
    final byId = <String, PaletteRow>{};
    for (final r in rows) {
      byId.putIfAbsent(r.id, () => r);
    }
    if (widget.open) _rows = byId;
    return GlacierCommandPalette(
      key: const ValueKey('quick-switcher'),
      open: widget.open,
      onOpenChange: widget.onOpenChange,
      // Its keys are Settings' to change (lib/app/keys.dart), not the kit's own Cmd+K.
      shortcut: false,
      matcher: CommandPalette.matches,
      placeholder: 'Search or run a command…'.t,
      // The contacts are still being looked through: nothing found isn't known yet.
      emptyLabel: _query.length >= CommandPalette.messagesFrom && _contactsFor != _query ? BonedText(boneWords(22), label: 'Loading', textAlign: TextAlign.center) : const Tr('Nothing found'),
      commands: [
        for (final r in byId.values) r.command,
        if (widget.open) CommandDescriptor(id: 'palette:advanced', label: 'Quick filters and saved searches'.t,
            group: 'Do'.t, keywords: 'automations tags advanced search'.t, band: 1),
      ],
      onQueryChange: _typed,
      onRun: (id) {
        if (id != 'palette:advanced') return _run(id);
        setState(() => _expanded = true);
        widget.onOpenChange(true);
      },
      leading: (context, command) {
        final icon = byId[command.id]?.icon;
        return icon == null ? null : AppIcon(icon, size: 18);
      },
    );
  }
}
