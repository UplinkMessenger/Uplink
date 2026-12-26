import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_core.dart';
import '../chat/dm_reply.dart';
import '../chat/notes_to_self.dart';
import '../friends/buddies.dart';
import '../friends/friends.dart';
import '../sms.dart';
import 'friend_directory.dart';

/// Conversations with friends by username, since no store of a phone's has room for someone with no number: on an iPhone
/// of its own as all its conversations (StandaloneCalls), and on an Android phone beside its texts (OverlayCalls).
///
/// The core keeps them and has every rule of theirs (native/core/src/chats). Here is what the app's calls ask of it, in
/// the shapes a phone answers in, and the list as it is now, so that what only looks at it need not wait.
///
/// Each friend is a conversation addressed `@username` ([FriendDirectory.addressOf]). [Friends] carries what is written by
/// the routes as it does for a phone-number friend, and keeps it here. Ids are made from [base] up, so a phone's own
/// conversations and rows, numbered from 1, never meet them.
class UsernameChats {
  /// [onRead] is told when a conversation is read on this device, with what it is now read up to: the account's other
  /// devices are told in turn (Friends.noteRead). Never for a mark that came from one of them.
  UsernameChats({this.base = 0, required List<Buddy> Function() buddies, void Function(String address, int at)? onRead, bool photos = false, this.notes})
    : friends = FriendDirectory(buddies, photos: photos) {
    seat.onRead = onRead;
  }

  /// The core they are in, with what else this device keeps there.
  final seat = AppCore();

  /// The app's own, once its conversations are read: what the account's devices are told of is in this one.
  static UsernameChats? app;

  /// Who the conversations are with.
  final FriendDirectory friends;

  /// Whether Notes to self (GMFB-88) are kept here now: on a device with an Uplink account, which is what keeps them
  /// and copies them to its other devices. None given (a test's store), never.
  final bool Function()? notes;

  /// Where conversation and row ids start: 0 on an iPhone, which has no others; high on a phone.
  final int base;

  /// Told when the person says something of a conversation: pinned, muted, archived.
  void Function()? onMarked;

  core.CorePart? _part;
  core.Core get _chats => _part == null ? throw StateError('The conversations are not open yet') : seat.running;

  /// Opens what is kept in the database at [file]; where none is given, what is kept in [blocks], a browser's way, each
  /// changed one given to [keepBlock]. [marks] is what was last given to [keepMarks].
  ///
  /// The file [oldForm] has them as an older version of the app keeps them, for one that is put back to find; what such a
  /// version leaves there is taken in again. So is [record], which it left somewhere else; [unreadable] is told where that
  /// makes no sense.
  ///
  /// Throws [core.CoreRefusal] where the file can't be opened just now. It is tried again as something is asked of them.
  Future<void> open({
    String? file,
    Map<String, Uint8List> blocks = const {},
    void Function(String name, Uint8List? bytes)? keepBlock,
    String marks = '',
    void Function(String marks)? keepMarks,
    String? oldForm,
    Uint8List? record,
    Future<void> Function()? unreadable,
  }) async {
    await close();
    _byId.clear();
    _rev = 0;
    _open = -1;
    this.marks = _read(marks);
    _notesTold = false;
    Future<bool>? begun;
    seat.running.add(
      _part = core.CorePart(
        kept: {_marksName: marks},
        keep: (_, value) {
          this.marks = _read(value);
          keepMarks?.call(value);
          onMarked?.call();
        },
        blocks: blocks,
        keepBlock: keepBlock,
        begin: (core) {
          begun = core.chatsBegin(file: file, oldForm: oldForm, base: base, record: record, again: begun != null)..ignore();
          _tellFriends(core);
          if (_notesTold) core.chatsNotes(true).ignore();
          if (_open != -1) core.chatOpen(_open).ignore();
        },
      ),
    );
    _watch = _chats.chats().listen(_show);
    final read = await begun!;
    record = null;
    if (!read) await unreadable?.call();
    // Asked after the list was, so that is here once this is done.
    await _chats.chatsNotes(_notesTold = notes?.call() ?? false);
  }

  static const _marksName = 'chat_marks';

  /// Lets go of what is open.
  Future<void> close() async {
    _isOpen = false;
    unawaited(_watch?.cancel());
    _watch = null;
    if (_part case final part?) {
      _part = null;
      seat.running.remove(part);
      // One that failed has let go of them.
      await seat.running.chatsEnd().catchError((_) {});
    }
  }

  /// Keeps all of them as an older version does, where that was not done for a while or something was deleted since.
  Future<void> keepOldForm({Duration after = const Duration(hours: 1)}) => _chats.chatsKeepOldForm(after.inMilliseconds);

  /// All that was asked of them is done, and what was deleted is gone.
  Future<void> settled() async {
    if (_part != null) await keepOldForm(after: const Duration(days: 36500)).catchError((_) {});
  }

  /// All of them in that same form, for another device.
  Future<Uint8List> oldForm() => _chats.chatsExport();

  // --- the list as it is ---------------------------------------------------------------------------------------------

  StreamSubscription<core.ChatList>? _watch;
  final _byId = <int, core.ChatLine>{};
  int _rev = 0;

  /// Whether they are open: one that could not be opened has never said what there is.
  bool get isOpen => _isOpen;
  bool _isOpen = false;

  /// Takes what changed, and tells the screens which conversation it was, as the phone does for its own (-1: the list).
  void _show(core.ChatList list) {
    final had = {for (final chat in list.chats) chat.id: _byId[chat.id]?.rev ?? 0}, rev = _rev;
    if (list.whole) _byId.clear();
    _isOpen = true;
    list.gone.forEach(_byId.remove);
    for (final chat in list.chats) {
      _byId[chat.id] = chat;
    }
    _rev = list.rev;
    for (final chat in list.chats) {
      if (chat.rev != had[chat.id]) Sms.instance.changes.add(chat.id);
    }
    if (list.rev != rev) Sms.instance.changes.add(-1);
  }

  /// Every conversation kept here.
  Iterable<core.ChatLine> get all => _byId.values;
  core.ChatLine? operator [](int thread) => _byId[thread];

  /// The conversation with [address], where there is one.
  core.ChatLine? withAddress(String address) {
    final name = address.toLowerCase();
    return all.where((chat) => chat.address.toLowerCase() == name).firstOrNull;
  }

  /// Whether a conversation is one of these, not the phone's own.
  bool ownsThread(int id) => _byId.containsKey(id);

  bool _notesTold = false;

  /// While the core is being told whether notes are kept here.
  Future<void>? _telling;

  /// The core has been told whether notes are kept here, which goes by who is signed in.
  Future<void> _told() async {
    final here = notes?.call() ?? false;
    if (here != _notesTold) _telling = _chats.chatsNotes(_notesTold = here).catchError((_) {});
    if (_telling case final telling?) {
      await telling;
      if (_telling == telling) _telling = null;
    }
  }

  /// The conversations shown (those with something in them), newest first. Notes to self (GMFB-88) are always there, empty
  /// or not.
  Future<List<core.ChatLine>> sorted({bool archived = false}) async {
    await _told();
    return [
      for (final chat in all)
        if (chat.archived == archived && (chat.last != null || chat.draft != null || (_notesTold && isNotes(chat.address)))) chat,
    ]..sort((a, b) => _at(b).compareTo(_at(a)));
  }

  /// When a conversation last had something written in it, or was made: what the list is sorted by.
  int _at(core.ChatLine chat) => chat.last?.at ?? chat.made;

  /// A row of the conversation list, in the shape the phone's own conversations have.
  Map<String, Object?> conversation(core.ChatLine chat) {
    final last = chat.last, now = DateTime.now().millisecondsSinceEpoch, at = _at(chat);
    final said = last == null ? '' : dmReplyShown(last.body);
    return {
      'id': chat.id,
      // Never later than now: a friend whose clock runs ahead wrote "tomorrow", and their conversation would stand over
      // everything that is said until then.
      'date': at > now ? now : at,
      'people': [friends.person(chat.address)],
      // A reply (GMFB-93) by its answer; notes by their words alone, all of them yours.
      'snippet': last != null && last.out && !isNotes(chat.address) ? 'You: $said' : said,
      'unread': chat.unread,
      'error': last?.state == core.ChatState.failed,
      'archived': chat.archived,
      'pinned': chat.pinned,
      'muted': chat.muted,
      'blocked': false,
      'draft': chat.draft,
      'encrypted': true,
    };
  }

  // --- a conversation ------------------------------------------------------------------------------------------------

  /// The conversation with [address], made where there is none.
  Future<int> threadWith(String address) => _chats.chatWith(address);

  /// The newest [limit] rows of a conversation (all of them at 0), newest first, in the shape of the phone's messages.
  Future<List<Map<String, Object?>>> messages(int thread, int limit) async {
    final address = this[thread]?.address;
    return [
      for (final r in await _chats.chatRows(thread, limit))
        {'id': r.id, 'kind': 'sms', 'address': address, 'body': r.body, 'date': r.at, 'outgoing': r.out, 'state': r.state.name, 'encrypted': true, 'via': 'net', 'notice': ?r.notice},
    ];
  }

  /// What the friend wrote that nobody has read yet: how many, and the newest [most] of them, the oldest first.
  Future<core.ChatUnread> unread(int thread, int most) => _chats.chatUnread(thread, most);

  /// Something a friend wrote ([core.Turns.chatIn]). Where [fresh], it comes from the friend; else it is a copy another
  /// device of the account passed on.
  Future<core.ChatKept> textIn(String address, String body, int at, {bool fresh = true, String? mid}) =>
      _chats.chatIn(address: address, body: body, at: at, fresh: fresh, mid: mid);

  /// Something the person wrote; the row it is. [at]: when, for one written on another device of the account, whose
  /// [state] it then has.
  Future<int> textOut(String address, String body, {int? at, String? mid, String? state}) =>
      _chats.chatOut(address: address, body: body, at: at, mid: mid, state: _state(state));

  /// What became of a message of the person's: `sent`, `delivered` or `failed`.
  Future<void> textState(int id, String state) async {
    if (_state(state) case final state?) await _chats.chatState(id, state);
  }

  static core.ChatState? _state(String? name) => core.ChatState.values.asNameMap()[name];

  /// Takes back a message still on its way.
  Future<void> dropRow(int id) => _chats.chatTakeBack(id);

  /// Takes a message away, whatever became of it. Whether it was here.
  Future<bool> deleteRow(int id) => _chats.chatDeleteRow(id);

  /// A line about a call.
  Future<void> callNote(String address, String body, int at, {required bool out}) => _chats.chatCall(address: address, body: body, at: at, out: out);

  /// What offers [body] to the routes for the friend at [address], true where one took it: [Friends.sendText]. A
  /// test's own, where it has no routes.
  @visibleForTesting
  Future<bool> Function(String address, String body) sendBy = (address, body) => Friends.instance.sendText(address, body);

  /// To a friend by username: by the routes ([Friends.sendText] keeps it here as it goes). Pictures and groups are not
  /// carried this way yet.
  ///
  /// [tries] is more than one where the app may not be reaching its relay as this is asked, though it is about to:
  /// a reply written on a friend's notification with the app out of sight (lib/standalone/overlay.dart). Android cuts
  /// an app off the network seconds after it leaves the screen and lets it back only while it is given a moment's
  /// work (android HubPeek.soon), and an app started with no screen for the reply has not dialled yet. So it is offered
  /// again [every] so often until a route takes it, and kept as not sent only where none did. Counted in tries, not time:
  /// Android may stop the app's clock between them.
  Future<int> send(String address, String body, {int tries = 1, Duration every = const Duration(seconds: 1)}) async {
    if (body.isEmpty) throw StateError('Only words can be sent to a friend by username yet');
    for (var n = 1; ; n++) {
      if (await sendBy(address, body)) return threadWith(address);
      if (n >= tries) return _chats.chatNotSent(address, body);
      await Future<void>.delayed(every);
    }
  }

  // --- what has been read --------------------------------------------------------------------------------------------

  /// The conversation open in front of the person (its page sets it only while the app is in front:
  /// lib/ui/chat/thread.dart): what comes into it is read as it comes. -1 for none.
  Future<void> setOpen(int thread) => _chats.chatOpen(_open = thread);

  int _open = -1;

  /// The conversation is read on this device, up to its newest message.
  Future<void> markRead(int thread) => _chats.chatRead(thread);

  /// What each conversation is read up to: for this account's other devices (Friends.readKind, and with what a device
  /// catching up is handed). One never read is not among them.
  Map<String, int> readMarks() => {
    for (final chat in all)
      if (FriendDirectory.isUsername(chat.address) && chat.readAt > 0) chat.address: chat.readAt,
  };

  /// Another device of the account has read the conversation with [address] up to [at]. True where anything changed.
  Future<bool> readUpTo(String address, int at) => _chats.chatReadUpTo(address, at);

  // --- a new device's history (GMFB-53), and what a device catching up is handed ---------------------------------------

  /// What is held here for another device of the account, as `netHistory` answers: each conversation's address (`a`) and
  /// its rows (`r`), a row `[words, when, 1 where ours, the message's own name or '', when this device kept it]`. What
  /// [pastRows] reads back. With neither time (a new device's history), each conversation's newest [Friends.historyMost];
  /// with either (a device catching up), everything kept in that time.
  Future<List<Map<String, Object?>>> historyAnswer({int? keptSince, int? keptBefore}) async {
    await _told();
    final most = keptSince == null && keptBefore == null ? Friends.historyMost : null;
    return [
      for (final chat in await _chats.chatsHistory(most: most, since: keptSince, before: keptBefore))
        {
          'a': chat.address,
          'r': [
            for (final row in chat.rows) <Object>[row.body, row.at, row.out ? 1 : 0, row.mid, row.kept],
          ],
        },
    ];
  }

  /// The messages in lists such as [historyAnswer]'s. Anything else in [j] is passed over, and a name left out where a
  /// device said none.
  static List<core.PastRow> pastRows(Object? j) => [
    if (j is List)
      for (final row in j)
        if (row case [final String body, final num at, final out, ...final rest])
          (body: body, at: at.toInt(), out: out == 1 || out == true, mid: rest.firstOrNull is String ? rest.first as String : '', kept: 0),
  ];

  /// Keeps what another device of the account holds of a conversation, each message in its place and none twice. How many
  /// were new.
  Future<int> keepHistory(String address, List<core.PastRow> rows, {int? readAt}) async {
    await _told();
    return _chats.chatKeepHistory(address: address, rows: rows, readAt: readAt);
  }

  // --- what the person said of a conversation ------------------------------------------------------------------------

  /// When each was last said, by the mark and the address (`pinned:@maya`): below 0 where it was taken off.
  Map<String, int> marks = {};

  static Map<String, int> _read(String marks) {
    try {
      return {
        if (marks.isNotEmpty)
          for (final MapEntry(:key, :value) in (jsonDecode(marks) as Map<String, Object?>).entries)
            if (value is int) key: value,
      };
    } on FormatException {
      return {};
    }
  }

  /// Takes the account's words on the conversations: the newer of each and this device's is what stands. [marks] has them
  /// at once, as who gives them looks again right after (lib/account/shared_choices.dart).
  Future<void> takeMarks(Map<String, int> said) {
    for (final MapEntry(:key, :value) in said.entries) {
      if (value.abs() > (marks[key]?.abs() ?? 0)) marks[key] = value;
    }
    return _chats.chatsTakeMarks([for (final MapEntry(:key, :value) in said.entries) (name: key, at: value)]);
  }

  /// Notes how the conversations stood before the person's word on them was kept.
  Future<void> findMarks() => _chats.chatsFindMarks();

  Future<void> archive(int thread, bool on) => _chats.chatMark(thread: thread, mark: core.ChatMark.archived, on: on);

  /// Sets a conversation's 'pinned' or 'muted'; any other name changes nothing.
  Future<void> flag(String name, int thread, bool on) async {
    if (core.ChatMark.values.asNameMap()[name] case final mark? when mark != core.ChatMark.archived) await _chats.chatMark(thread: thread, mark: mark, on: on);
  }

  String? draft(int thread) => this[thread]?.draft;

  /// Keeps what is half written in a conversation (nothing, where it is empty). The screens are not told.
  Future<void> setDraft(int thread, String text) => _chats.chatDraft(thread, text);

  Future<void> delete(Iterable<int> ids) => _chats.chatsDelete([...ids]);

  // --- the friends ---------------------------------------------------------------------------------------------------

  /// The list of friends is another. One no longer labelled by their relay has their conversation under that label joined
  /// to their own.
  void directoryChanged() {
    friends.changed();
    if (_part != null) _tellFriends(_chats);
  }

  void _tellFriends(core.Core core) {
    final all = friends.buddies();
    core.chatsFriends([for (final b in all) if (b.state == 'yes') b.username], [for (final b in all) b.username]).ignore();
  }
}
