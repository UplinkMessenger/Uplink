import '../chat/hidden_chats.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' show linkedListIndices, linkedBlockWrites, inboxListKey, LinkedGroupChange, linkedNoChange, linkedPersonal, linkedLocalDirectory, LocalConversation, linkedContactAllowed, linkedExistingDirect,
    linkedWantsHelper, linkedEnabled, linkedCanConnect, linkedSwitch, HelpAnswer, signInAnswer, LinkedBlocks, linkedExcluded, linkedList, linkedListSet, linkedBlockedPeople, linkedKeepBlock, linkedTakeBlocks, linkedAcceptsLookup, linkedUnreadCount,
    linkedDisappearingTimers, linkedPresenceAge, linkedDirectoryHidden, linkedDirectoryMatches, linkedQueryAllowed, linkedIsPinned;

import '../app_state.dart';
import '../chat/kept_lists.dart';
import 'helper_store.dart';
import 'inbox_models.dart';

export 'inbox_models.dart';

/// Whether the person is online in Uplink: the app in use and their status Online or Busy (lib/net/net.dart sets it
/// with setAway and setMode). Networks that can show them online too follow it (Slack: HelperService.sharesPresence).
final ValueNotifier<bool> onlineInUplink = ValueNotifier<bool>(true);

/// Direct messages from other networks, read and answered in Uplink. docs/app/other-apps-dms.md says why these two: each
/// offers a real client API, read and write, that a
/// third-party app may use. Every network runs on this device and talks to its own servers: nothing about it goes
/// through ghost-sms.com.
///
/// A network is one of [InboxNetwork]; the list shows each signed-in one as a tab of its own (lib/ui/chat/conversations.dart)
/// and its chats open in lib/ui/inbox/inbox_ui.dart.

// --- whether a network still answers

/// What a network says when asked whether its service still answers ([InboxNetwork.ping]).
@immutable
class LinkAnswer {
  const LinkAnswer({required this.connected, required this.answered, this.heard, this.took, this.held, this.phoneIdle = false, this.out = const []});

  /// As a helper answers `ping` (native/bridges/ACCOUNT_HELPERS.md); [status] is what one from before `ping` says.
  factory LinkAnswer.of(Map<Object?, Object?> m, {bool status = false}) => LinkAnswer.fromCore(signInAnswer(jsonEncode(m), status));

  factory LinkAnswer.fromCore(HelpAnswer a) => LinkAnswer(
        connected: a.connected,
        answered: a.answered,
        heard: a.heard == null ? null : DateTime.fromMillisecondsSinceEpoch(a.heard!),
        took: a.took == null ? null : Duration(milliseconds: a.took!),
        held: a.held,
        phoneIdle: a.phoneIdle,
        out: a.out,
      );

  HelpAnswer get value => (
        connected: connected,
        answered: answered,
        heard: heard?.millisecondsSinceEpoch,
        took: took?.inMilliseconds,
        held: held,
        phoneIdle: phoneIdle,
        out: out,
      );

  /// The live connection is up; the service answered lately, by any road.
  final bool connected, answered;

  /// When the service last answered, and how long it took to, where either is known.
  final DateTime? heard;
  final Duration? took;

  /// Why the service will not have this device for now, in its words; null where it will.
  final String? held;

  /// The network says that its app on the phone has not been opened in a long while, after which it lets this go.
  final bool phoneIdle;

  /// The workspaces that are not connected, by id, for a network that has several.
  final List<String> out;
}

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

  LinkedGroupChange get value => (
    title: title, description: description, picture: photo, timer: timer, add: add, remove: remove, admin: admin, unadmin: unadmin,
    adminsWrite: announcementsOnly, adminsEdit: editInfoAdminsOnly, adminsAdd: addPeopleAdminsOnly, leave: leave,
  );

  bool get isEmpty => linkedNoChange(value);

}

/// The timers disappearing messages offer, as Signal's and Telegram's apps do: seconds and their words.
final disappearingTimers = List<(int, String)>.unmodifiable([
  for (final timer in linkedDisappearingTimers())
    (timer.seconds, switch (timer.unit) {
      .off => 'Off',
      .seconds => '${timer.count} seconds',
      .minutes => '${timer.count} minutes',
      .hours => timer.count == 1 ? '1 hour' : '${timer.count} hours',
      .days => timer.count == 1 ? '1 day' : '${timer.count} days',
      .weeks => timer.count == 1 ? '1 week' : '${timer.count} weeks',
    }),
]);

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
    final seen = lastSeen;
    final age = linkedPresenceAge(
      busy: busy, online: online, away: away, rough: rough != null,
      elapsed: seen == null ? null : (now ?? DateTime.now()).difference(seen).inMicroseconds,
    );
    if (age == null) return null;
    return switch (age.status) {
      .busy => 'busy',
      .online => 'online',
      .away => 'away',
      .justNow => 'last seen just now',
      .minutes => 'last seen ${age.count} min ago',
      .hours => 'last seen ${age.count} h ago',
      .days => 'last seen ${age.count} d ago',
      .longAgo => 'last seen a long time ago',
      .rough => 'last seen $rough',
    };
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

  /// Whether [messagesOf] has them now. Where the core keeps them it has a chat's only once it was first asked for them.
  bool holds(String chatId) => true;

  /// The [newest] of them, or all, once they are here: for what looks into chats that nobody opened.
  Future<List<InboxMessage>> heldMessages(String chatId, {int? newest}) async => messagesOf(chatId);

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
  /// (docs/reports/performance-audit.md, finding 2).
  List<InboxChat> get shownChats {
    final rows = availableChats;
    final hidden = HiddenChats.instance;
    if (hidden.isEmpty) return rows;
    if (_publicSource == rows && _publicRevision == hidden.revision) return _publicRows;
    _publicSource = rows;
    _publicRevision = hidden.revision;
    return _publicRows = rows.where((c) => !hidden.hidesChat(c.network, c.id)).toList();
  }

  List<InboxChat>? _publicSource;
  List<InboxChat> _publicRows = const [];
  int _publicRevision = -1;

  /// Linked chats still need their underlying sources inside an unlocked view.
  List<InboxChat> get availableChats {
    final held = heldIds;
    final key = '$stamp|${_raw('archived')}|${_raw('deleted')}|${_raw('blocked')}|${identityHashCode(held)}';
    if (key == _shownKey && _shown != null) return _shown!;
    final gone = linkedExcluded(archived: _raw('archived'), deleted: _raw('deleted'), blocked: _raw('blocked'), held: held.toList());
    _shownKey = key;
    return _shown = _rows(chats, gone, (c) => c.id);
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
  bool personalCheckTarget(String chatId) => linkedPersonal(id);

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
    return _archivedList = kept.isEmpty ? const [] : _rows(chats, kept.toList(), (c) => c.id, only: true);
  }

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

  /// Something [chatId]'s messages or its row are made from changed; or, with no chat named, something that may show in
  /// any of them (a name learned, a file brought down): [stampFor] moves. Every notification does this by itself.
  @protected
  void touch([String? chatId]) {
    _changes++;
    if (chatId == null) {
      _own.clear();
      _wide = _changes;
    } else {
      _own[chatId] = _changes;
    }
  }

  bool _aside = false;

  /// Lets [tell] notify of what is in no message and no row (someone typing), or of what has been [touch]ed already:
  /// everyone is told, and what was made of the rest stays.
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
  List<({String id, String name})> get blockedPeople => [
    for (final person in linkedBlockedPeople(_blocks)) (id: person.chat, name: person.name),
  ];

  LinkedBlocks get _blocks => (who: _raw('blocked'), names: _raw('blocked_names'), seen: _raw('blocked_seen'));

  void _saveBlocks(LinkedBlocks next, {bool fromNetwork = false}) {
    final store = listStore;
    if (store == null) return;
    for (final write in linkedBlockWrites(network: id, old: _blocks, next: next, remote: fromNetwork)) {
      if (write.local) {
        store.keep(write.key, write.value);
      } else {
        store.set(write.key, write.value);
      }
      if (write.redraw) KeptLists.instance.changed();
    }
  }

  /// Update the local list after the service accepts the change. A refusal leaves it untouched.
  Future<void> block(String chatId, {required String name, bool on = true}) async {
    keepBlocked(chatId, name: name, on: on);
    notifyListeners();
  }

  /// Uplink's list alone: [chatId] in it or out, with the name to show.
  void keepBlocked(String chatId, {String? name, bool on = true}) {
    _saveBlocks(linkedKeepBlock(kept: _blocks, person: (chat: chatId, name: name ?? ''), on: on));
  }

  /// Makes Uplink's list the network's own as it is now, [there]: each blocked person with their name. [whole]: whether
  /// it says all of them.
  ///
  /// One who isn't in it is unblocked only where the network had them in it before, as this device saw: then they were
  /// unblocked in the network's own app. A device that has only now signed in may be told of nobody yet, and took
  /// everyone out of Uplink's list; that list is the account's, and they were unblocked on its other devices too.
  @protected
  void takeBlocked(Map<String, String> there, {bool whole = true}) {
    _saveBlocks(linkedTakeBlocks(
      kept: _blocks, people: [for (final e in there.entries) (chat: e.key, name: e.value)], whole: whole,
    ), fromNetwork: true);
    notifyListeners();
  }

  /// Brings the network's own blocked list into Uplink's (someone blocked in the network's app shows here too). Nothing
  /// where the network keeps none.
  Future<void> refreshBlocked() async {}

  /// This account's own contacts on the network, once signed in; none where it keeps none.
  List<InboxContact> get contacts => const [];

  /// Whether the person of [chatId] is among [contacts]. A network with contacts answers without making that list, by
  /// the test the list itself is filtered with: the Human check goes by this ([HumanCheck.candidate]).
  bool hasContact(String chatId) => contacts.any((k) => k.id == chatId);

  /// How often a network has made that whole list, counted in a test (test/inbox/perf_audit6_inbox4_test.dart).
  static int debugContactLists = 0;

  /// People we can message. Keep this separate from [contacts], which also
  /// determines whether an incoming message is from a stranger.
  List<InboxContact> get directory {
    if (!linkedQueryAllowed(state, true)) return const [];
    final saved = contacts, rows = chats;
    final direct = [for (final c in rows) directContact(c)];
    final order = linkedLocalDirectory(
      contacts: [for (final c in saved) c.id],
      chats: [for (final (i, c) in rows.indexed) _conversation(c, direct[i])],
      hidden: hiddenFromDirectory.toList(),
    );
    final all = [...saved, ...direct];
    return [for (final i in order) all[i]!];
  }

  static LocalConversation _conversation(InboxChat c, InboxContact? direct) =>
      (id: c.id, target: direct?.id, group: c.group, service: c.service, stranger: c.stranger, cold: c.cold);

  @protected
  bool mayOpenContact(InboxContact c) =>
      linkedContactAllowed(view: state, network: id, source: c.network, hidden: hiddenFromDirectory.contains(c.id));

  Set<String> get hiddenFromDirectory =>
      linkedDirectoryHidden(deleted: _raw('deleted'), blocked: _raw('blocked'), held: heldIds.toList()).toSet();

  /// For networks without an address book, a direct chat is itself the route.
  InboxContact? directContact(InboxChat chat) => InboxContact(network: id, id: chat.id, name: chat.title, avatar: chat.avatar);

  /// The chat with [contact], made where there is none yet; its id, or null where it can't be.
  Future<String?> chatWith(InboxContact contact) async {
    if (!mayOpenContact(contact)) return null;
    final chat = chatById(contact.id);
    if (chat == null) return null;
    final direct = directContact(chat);
    return linkedExistingDirect(_conversation(chat, direct), direct?.key == contact.key);
  }

  /// The people here that [query] finds, to start a chat with (GMFB-61, Matt, Android 0.12.25: "I'd like to be able to
  /// lookup contacts from connected platforms to start new chats for example slack or telegram"): those of
  /// [directory] whose name, handle or number has it. A network whose service can be asked for more asks it too.
  Future<List<InboxContact>> findPeople(String query) async {
    final all = directory;
    final matches = linkedDirectoryMatches([for (final c in all) (name: c.name, handle: c.handle, number: c.number)], query);
    return [for (final index in matches) all[index]];
  }

  /// A separate, explicit action. Unlike [findPeople], this can disclose the
  /// search string to the service. Never call this while typing.
  String? get lookupHint => null;

  /// A non-empty list asks the user to choose a particular server.
  Map<String, String> get lookupScopes => const {};
  bool acceptsLookup(String query) => linkedAcceptsLookup(query);
  Future<List<InboxContact>> lookupPeople(String query, {String? scope}) async => const [];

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
  bool isPinned(InboxChat chat) => linkedIsPinned(chat.pinned, localList('pinned').contains(chat.id));

  /// Whether [message] can be deleted for everyone in the chat, not only for this account.
  bool canDeleteForEveryone(String chatId, InboxMessage message) => false;

  /// Deletes [messageId] in [chatId]: for this account, or for everyone where [forEveryone] and allowed.
  Future<void> deleteMessage(String chatId, String messageId, {bool forEveryone = false}) async {
    setLocal('deleted_msg_$chatId', messageId, true);
    notifyListeners();
  }

  /// [chatId]'s messages without those Uplink's own list leaves out.
  List<InboxMessage> shownMessages(String chatId) => _kept(chatId, messagesOf(chatId));

  /// The same of [heldMessages].
  Future<List<InboxMessage>> shownOnceHeld(String chatId, {int? newest}) async => _kept(chatId, await heldMessages(chatId, newest: newest));

  List<InboxMessage> _kept(String chatId, List<InboxMessage> all) {
    final gone = localList('deleted_msg_$chatId');
    return gone.isEmpty ? all : _rows(all, gone.toList(), (m) => m.id);
  }

  static List<T> _rows<T>(List<T> rows, List<String> ids, String Function(T) key, {bool only = false}) {
    if (ids.isEmpty && !only) return rows;
    final order = linkedListIndices(ids: rows.map(key).toList(), chosen: ids, only: only);
    return [for (final i in order) rows[i]];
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
    final set = Set<String>.unmodifiable(linkedList(raw));
    _lists[what] = (raw, set);
    return set;
  }

  /// The list [what] as it is kept: one string in the app's choices.
  String _raw(String what) => listStore?.choice(inboxListKey(id, what), '') ?? '';

  /// Each list as last split, with the string it was split from: the same set is handed back until the string changes.
  final Map<String, (String, Set<String>)> _lists = {};

  /// Puts [item] in the list [what], or takes it out, and saves. The items are kept as one string, joined by the unit
  /// separator (U+001F), which no id holds.
  void setLocal(String what, String item, bool on) {
    listStore?.set(inboxListKey(id, what), linkedListSet(kept: _raw(what), item: item, on: on));
    KeptLists.instance.changed();
  }

  /// The chat opened in the app: kept fresh more often while it is shown. Null when none is.
  set watching(String? chatId);

  /// Starts what was signed in before, if anything.
  Future<void> start(AppState app);

  // --- whether its service still answers (lib/inbox/connection_check.dart) -------------------------------------------

  /// Whether it can say how its connection stands ([ping]).
  bool get canPing => false;

  /// Asks whether the service still answers; [now] where the person asked. Throws where nothing could be asked.
  Future<LinkAnswer?> ping({bool now = false}) async => null;

  /// Begins the connection afresh, the sign-in kept: asked for where it has been down a good while. False where it was
  /// not, for now or at all: something under way would have ended with it.
  Future<bool> reconnect() async => false;

  /// The device slept: the connection from before it is likely dead, though nothing has said so.
  Future<void> afterSleep() async {}

  /// Signs out and forgets everything kept for it on this device.
  Future<void> signOut();

  /// Shown in Settings as "Coming soon", and never started: not offered yet.
  bool get soon => false;

  /// An official Uplink connection, shown first in Settings › Connections and always started. None is since
  /// 2026-12-11: Telegram and Signal were, and are plugins like the rest now, opt-in, off until
  /// switched on, and not started until then. What a switch of theirs never set comes to is settled by `Inbox.start`.
  bool get official => false;

  /// The helper program or library this network runs on, where a computer fetches it rather than carrying it
  /// (lib/inbox/helper_store.dart): 'signal', 'tdjson'. Null where it needs none.
  String? get helperName => null;

  /// Its helper is not on this computer yet and would be fetched first: switching it on downloads it.
  bool get wanting {
    final helper = helperName;
    final view = state, offered = helper != null && HelperStore.instance.offers(helper);
    return _wanted[(view, offered)] ??= linkedWantsHelper(view, offered);
  }

  // A card asks the same questions for its label, hint and actions. Re-read
  // live inputs (including overrides) but reuse the finite Rust answers.
  static final _wanted = <(InboxState, bool), bool>{};
  static final _connections = <(bool, bool, InboxState, bool, bool), bool>{};

  /// Its helper keeps ending on this device (lib/inbox/helper_watch.dart): [error] says so, signed in or not.
  bool get troubled => false;

  /// The part of its helper in hand while it is being fetched, 0 to 1; null where nothing is.
  double? get fetching => helperName == null ? null : HelperStore.instance.progress(helperName!);

  /// Whether this device keeps anything of it from before (a sign-in, its chats): asked before its helper is fetched
  /// for a switch nobody set, so nothing is downloaded for a network never used here (`Inbox.start`).
  Future<bool> keptHere(AppState app) async => false;

  /// Clears what an earlier sign-out left on this device, as the app starts, where nothing is started to do it: a network
  /// switched off, or one that needs no helper (`Inbox.start`).
  Future<void> clearLeft(AppState app) async {}

  /// Stop the process on disconnect even when sign-in was never completed.
  Future<void> releaseRuntime() async {}

  bool get canConnect {
    final inputs = (soon, enabled, state, wanting, fetching != null);
    return _connections[inputs] ??= linkedCanConnect(
      soon: inputs.$1, enabled: inputs.$2, view: inputs.$3, wanting: inputs.$4, fetching: inputs.$5,
    );
  }

  /// Whether this plugin network is switched on (Settings › Connections › Plugins, kept per network). Official ones are
  /// always on. An unset switch reads as off; `Inbox.start` settles it once on upgrade, keeping a network already
  /// signed in.
  bool get enabled {
    final app = listStore;
    if (app != null && _switchFor != id) {
      _switchKey = linkedSwitch(id, true).key;
      _switchFor = id;
    }
    final choice = app?.choice(_switchKey, '') ?? '';
    final view = state, builtIn = official;
    final last = _enabled;
    if (last != null && last.view == view && last.official == builtIn && last.choice == choice) return last.on;
    final on = linkedEnabled(official: builtIn, view: view, choice: choice);
    _enabled = (view: view, official: builtIn, choice: choice, on: on);
    return on;
  }

  String? _switchFor;
  late String _switchKey;
  ({InboxState view, bool official, String choice, bool on})? _enabled;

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

  /// Tells the network this account is typing in [chatId]; nothing where it has no typing signal.
  Future<void> typing(String chatId) async {}

  /// Who else is typing in [chatId] now, by name; empty where none or unsupported.
  List<String> typingIn(String chatId) => const [];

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
  /// (lib/ui/inbox/group_members.dart).
  bool get listsGroupMembers => false;

  /// Makes [change] to the group [chatId] on the network itself, where everyone in it sees it, and answers with the
  /// group as it then is (null once you have left). Throws with the network's reason where it refuses.
  Future<GroupDetails?> changeGroup(String chatId, GroupChange change) => Future.error(UnsupportedError('$name groups can\'t be changed from here'));

  /// The picture of the person the network calls [user], as [InboxContact.avatar] is, where it is held on this device; null
  /// for none. Asked by every line of a group's chat as it is drawn (lib/ui/chat/flat_line.dart), so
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
    return countUnread(chats, held);
  }

  @protected
  int countUnread(List<InboxChat> rows, Set<String> held) {
    final hidden = HiddenChats.instance;
    final visible = hidden.isEmpty ? rows : rows.where((c) => !hidden.hidesChat(c.network, c.id)).toList();
    return linkedUnreadCount(ids: [for (final c in visible) c.id], unread: [for (final c in visible) c.unread], held: held.toList());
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
