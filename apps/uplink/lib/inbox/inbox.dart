import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';

import '../app_state.dart';
import '../claude/claude_network.dart';
import '../kept_lists.dart';
import '../store_build.dart';
import 'account_helper.dart';
import 'bluesky.dart';
import 'office_bridge.dart';
import 'inbox_models.dart';
import 'helper_store.dart';
import 'helper_watch.dart';
import 'mastodon.dart';
import 'merged_chats.dart';
import 'matrix.dart';
import 'signal.dart';

import 'whatsapp.dart';
import 'telegram.dart';

export 'inbox_models.dart';

/// Whether the person is online in Uplink: the app in use and their status Online or Busy (lib/net/net.dart sets it
/// with setAway and setMode). Networks that can show them online too follow it (Slack: HelperService.sharesPresence).
final ValueNotifier<bool> onlineInUplink = ValueNotifier<bool>(true);

/// Direct messages from other networks, read and answered in Uplink. docs/other-apps-dms.md says why these two: each
/// offers a real client API, read and write, that a
/// third-party app may use. Every network runs on this device and talks to its own servers: nothing about it goes
/// through ghost-sms.com.
///
/// A network is one of [InboxNetwork]; the list shows each signed-in one as a tab of its own (lib/ui/conversations.dart)
/// and its chats open in lib/ui/inbox_ui.dart.

// --- a group's details, and changing them

/// What a network lets a group's details be changed in, at all. Whether this person may, in this group, is
/// [GroupDetails]'s to say.
enum GroupFeature { title, description, photo, timer, addPeople, removePeople, admins, announcementsOnly, editInfoRule, addPeopleRule, inviteLink, leave }

/// Someone in a group, or invited to it, or asking to join.
@immutable
class GroupPerson {
  const GroupPerson({required this.id, required this.name, this.number, this.admin = false, this.me = false, this.owner = false});

  /// The network's own name for them (Signal's ACI, Telegram's user id).
  final String id;
  final String name;
  final String? number;
  final bool admin;

  /// Who made the group, where the network says (Telegram's creator): no one can take their admin away.
  final bool owner;
  final bool me;
}

/// A group as its drawer shows it: what it is, who is in it, its rules, and what this person may change.
@immutable
class GroupDetails {
  const GroupDetails({
    required this.title,
    this.description = '',
    this.photo,
    this.timer = 0,
    this.people = const [],
    this.pending = const [],
    this.requesting = const [],
    this.admin = false,
    this.editInfoAdminsOnly = false,
    this.addPeopleAdminsOnly = false,
    this.announcementsOnly = false,
    this.inviteLink,
    required this.supports,
    this.canEditInfo = false,
    this.canAddPeople = false,
    this.canRemovePeople = false,
    this.canSetAdmins = false,
    this.canChangeRules = false,
    this.memberCount,
  });

  final String title;
  final String description;

  /// The group's picture on this device, where there is one.
  final String? photo;

  /// Messages disappear after this many seconds; 0, never.
  final int timer;
  final List<GroupPerson> people;

  /// Invited, not yet joined; and asking to join.
  final List<GroupPerson> pending, requesting;

  /// This person is an admin.
  final bool admin;

  /// Only admins may change its name, picture, description and timer; only admins may add people; only admins may
  /// write.
  final bool editInfoAdminsOnly, addPeopleAdminsOnly, announcementsOnly;
  final String? inviteLink;
  final Set<GroupFeature> supports;

  /// What this person may do here, by the group's rules and their role.
  final bool canEditInfo, canAddPeople, canRemovePeople, canSetAdmins, canChangeRules;

  /// How many are in the group in all, where the network lists only some of them in [people] (a Telegram supergroup's
  /// 200 most recent); null where [people] is everyone.
  final int? memberCount;

  /// Whether the network has [f] for groups at all; whether this person may use it is the `can…` fields'.
  bool can(GroupFeature f) => supports.contains(f);
}

/// A change to a group: each field left null is left as it is.
@immutable
class GroupChange {
  const GroupChange({
    this.title,
    this.description,
    this.photo,
    this.timer,
    this.add = const [],
    this.remove = const [],
    this.admin = const [],
    this.unadmin = const [],
    this.announcementsOnly,
    this.editInfoAdminsOnly,
    this.addPeopleAdminsOnly,
    this.leave = false,
  });
  final String? title;
  final String? description;

  /// A picture's path for the group's new one; '' takes it away.
  final String? photo;

  /// Seconds; 0 turns disappearing messages off.
  final int? timer;
  final List<String> add, remove, admin, unadmin;
  final bool? announcementsOnly, editInfoAdminsOnly, addPeopleAdminsOnly;
  final bool leave;

  /// Whether it changes nothing.
  bool get isEmpty =>
      title == null && description == null && photo == null && timer == null && add.isEmpty && remove.isEmpty && admin.isEmpty && unadmin.isEmpty && announcementsOnly == null && editInfoAdminsOnly == null && addPeopleAdminsOnly == null && !leave;
}

/// The timers disappearing messages offer, as Signal's and Telegram's apps do: seconds and their words.
const disappearingTimers = <(int, String)>[(0, 'Off'), (30, '30 seconds'), (300, '5 minutes'), (3600, '1 hour'), (28800, '8 hours'), (86400, '1 day'), (604800, '1 week'), (2419200, '4 weeks')];

/// Whether someone is on a network now, or when they last were. Telegram says so; Signal keeps no such thing.
@immutable
class InboxPresence {
  const InboxPresence({required this.network, this.online = false, this.lastSeen, this.rough, this.away = false, this.busy = false});

  /// What the network calls itself: "Telegram".
  final String network;
  final bool online;

  /// Here but away (the app put away, or they chose Away), and here but Busy (GMFB-34): Uplink's own.
  final bool away;
  final bool busy;

  /// When they were last on, where the network says.
  final DateTime? lastSeen;

  /// Where they keep the time to themselves: "recently", "within a week", "within a month".
  final String? rough;

  /// "online", "last seen 5 min ago", "last seen recently"; null where nothing is known.
  String? words({DateTime? now}) {
    if (busy) return 'busy';
    if (online) return 'online';
    if (away) return 'away';
    final seen = lastSeen;
    if (seen != null) {
      final ago = (now ?? DateTime.now()).difference(seen);
      if (ago.inMinutes < 1) return 'last seen just now';
      if (ago.inMinutes < 60) return 'last seen ${ago.inMinutes} min ago';
      if (ago.inHours < 24) return 'last seen ${ago.inHours} h ago';
      if (ago.inDays < 7) return 'last seen ${ago.inDays} d ago';
      return 'last seen a long time ago';
    }
    return rough == null ? null : 'last seen $rough';
  }
}

/// Told when someone's presence changes, apart from a network's other changes: an avatar listens to this alone.
class PresenceChanges extends ChangeNotifier {
  void changed() => notifyListeners();
}

/// One network's client: signing in, its chats, a chat's messages, and sending. Each network extends this and
/// overrides what it can do itself; what it leaves alone falls back to lists Uplink keeps on this device (archived,
/// deleted, blocked, pinned) or to "not supported". Tells its listeners whenever what it shows changes.
/// One choice over a chat's box ([InboxNetwork.picksIn]): what it is ([title]), what is chosen ([label] of [value]),
/// what can be ([options], each a value and its words), and [pick] to choose.
@immutable
class InboxPick {
  const InboxPick({required this.id, required this.title, required this.value, required this.options, required this.pick});
  final String id;
  final String title;
  final String value;
  final List<(String, String)> options;
  final void Function(String value) pick;

  String get label => options.where((o) => o.$1 == value).firstOrNull?.$2 ?? value;
}

/// One way to narrow a chat ([InboxNetwork.filtersIn]): its id, its words, and how many it holds (shown where > 0).
@immutable
class InboxFilter {
  const InboxFilter(this.id, this.label, {this.count = 0});
  final String id;
  final String label;
  final int count;
}

/// [m] with its keys as strings: itself where it is that already, as anything read from JSON is. Cast, each look into it
/// would go through a wrapper.
Map<String, Object?> stringMap(Map m) => m is Map<String, Object?> ? m : m.cast<String, Object?>();

abstract class InboxNetwork extends ChangeNotifier {
  // Some adapters show a failed bubble instead of throwing. Scope that result to this one
  // async operation, including when a merged chat delegates to another adapter.
  static final _failureKey = Object();
  static Future<bool> accepted(Future<void> Function() send) async {
    var failed = false;
    await runZoned(send, zoneValues: {_failureKey: () { failed = true; }});
    return !failed;
  }

  void sendFailed() => (Zone.current[_failureKey] as void Function()?)?.call();

  /// Its short name in keys and addresses ("telegram"), and its name as shown ("Telegram").
  String get id;
  String get name;

  InboxState get state;

  /// What a sign-in under way waits for; none for a network that signs in all at once.
  InboxStep get step => InboxStep.none;

  /// Why the last thing asked of it failed, to show; null once something works.
  String? get error;

  /// Who is signed in (a handle or a name), once signed in.
  String? get account;

  /// Stable identity for a local topic reference, only where the adapter
  /// can establish this message isn't disappearing. Never use a display name.
  String? topicAccountFor(String chat, String message) => null;

  /// The chats, the newest first.
  List<InboxChat> get chats;

  /// An open conversation needs only its own row. Networks that build the
  /// sorted list on demand can look it up directly in their underlying map.
  InboxChat? chatById(String chatId) => chats.where((c) => c.id == chatId).firstOrNull;

  /// The messages of [chatId] that are held, the oldest first. [load] fetches them.
  List<InboxMessage> messagesOf(String chatId);

  /// Brings [chatId]'s recent messages (and, with [older], the ones before those held).
  Future<void> load(String chatId, {bool older = false});

  /// Sends [text] to [chatId]. It shows at once as "sending".
  Future<void> send(String chatId, String text);

  /// Marks [chatId] read, there as here.
  Future<void> markRead(String chatId);

  // --- archiving and deleting -------------------------------------------
  // A network that can do these itself does them there (Telegram's archive, its Delete); one that can't keeps them
  // in a list of Uplink's own on this device, so they are gone from here all the same.

  /// The chats the list shows: [chats] without those in Uplink's own lists (archived, deleted or blocked here).
  ///
  /// Worked out once for each change ([stamp]) and each state of those lists, not at every asking: the list of
  /// conversations asks several times a build, and a network's [chats] may itself be made anew each time
  /// (docs/performance-audit.md, finding 2).
  List<InboxChat> get shownChats {
    final held = heldIds;
    final key = '$stamp|${_raw('archived')}|${_raw('deleted')}|${_raw('blocked')}|${identityHashCode(held)}';
    if (key == _shownKey && _shown != null) return _shown!;
    final gone = {...localList('archived'), ...localList('deleted'), ...localList('blocked'), ...held};
    _shownKey = key;
    return _shown = gone.isEmpty ? chats : [for (final c in chats) if (!gone.contains(c.id)) c];
  }

  /// What holds chats back from the list, its counts and its notifications, from outside the network: the Human check
  /// plugin (lib/inbox/human_check.dart; GMFB-23, Matt, Mac 0.12.6: "have new messages from that platform stay hidden
  /// from notificatoins and my messages until they solve a small challenge"). Asked with a network, it answers the ids
  /// held there, the same set until that changes. Null where nothing holds any.
  static Set<String> Function(InboxNetwork n)? holding;

  /// The ids of this network's chats held back now ([holding]).
  Set<String> get heldIds => holding?.call(this) ?? const {};

  /// Whether the network says by [InboxChat.stranger] who is not a contact, so a chat it does not mark is a contact's
  /// (Telegram's own word). Elsewhere [InboxChat.stranger] says nothing either way.
  bool get marksStrangers => false;

  /// A workspace adapter must explicitly identify a personal chat before a hold.
  bool personalCheckTarget(String chatId) => id != 'slack' && id != 'discord';

  // The lists last made for [shownChats] and [archivedChats], and what each was made from: made again only when
  // that changes.
  String? _shownKey, _archivedKey;
  List<InboxChat>? _shown, _archivedList;

  /// The chats archived: the network's own archive, or Uplink's list for it.
  List<InboxChat> get archivedChats {
    final key = '$stamp|${_raw('archived')}';
    if (key == _archivedKey && _archivedList != null) return _archivedList!;
    final kept = localList('archived');
    _archivedKey = key;
    return _archivedList = kept.isEmpty ? const [] : [for (final c in chats) if (kept.contains(c.id)) c];
  }

  /// Whether two lists of chats would draw the same rows: a network that asks its service every so often tells its
  /// listeners only when the answer differs from the last, where every asking drew the whole list of conversations
  /// again for nothing (docs/performance-audit.md, finding 8).
  static bool sameChats(List<InboxChat> a, List<InboxChat> b) => sameInboxChats(a, b);

  /// Goes up each time this network tells its listeners anything: what was worked out from it is worked out again.
  int stamp = 0;

  // When each chat last changed by itself, and when anything last did that may show in every one ([touch]).
  final _own = <String, int>{};
  int _wide = 0, _changes = 0;

  /// Moves when [chatId]'s messages or its row may read otherwise than they did.
  int stampFor(String chatId) => _own[chatId] ?? _wide;

  /// Goes up each time a message or a row of this network may read otherwise than it did: with all it tells its
  /// listeners but what it tells them aside (someone typing), and with each [touch].
  int get changeCount => _changes;

  final _keptMessages = _KeptMessages();
  final _keptRows = <String, InboxChat>{};

  /// How many finished messages are held to be handed out again, for a test.
  @visibleForTesting
  int get debugKeptMessages => _keptMessages.count;

  /// [chatId]'s messages as [make] makes them: made once, and the same list handed to every reader until [touch].
  @protected
  List<InboxMessage> keptMessages(String chatId, List<InboxMessage> Function() make) => _keptMessages.of(chatId, make);

  /// [chatId]'s row as [make] makes it, kept as [keptMessages] are, for as long as it still [holds].
  @protected
  InboxChat keptRow(String chatId, InboxChat Function() make, {bool Function(InboxChat row)? holds}) {
    final had = _keptRows[chatId];
    return had != null && (holds == null || holds(had)) ? had : _keptRows[chatId] = make();
  }

  /// Something [chatId]'s messages or its row are made from changed; or, with no chat named, something that may show in
  /// any of them (a name learned, a file brought down): what was kept of them goes, and [stampFor] moves.
  ///
  /// Every notification does this by itself. An adapter that keeps what it makes ([keptMessages], [keptRow]) also does
  /// it at each change its listeners are not told of before anyone can read again: one followed by a wait, one that
  /// tells nobody, or one that names a single chat and may show in others.
  @protected
  void touch([String? chatId]) {
    _changes++;
    if (chatId == null) {
      _own.clear();
      _wide = _changes;
      _keptMessages.clear();
      _keptRows.clear();
    } else {
      _own[chatId] = _changes;
      _keptMessages.drop(chatId);
      _keptRows.remove(chatId);
    }
  }

  /// The file [fileId] is on this device after all, and nobody is told: what was kept of the messages showing it goes.
  /// Or it could not be had: a picture asks for its file as it is drawn (lib/ui/inbox_ui.dart), so with the messages made
  /// anew it is asked for again when the chat is next drawn, not only once something in the chat changes.
  @protected
  void touchFile(int fileId) => _keptMessages.showing(fileId).forEach(touch);

  bool _aside = false;

  /// Lets [tell] notify of what is in no message and no row (someone typing), or of what has been [touch]ed already:
  /// everyone is told, and what is kept of the rest stays.
  @protected
  void tellAside(void Function() tell) {
    _aside = true;
    try {
      tell();
    } finally {
      _aside = false;
    }
  }

  // List and merged-chat listeners still see every event. Open timelines
  // can skip work when an adapter knows only one conversation changed.
  Listenable changesFor(String chatId) => _ChatChanges(this, chatId);
  String? _nextChat, _notifyingChat;

  void notifyChat(String chatId) {
    _nextChat = chatId;
    try {
      notifyListeners();
    } finally {
      _nextChat = null;
    }
  }

  @override
  void notifyListeners() {
    stamp++;
    final previous = _notifyingChat;
    _notifyingChat = _nextChat;
    _nextChat = null;
    if (!_aside) touch(_notifyingChat);
    _aside = false;
    try {
      super.notifyListeners();
    } finally {
      _notifyingChat = previous;
    }
  }

  /// Moves [chatId] into the archive, or out of it.
  Future<void> archive(String chatId, bool archived) async {
    setLocal('archived', chatId, archived);
    notifyListeners();
  }

  /// Deletes [chatId] for this account: there where the network allows it, else left out of Uplink from now on.
  Future<void> deleteChat(String chatId) async {
    setLocal('deleted', chatId, true);
    notifyListeners();
  }

  // --- blocking -------------------------
  // Blocked on the network itself where it can ([canBlock]: Telegram's own block, Signal's through the helper), and
  // always in Uplink's own list too, so they are gone from here at once and stay gone while the network is away.

  /// Whether this network blocks people itself (else Uplink's list is the whole of it).
  bool get canBlock => false;

  /// Whether the one-to-one chat [chatId] is with someone blocked.
  bool isBlocked(String chatId) => localList('blocked').contains(chatId);

  /// Everyone blocked, as Uplink knows them: [chatId] of the chat with them, and their name as it was.
  List<({String id, String name})> get blockedPeople {
    final names = _blockedNames;
    return [for (final id in localList('blocked')) (id: id, name: names[id] ?? id)]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  /// The name each blocked person had when blocked, by chat id: kept apart, since a blocked chat is no longer listed.
  Map<String, String> get _blockedNames {
    try {
      return (jsonDecode(listStore?.choice('inbox_${id}_blocked_names', '{}') ?? '{}') as Map).map((k, v) => MapEntry('$k', '$v'));
    } catch (_) {
      return {};
    }
  }

  /// Blocks the person [chatId] is with, or unblocks them ([on] false): on the network where it can, then in Uplink's
  /// list. Throws with the network's reason where it refuses; Uplink's list is left as it was then.
  Future<void> block(String chatId, {required String name, bool on = true}) async {
    keepBlocked(chatId, name: name, on: on);
    notifyListeners();
  }

  /// Uplink's list alone: [chatId] in it or out, with the name to show.
  void keepBlocked(String chatId, {String? name, bool on = true}) {
    final names = _blockedNames;
    if (on && name != null && name.isNotEmpty) names[chatId] = name;
    if (!on) names.remove(chatId);
    listStore?.set('inbox_${id}_blocked_names', jsonEncode(names));
    setLocal('blocked', chatId, on);
  }

  /// Brings the network's own blocked list into Uplink's (someone blocked in the network's app shows here too). Nothing
  /// where the network keeps none.
  Future<void> refreshBlocked() async {}

  /// This account's own contacts on the network, once signed in; none where it keeps none.
  List<InboxContact> get contacts => const [];

  /// Whether the person of [chatId] is among [contacts]. A network with contacts answers without making that list, by
  /// the test the list itself is filtered with: the Human check goes by this ([HumanCheck.candidate]).
  bool hasContact(String chatId) => contacts.any((k) => k.id == chatId);

  /// How often a network has made that whole list, counted in a test (test/perf_audit6_inbox4_test.dart).
  static int debugContactLists = 0;

  /// People we can message. Keep this separate from [contacts], which also
  /// determines whether an incoming message is from a stranger.
  List<InboxContact> get directory {
    if (state != InboxState.ready) return const [];
    final hidden = hiddenFromDirectory;
    final people = {for (final c in contacts) if (!hidden.contains(c.id)) c.id: c};
    for (final chat in chats) {
      if (chat.group || chat.service || chat.stranger || chat.cold || hidden.contains(chat.id) || people.containsKey(chat.id)) continue;
      final c = directContact(chat);
      if (c != null && !hidden.contains(c.id)) people.putIfAbsent(c.id, () => c);
    }
    return people.values.toList();
  }

  Set<String> get hiddenFromDirectory => {...localList('deleted'), ...localList('blocked'), ...heldIds};

  /// For networks without an address book, a direct chat is itself the route.
  InboxContact? directContact(InboxChat chat) => InboxContact(network: id, id: chat.id, name: chat.title, avatar: chat.avatar);

  /// The chat with [contact], made where there is none yet; its id, or null where it can't be.
  Future<String?> chatWith(InboxContact contact) async {
    if (state != InboxState.ready || contact.network != id || hiddenFromDirectory.contains(contact.id)) return null;
    final chat = chatById(contact.id);
    if (chat == null || chat.group || chat.service || chat.stranger || chat.cold) return null;
    return directContact(chat)?.key == contact.key ? chat.id : null;
  }

  /// The people here that [query] finds, to start a chat with (GMFB-61, Matt, Android 0.12.25: "I'd like to be able to
  /// lookup contacts from connected platforms to start new chats for example slack or telegram"): those of
  /// [directory] whose name, handle or number has it. A network whose service can be asked for more asks it too.
  Future<List<InboxContact>> findPeople(String query) async => [for (final c in directory) if (contactAnswers(c, query)) c];

  /// A separate, explicit action. Unlike [findPeople], this can disclose the
  /// search string to the service. Never call this while typing.
  String? get lookupHint => null;

  /// A non-empty list asks the user to choose a particular server.
  Map<String, String> get lookupScopes => const {};
  bool acceptsLookup(String query) => query.trim().length >= 2 && query.trim().length <= 100;
  Future<List<InboxContact>> lookupPeople(String query, {String? scope}) async => const [];

  /// The external directory must not override a local block or a held chat.
  /// Helpers return transient identities, never trusted contacts.
  List<InboxContact> lookupResults(Object? rows, {String? self}) {
    final hidden = hiddenFromDirectory;
    final found = <String, InboxContact>{};
    for (final p in (rows as List? ?? const [])) {
      if (p is! Map || p['bot'] == true) continue;
      final who = (p['id'] ?? '').toString().trim();
      if (who.isEmpty || who == self || hidden.contains(who)) continue;
      final name = (p['name'] ?? '').toString().trim();
      final handle = (p['handle'] ?? '').toString().trim().replaceFirst(RegExp(r'^@'), '');
      final number = (p['number'] ?? '').toString().trim();
      found[who] = InboxContact(
        network: id, id: who, fromLookup: true,
        name: name.isNotEmpty ? name : handle.isNotEmpty ? '@$handle' : number.isNotEmpty ? number : who,
        handle: handle.isEmpty ? null : '@$handle', number: number.isEmpty ? null : number,
      );
      if (found.length >= 50) break;
    }
    return found.values.toList();
  }

  /// Whether files can be sent here: pictures, videos, voice messages and other files.
  bool get canSendFiles => false;

  /// Sends the files at [paths] to [chatId], [caption] with the last; [voice] for a recorded voice message.
  /// [sticker]: the one file is one of Uplink's stickers, sent as the network sends stickers where it can, and shown as
  /// one here either way.
  Future<void> sendFiles(String chatId, List<String> paths, {String caption = '', bool voice = false, bool sticker = false}) async =>
      throw UnsupportedError('$name can\'t send files here yet');

  /// Whether files can be sent into a thread too ([sendFilesInThread]); a thread's box takes words alone where not.
  bool get canSendFilesInThreads => false;

  /// Sends the files at [paths] into the thread under [rootId] in [chatId], [caption] with them.
  Future<void> sendFilesInThread(String chatId, String rootId, List<String> paths, {String caption = ''}) async =>
      throw UnsupportedError('$name can\'t send files into a thread yet');

  /// Whether voice messages, and Uplink's stickers, can be sent where files can ([canSendFiles]).
  bool get canSendVoice => canSendFiles;
  bool get canSendStickers => canSendFiles;

  /// The file [fileId] on this device, brought down first where it is not yet; null where it can't be.
  Future<String?> fileOf(int fileId) async => null;

  /// Asks for [fileId] to be brought down without waiting: a picture as its bubble is first drawn.
  void wantFile(int fileId) {}

  /// As [wantFile], for a picture that waits to be told: where its file is once the asking has ended, null in it where
  /// it can't be had. No future at all from a network that does not say how the asking ends.
  Future<String?>? bring(int fileId) {
    wantFile(fileId);
    return null;
  }

  /// Pins [chatId] at the top, or unpins it: the network's own pin where it has one, else Uplink's list.
  Future<void> pin(String chatId, bool pinned) async {
    setLocal('pinned', chatId, pinned);
    notifyListeners();
  }

  /// Whether [chat] is pinned, by the network or in Uplink's list.
  bool isPinned(InboxChat chat) => chat.pinned || localList('pinned').contains(chat.id);

  /// Whether [message] can be deleted for everyone in the chat, not only for this account.
  bool canDeleteForEveryone(String chatId, InboxMessage message) => false;

  /// Deletes [messageId] in [chatId]: for this account, or for everyone where [forEveryone] and allowed.
  Future<void> deleteMessage(String chatId, String messageId, {bool forEveryone = false}) async {
    setLocal('deleted_msg_$chatId', messageId, true);
    notifyListeners();
  }

  /// [chatId]'s messages without those Uplink's own list leaves out.
  List<InboxMessage> shownMessages(String chatId) {
    final gone = localList('deleted_msg_$chatId');
    final all = messagesOf(chatId);
    return gone.isEmpty ? all : [for (final m in all) if (!gone.contains(m.id)) m];
  }

  /// Where Uplink's own lists are kept: the app's preferences on this device, given as the network starts.
  AppState? listStore;

  /// One of Uplink's own lists for this network ("archived", "deleted", `deleted_msg_<chat>`).
  ///
  /// Read from its kept form once for each form it has had: rows ask for these lists while they are built, a chat a
  /// time, and splitting the same string for every row was most of a build of the list.
  Set<String> localList(String what) {
    final raw = _raw(what);
    final had = _lists[what];
    if (had != null && had.$1 == raw) return had.$2;
    final set = Set<String>.unmodifiable(raw.split('\u001f').where((x) => x.isNotEmpty));
    _lists[what] = (raw, set);
    return set;
  }

  /// The list [what] as it is kept: one string in the app's choices.
  String _raw(String what) => listStore?.choice('inbox_${id}_$what', '') ?? '';

  /// Each list as last split, with the string it was split from: the same set is handed back until the string changes.
  final Map<String, (String, Set<String>)> _lists = {};

  /// Puts [item] in the list [what], or takes it out, and saves. The items are kept as one string, joined by the unit
  /// separator (U+001F), which no id holds.
  void setLocal(String what, String item, bool on) {
    final s = {...localList(what)};
    on ? s.add(item) : s.remove(item);
    listStore?.set('inbox_${id}_$what', s.join('\u001f'));
    KeptLists.instance.changed();
  }

  /// The chat opened in the app: kept fresh more often while it is shown. Null when none is.
  set watching(String? chatId);

  /// Starts what was signed in before, if anything.
  Future<void> start(AppState app);

  /// Signs out and forgets everything kept for it on this device.
  Future<void> signOut();

  /// Shown in Settings as "Coming soon", and never started: not offered yet.
  bool get soon => false;

  /// An official Uplink connection, shown first in Settings › Connections and always started. None is since
  /// 2026-12-11: Telegram and Signal were, and are plugins like the rest now, opt-in, off until
  /// switched on, and not started until then. What a switch of theirs never set comes to is settled by [Inbox.start].
  bool get official => false;

  /// The helper program or library this network runs on, where a computer fetches it rather than carrying it
  /// (lib/inbox/helper_store.dart): 'signal', 'tdjson'. Null where it needs none.
  String? get helperName => null;

  /// Its helper is not on this computer yet and would be fetched first: switching it on downloads it.
  bool get wanting => helperName != null && state == InboxState.unavailable && HelperStore.instance.offers(helperName!);

  /// Its helper keeps ending on this device (lib/inbox/helper_watch.dart): [error] says so, signed in or not.
  bool get troubled => false;

  /// The part of its helper in hand while it is being fetched, 0 to 1; null where nothing is.
  double? get fetching => helperName == null ? null : HelperStore.instance.progress(helperName!);

  /// Whether this device keeps anything of it from before (a sign-in, its chats): asked before its helper is fetched
  /// for a switch nobody set, so nothing is downloaded for a network never used here ([Inbox.start]).
  Future<bool> keptHere(AppState app) async => false;

  /// Clears what an earlier sign-out left on this device, as the app starts, where nothing is started to do it: a network
  /// switched off, or one that needs no helper ([Inbox.start]).
  Future<void> clearLeft(AppState app) async {}

  /// Stop the process on disconnect even when sign-in was never completed.
  Future<void> releaseRuntime() async {}

  bool get canConnect => !soon && (enabled || state != InboxState.unavailable || wanting || fetching != null);

  /// Whether this plugin network is switched on (Settings › Connections › Plugins, kept per network). Official ones are
  /// always on. An unset switch reads as off; [Inbox.start] settles it once on upgrade, keeping a network already
  /// signed in. 
  bool get enabled => official || state == InboxState.ready || state == InboxState.signingIn || (listStore?.choice('inbox_on_$id', '') == 'on');

  /// Reactions can be put on its messages ([react]), and which: the first few are offered in a row.
  bool get canReact => false;
  List<String> get reactionChoices => const ['❤️', '👍', '👎', '😂', '😮', '😢', '🙏', '🔥', '🎉'];

  /// Whether any emoji can be put on its messages; where not, only [reactionChoices] are offered, the most given first,
  /// with no emoji picker after them (GMFB-175).
  bool get anyReaction => true;

  /// Puts [emoji] on the message [messageId] of [chatId], or takes it off ([remove]). Throws with the network's reason.
  Future<void> react(String chatId, String messageId, String emoji, {bool remove = false}) => Future.error(UnsupportedError('$name reactions can\'t be sent from here'));

  /// A message can be answered with a reply that quotes it ([reply]).
  bool get canReply => false;

  /// Sends [text] to [chatId] as a reply to the message [messageId].
  Future<void> reply(String chatId, String messageId, String text) => send(chatId, text);

  /// Whether the network keeps threads: replies to one message apart from the chat ([InboxMessage.thread]).
  bool get hasThreads => false;

  /// Whether a thread can be begun or answered in [chatId]: everywhere the network has threads, unless it says which.
  bool threadsIn(String chatId) => hasThreads;

  /// Whether a reply here is a reply in the message's thread and nothing else (Slack, a Google Chat space): such a chat
  /// offers "Reply in thread" in place of "Reply". False where the two are apart (Matrix: a reply quotes in the room,
  /// a thread is beside it), and both are offered.
  bool get replyIsThread => true;

  /// Sends [text] into the thread of [chatId] that hangs from the message [rootId], begun where it has none yet.
  Future<void> replyInThread(String chatId, String rootId, String text) => reply(chatId, rootId, text);

  /// Who is at work on an answer in [chatId], or in its thread that hangs from [thread], said over its box: [words],
  /// with dots as someone typing has where [live] (the Claude chat's, while Claude works on a task); null where nobody
  /// is.
  ({String words, bool live})? busyIn(String chatId, {String? thread}) => null;

  /// Whether what [busyIn] says of [thread] can be stopped ([stopIn]): a Claude task at work or waiting. Its thread's
  /// box then has Stop where Send stands while nothing is written.
  bool canStopIn(String chatId, {String? thread}) => false;
  void stopIn(String chatId, {String? thread}) {}

  /// Choices over a chat's box, or a thread's, each a small button with a menu (the Claude chat's model and effort:
  /// Matt, 2026-12-10, "I want to have ability to change the model and effort from the chatbar"). None by default.
  List<InboxPick> picksIn(String chatId, {String? thread}) => const [];

  /// Ways to narrow what a chat shows, over its messages, each with how many it holds (the Claude chat's tasks by
  /// where they stand: Matt, 2026-12-10, "I want to have better organization for sessions"); none by default. The one
  /// chosen is [filterIn], changed by [setFilterIn]; [messagesOf] answers for it.
  List<InboxFilter> filtersIn(String chatId) => const [];
  String filterIn(String chatId) => '';
  void setFilterIn(String chatId, String id) {}

  /// Whether emoji are offered in a chat's box (its button and the ":joy:" suggestions): not in the Claude chat, which
  /// reads words.
  bool get canSendEmoji => true;

  /// Whether this account's own message [m] can be changed from here, and changes it (Slack's: lib/inbox/workspaces.dart).
  bool canEdit(String chatId, InboxMessage m) => false;
  Future<void> editMessage(String chatId, String messageId, String text) => Future.error(UnsupportedError('$name messages can\'t be changed from here'));

  /// Someone's presence on this network, by the network's id for them or for a chat with them alone; null where it
  /// keeps none, or knows none of them.
  InboxPresence? presenceOf(String id) => null;

  /// Someone's presence by their phone number (digits only), for a conversation of texts with them; null as above.
  InboxPresence? presenceOfNumber(String digits) => null;

  /// Told whenever someone's presence changes.
  final PresenceChanges presenceChanges = PresenceChanges();

  /// The group [chatId] in full, for its drawer; null where the network has no such thing or it is not a group.
  Future<GroupDetails?> groupDetails(String chatId) async => null;

  /// Whether a group chat's header has Members, the group's people from [groupDetails] in a drawer
  /// (lib/ui/group_members.dart).
  bool get listsGroupMembers => false;

  /// Makes [change] to the group [chatId] on the network itself, where everyone in it sees it, and answers with the
  /// group as it then is (null once you have left). Throws with the network's reason where it refuses.
  Future<GroupDetails?> changeGroup(String chatId, GroupChange change) => Future.error(UnsupportedError('$name groups can\'t be changed from here'));

  /// The picture of the person the network calls [user], as [InboxContact.avatar] is, where it is held on this device; null
  /// for none. Asked by every line of a group's chat as it is drawn (lib/ui/flat_line.dart), so
  /// nothing is worked out here and no one is asked who they are: at most a small picture the network already named is
  /// brought down.
  String? faceOf(String user) => null;

  /// Whether [profileOf] says anything of its people and [chatWith] opens a chat with them, so a face or a name in a
  /// group is pressed for a profile card.
  bool get hasProfiles => false;

  /// What the network says of someone, by its own id for them ([user]) or their username ([username], without '@'),
  /// for the profile card a tapped @mention opens; null where it says nothing or knows no one by that.
  Future<InboxProfile?> profileOf({String user = '', String username = ''}) async => null;

  /// What the network says of the account signed in here: its name, username, picture and about line, for a profile
  /// to be filled in from. Null where it says nothing.
  Future<InboxProfile?> ownProfile() async => null;

  /// Unread chats.
  int get unreadChats {
    final held = heldIds;
    return chats.where((c) => c.unread > 0 && !held.contains(c.id)).length;
  }
}

/// The networks, as the app holds them.
class Inbox {
  Inbox._(this.networks);

  static Inbox? _instance;
  // Bluesky is built and tested, and offered later.
  // Mastodon is built and tested, and offered later too.
  // Signal through mautrix-signal, offered from
  // 0.7.40 (2026-11-16: "Add it to a release it's okay as long as our app bundle stays under 200mb").
  // Matrix through mautrix-go, encryption included.
  // WhatsApp through whatsmeow, linked as WhatsApp Web is: its sign-in and Settings say WhatsApp may ban accounts on
  // unofficial apps. Microsoft Teams over Microsoft Graph: "Not in this build" until it is built with a Microsoft app
  // id (GHOST_TEAMS_CLIENT_ID). Google Chat the same, until
  // built with a Google app id (GHOST_GCHAT_CLIENT_ID and _SECRET).
  // Messenger, Instagram and LinkedIn through account helpers: LinkedIn ended the browser's session whenever the
  // helper used it. Its sign-in is deleted from the
  // device as the networks start ([start]); its source stays in native/bridges/linkedin, carried by no build.
  // None in a browser (lib/web): each needs a helper program, a library in C or sockets of its own, which a page
  // hasn't, and four of them could not even be made there (dart:io's HttpClient throws as it is constructed).
  // None in the App Store build either (lib/store_build.dart; docs/app-store.md): most sign in as the network's own
  // website or app does, which those networks forbid, and the rest need a helper program or a library the iPhone
  // build doesn't carry. Uplink's own chats, groups, circles and calls are the App Store app.
  static Inbox get instance => _instance ??= Inbox._(kIsWeb || StoreBuild.on ? const [] : [
        Telegram(),
        Bluesky(soon: true),
        Mastodon(soon: true),
        Signal(),
        WhatsApp(),
        Matrix(),
        TeamsBridge(),
        GoogleChatBridge(),
        AccountHelper(messengerService),
        AccountHelper(instagramService),
        AccountHelper(discordService),
        AccountHelper(xService),
        AccountHelper(slackService),
      ]);

  /// Stand-ins for a test of a screen; null puts the app's own back.
  @visibleForTesting
  static set instance(Inbox? i) => _instance = i;

  @visibleForTesting
  static Inbox of(List<InboxNetwork> networks) => Inbox._(networks);

  final List<InboxNetwork> networks;

  /// The network whose [InboxNetwork.id] is [id]; null for none.
  InboxNetwork? named(String id) {
    for (final n in networks) {
      if (n.id == id) return n;
    }
    // One person's chats put together (lib/inbox/merged_chats.dart): never listed among the networks, found by its id.
    if (id == MergedChats.networkId) return MergedChats.instance;
    // The Claude chat (lib/claude/claude_network.dart), the same.
    if (id == ClaudeNetwork.networkId) return ClaudeNetwork.instance;
    if (id == 'codex') return ClaudeNetwork.codex;
    if (id == 'local') return ClaudeNetwork.local;
    return null;
  }

  /// Told whenever anyone's presence changes on any network. One thing for as long as these are the networks (they
  /// are the same from when this is made): a new one at each asking had every face leave and join every network's
  /// presence each time it was built.
  late final Listenable presenceChanges = Listenable.merge([for (final n in networks) n.presenceChanges, ClaudeNetwork.presence]);

  /// The presence of whoever [address] names: `<network>:<id>` (a chat or person on that network), or a phone number,
  /// looked for on every network signed in. Online anywhere wins; else the latest seen.
  InboxPresence? presenceOfAddress(String address) {
    final colon = address.indexOf(':');
    if (colon > 0) {
      final n = named(address.substring(0, colon));
      if (n != null) return n.state == InboxState.ready ? n.presenceOf(address.substring(colon + 1)) : null;
    }
    final digits = address.replaceAll(_notDigit, '');
    if (digits.length < 7) return null;
    InboxPresence? best;
    for (final n in ready) {
      final p = n.presenceOfNumber(digits);
      if (p == null) continue;
      if (p.online) return p;
      if (best == null || (p.lastSeen != null && (best.lastSeen == null || p.lastSeen!.isAfter(best.lastSeen!)))) best = p;
    }
    return best;
  }

  static final _notDigit = RegExp(r'\D');

  /// The networks signed in, whose chats the list shows.
  List<InboxNetwork> get ready => [for (final n in networks) if (!n.soon && n.state == InboxState.ready) n];

  /// Told whenever any network changes. The same object each time it is asked for, so what listens to it from a
  /// build is not made to leave every network and listen again at each one (the sixth performance audit, shell4); made
  /// anew only where the helper store is another, as a test's is.
  Listenable get changes {
    final store = HelperStore.instance;
    if (!identical(store, _changesWith)) {
      _changesWith = store;
      _changes = Listenable.merge([...networks, store]);
    }
    return _changes!;
  }

  Listenable? _changes;
  HelperStore? _changesWith;

  /// Starts every network that is to start. Each has its choices from the first moment and starts on its own: a
  /// network slow to start (no connection, a helper that doesn't answer) once held up every one after it, and until
  /// its turn came a later one had no choices to read its switch from — so it showed as switched off, in Settings and
  /// in the Marketplace, and couldn't be switched on.
  Future<void> start(AppState app, {Duration launchSpacing = Duration.zero, Duration launchDelay = Duration.zero}) async {
    for (final n in networks) {
      if (!n.soon) n.listStore = app;
    }
    // LinkedIn is no longer a network here: what it kept on this device (the sign-in, its chats) goes.
    if (identical(this, _instance) && app.choice('inbox_on_linkedin', '').isNotEmpty) {
      app.set('inbox_on_linkedin', '');
      unawaited(AccountHelper.forget(linkedInService));
    }
    // Only enabled networks take a slot. No adapter waits for another to connect.
    var slot = 0;
    Duration stagger() => launchDelay + launchSpacing * (slot++).clamp(0, 4);
    await Future.wait([for (final n in networks) if (!n.soon) _startOne(n, app, stagger)]);
  }

  /// Starts one network where its switch allows, and settles a switch never set.
  Future<void> _startOne(InboxNetwork n, AppState app, Duration Function() stagger) async {
    await n.clearLeft(app);
    final key = 'inbox_on_${n.id}';
    final unset = !n.official && app.choice(key, '').isEmpty;
    if (!n.official && app.choice(key, '') == 'off') return;
    // A stored session predates connection switches. Never probe or launch
    // an adapter to discover one. Re-read the switch after async disk I/O.
    if (unset && n.helperName != null) {
      final kept = await n.keptHere(app);
      if (app.choice(key, '').isNotEmpty) return;
      if (!kept) {
        app.set(key, 'off');
        return;
      }
      app.set(key, 'on');
    }
    final delay = stagger();
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
      if (n.listStore != app || _stops.containsKey(n) || (!n.official && app.choice(key, '') == 'off')) return;
      if (n.state == InboxState.ready || n.state == InboxState.signingIn) return;
    }
    await _launch(n, app);
    if (unset && app.choice(key, '').isEmpty) app.set(key, (n.state == InboxState.ready || n.state == InboxState.signingIn) ? 'on' : 'off');
  }

  final _launches = <InboxNetwork, Future<void>>{};
  final _stops = <InboxNetwork, Future<void>>{};

  Future<void> _launch(InboxNetwork n, AppState app) => _launches[n] ??=
      _start(n, app).whenComplete(() { _launches.remove(n); });

  Future<void> _start(InboxNetwork n, AppState app) async {
    try {
      await n.start(app);
    } catch (e) {
      debugPrint('inbox: ${n.id} did not start: $e');
    }
  }

  /// Where it is kept that the person switched network [id] off ([disable]), apart from the switch itself: the switch
  /// is also settled off by the app, at a device's first start, for every network it finds no session of ([_startOne]),
  /// and a sign-in synced from another device must not take that for the person's choice (lib/inbox/curl_sync.dart).
  static String offByHandKey(String id) => 'inbox_off_$id';

  /// Switches a plugin network on and starts it, so it can be signed in to.
  Future<void> enable(InboxNetwork n) async {
    final store = n.listStore;
    if (n.soon || store == null) return;
    if (_stops.containsKey(n)) await _stops[n];
    store.set('inbox_on_${n.id}', 'on');
    store.set(offByHandKey(n.id), '');
    await _launch(n, store);
    notifyChange();
  }

  /// Cancel any fetch before signing out. A reconnect waits for deletion.
  Future<void> disable(InboxNetwork n) =>
      _stops[n] ??= _disconnect(n).whenComplete(() { _stops.remove(n); });

  Future<void> _disconnect(InboxNetwork n) async {
    if (n.helperName != null) HelperStore.instance.cancel(n.helperName!);
    await _launches[n];
    final store = n.listStore;
    if (n.state == InboxState.ready || n.state == InboxState.signingIn) {
      await n.signOut();
    } else if (n is HelperWatch && store != null && await n.keptHere(store)) {
      // One whose helper wouldn't start shows as signed out, and what it was signed in with is still here. Only this
      // device's: the account's other devices keep theirs.
      await (n is AccountHelper ? n.signOut(shared: false) : n.signOut());
    }
    if (n is OfficeBridge) {
      if (store!=null && await n.keptHere(store)) await n.signOut();
      n.disconnect();
    }
    n.listStore?.set('inbox_on_${n.id}', 'off');
    n.listStore?.set(offByHandKey(n.id), 'hand');
    try {
      await n.releaseRuntime();
    } finally {
      if (n.helperName != null) await HelperStore.instance.forget(n.helperName!);
    }
    notifyChange();
  }

  /// A network was switched on or off: [switches] ticks, and the Marketplace is told.
  void notifyChange() {
    _change.value++;
    // The Marketplace draws these switches too (lib/plugins/networks.dart): a word in the plugins' choices redraws it.
    networks.map((n) => n.listStore).nonNulls.firstOrNull?.set('plugins_switched', '${DateTime.now().microsecondsSinceEpoch}');
  }
  final ValueNotifier<int> _change = ValueNotifier(0);
  ValueListenable<int> get switches => _change;

  /// Official networks, then plugins the person switched on.
  List<InboxNetwork> get official => [for (final n in networks) if (n.official) n];
  List<InboxNetwork> get plugins => [for (final n in networks) if (!n.official) n];
}

/// The finished messages of the chats being read, handed out again until [InboxNetwork.touch] drops them.
///
/// At most [_most] messages, so an account's whole history is not held a second time. Once that many are held, one more
/// chat is made anew at each reading and those held stay: a reader that goes over more chats than fit finds the ones
/// that did each time round, where dropping the one read longest ago for the next would leave it none. A chat read
/// twice running (the one that is open) is held whatever has to go for it.
class _KeptMessages {
  static const _most = 8000;

  // By chat, the one read longest ago first.
  final _lists = <String, List<InboxMessage>>{};
  int count = 0;
  String? _last;

  List<InboxMessage> of(String chat, List<InboxMessage> Function() make) {
    final again = chat == _last;
    _last = chat;
    final had = _lists.remove(chat);
    if (had != null) return _lists[chat] = had;
    final made = List<InboxMessage>.unmodifiable(make());
    if (made.isEmpty || (!again && count + made.length > _most)) return made;
    while (_lists.isNotEmpty && count + made.length > _most) {
      drop(_lists.keys.first);
    }
    count += made.length;
    return _lists[chat] = made;
  }

  void drop(String chat) => count -= _lists.remove(chat)?.length ?? 0;

  List<String> showing(int fileId) => [
    for (final e in _lists.entries)
      if (e.value.any((m) => m.media.any((a) => a.fileId == fileId))) e.key,
  ];

  void clear() {
    _lists.clear();
    count = 0;
  }
}

class _ChatChanges extends ChangeNotifier {
  _ChatChanges(this.network, this.id);
  final InboxNetwork network;
  final String id;

  void _changed() {
    final target = network._notifyingChat;
    if (target == null || target == id) notifyListeners();
  }

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) network.addListener(_changed);
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    final listening = hasListeners;
    super.removeListener(listener);
    if (listening && !hasListeners) network.removeListener(_changed);
  }
}
