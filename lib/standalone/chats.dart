import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_core.dart';
import '../friends/buddies.dart';
import '../friends/friends.dart';
import '../me/me.dart' show Me;
import '../sms.dart';
import 'friend_directory.dart';

/// The disk has too little room for the conversations to be taken in, and all is as it was: there are to be [bytes] free.
class NoRoom implements Exception {
  const NoRoom(this.bytes);
  final int bytes;

  int get megabytes => core.usernameSpaceMb(bytes);

  @override
  String toString() => 'the conversations need $megabytes MB of room';
}

/// Conversations with friends by username, since no store of a phone's has room for someone with no number: on an iPhone
/// of its own as all its conversations (StandaloneCalls), and on an Android phone beside its texts (OverlayCalls).
///
/// The core keeps them and has every rule of theirs (native/core/src/chats). Here is what the app's calls ask of it, in
/// the shapes a phone answers in, and the list as it is now, so that what only looks at it need not wait.
///
/// Each friend is a conversation addressed `@username` ([FriendDirectory.addressOf]). What is written goes and comes by the
/// routes ([Friends], in the same core). Ids are made from [base] up, so a phone's own conversations and rows, numbered
/// from 1, never meet them.
class UsernameChats {
  UsernameChats({this.base = 0, required List<Buddy> Function() buddies, bool photos = false, this.notes, AppCore? seat})
    : friends = FriendDirectory(buddies, photos: photos),
      seat = seat ?? AppCore();

  /// The core they are in, with what else this device keeps there.
  final AppCore seat;

  /// The app's own, once its conversations are read: what the account's devices are told of is in this one.
  static UsernameChats? app;

  /// Who the conversations are with.
  final FriendDirectory friends;

  /// Whether Notes to self (GMFB-88) are kept here now: on a device with an Uplink account, which is what keeps them
  /// and copies them to its other devices. None given (a test's store), never.
  final bool Function()? notes;

  /// Where conversation and row ids start: 0 on an iPhone, which has no others; high on a phone.
  final int base;

  core.CorePart? _part;
  core.Core get _chats => _part == null ? throw StateError('The conversations are not open yet') : seat.running;

  /// Opens what is kept in the database at [file]; where none is given, what is kept in [blocks], a browser's way, each
  /// changed one given to [keepBlock]. [marks] is what was last given to [keepMarks].
  ///
  /// The file [oldForm] has them as an older version of the app keeps them, for one that is put back to find; what such a
  /// version leaves there is taken in again. So is [record], which it left somewhere else, in [recordFile] where there are
  /// files; once this is done, that is needed no more. [unreadable] is told where it makes no sense.
  ///
  /// Throws [NoRoom] where the disk has too little for them, and [core.CoreRefusal] where the file can't be opened just now.
  /// It is tried again as something is asked of them.
  Future<void> open({
    String? file,
    Map<String, Uint8List> blocks = const {},
    void Function(String name, Uint8List? bytes)? keepBlock,
    String marks = '',
    void Function(String marks)? keepMarks,
    String? oldForm,
    Uint8List? record,
    String? recordFile,
    Future<void> Function()? unreadable,
  }) async {
    if (_part != null) await close();
    _byId.clear();
    _rev = 0;
    _open = -1;
    _notesTold = false;
    Future<core.ChatsBegun>? begun;
    seat.running.add(
      _part = core.CorePart(
        kept: {_marksName: marks},
        keep: (_, value) => keepMarks?.call(value),
        blocks: blocks,
        keepBlock: keepBlock,
        begin: (core) {
          begun = core.startChats((
            file: file, oldForm: oldForm, base: base, record: record, recordFile: recordFile, again: begun != null, blocks: keepBlock != null,
          ))..ignore();
          _tellFriends(core);
          if (_notesTold) core.chatsNotes(true).ignore();
          if (_open != -1) core.chatOpen(_open).ignore();
          seat.accountsAgain();
        },
      ),
    );
    seat.spacesIn(file, opened: true);
    _watch = _chats.chats().listen(_show);
    final (:read, :needs) = await begun!;
    if (needs != null) throw NoRoom(needs);
    // It is held on to until they are open: a core that is begun again tries with it again.
    record = null;
    // A retry can reopen the store while the same assistant watches are live.
    // The empty, temporary chat list after a wipe has no store to reopen.
    if (file != null || keepBlock != null) {
      for (final dm in seat.assistants.values) {
        dm.reopen();
      }
    }
    if (!read) await unreadable?.call();
    // Asked after the list was, so that is here once this is done.
    await _chats.chatsNotes(_notesTold = notes?.call() ?? false);
    if (notes != null) Me.instance.addListener(_told);
  }

  static const _marksName = 'chat_marks';

  /// Lets go of what is open.
  Future<void> close() async {
    _isOpen = false;
    Me.instance.removeListener(_told);
    unawaited(_watch?.cancel());
    _watch = null;
    if (_part case final part?) {
      _part = null;
      seat.running.remove(part);
      seat.spacesClosed();
      // One that failed has let go of them.
      await seat.running.chatsEnd().catchError((_) {});
    }
  }

  /// Keeps changes as an older version does. An explicit interval may defer a large repeated write.
  /// The accounts at other apps are kept beside them, and go the same way.
  Future<void> keepOldForm({Duration? after}) => _checkpoint(core.usernameCheckpoint(false, after?.inMilliseconds));

  Future<void> _checkpoint(core.HistoryCheckpoint plan) async {
    Future<void> write(core.HistoryCopy copy) => switch (copy) {
      core.HistoryCopy.linked => _chats.linkedKeepOldForm(plan.afterMs),
      core.HistoryCopy.username => _chats.chatsKeepOldForm(plan.afterMs),
    };
    try {
      await write(plan.first);
    } finally {
      await write(plan.always);
    }
  }

  /// All that was asked of them is done, and what was deleted is gone.
  Future<void> settled() async {
    if (_part != null) await _checkpoint(core.usernameCheckpoint(true, null)).catchError((_) {});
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
    final changed = core.usernameChanges(
      before: _rev,
      now: list.rev,
      chats: [for (final chat in list.chats) (id: chat.id, before: _byId[chat.id]?.rev ?? 0, now: chat.rev)],
    );
    if (list.whole) _byId.clear();
    _isOpen = true;
    list.gone.forEach(_byId.remove);
    for (final chat in list.chats) {
      _byId[chat.id] = chat;
    }
    _rev = list.rev;
    changed.forEach(Sms.instance.changes.add);
  }

  /// Every conversation kept here.
  Iterable<core.ChatLine> get all => _byId.values;
  core.ChatLine? operator [](int thread) => _byId[thread];

  /// The conversation with [address], where there is one.
  core.ChatLine? withAddress(String address) {
    final place = core.usernameFind(address, [for (final chat in all) chat.address]);
    return place == null ? null : all.elementAt(place);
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
  Future<List<core.ChatLine>> sorted({bool archived = false}) async => (await page(archived: archived)).items;

  Future<({List<core.ChatLine> items, int? next})> page({bool archived = false, int offset = 0, int limit = 0, bool pinned = false}) async {
    await _told();
    if (!_isOpen) return (items: <core.ChatLine>[], next: null);
    RangeError.checkNotNegative(offset, 'offset');
    final result = await _chats.usernamePage(archived: archived, offset: offset, limit: limit, pinned: pinned);
    return (items: [for (final id in result.ids) ?_byId[id]], next: result.next);
  }

  Map<String, Object?> conversation(core.ChatLine chat) {
    final row = core.usernameSummary(chat, DateTime.now().millisecondsSinceEpoch);
    return {
      'id': chat.id,
      // Never later than now: a friend whose clock runs ahead wrote "tomorrow", and their conversation would stand over
      // everything that is said until then.
      'date': row.date,
      'people': [friends.person(chat.address)],
      // A reply (GMFB-93) by its answer; notes by their words alone, all of them yours.
      'snippet': row.snippet,
      'unread': chat.unread,
      'error': row.failed,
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
    final address = this[thread]?.address ?? '';
    return [for (final r in await _chats.chatRows(thread, limit)) phoneRow(address, r)];
  }

  /// A row of the conversation with [address], as the phone has its messages.
  static Map<String, Object?> phoneRow(String address, core.ChatRow r) =>
      {'id': r.id, 'kind': 'sms', 'address': address, 'body': r.body, 'date': r.at, 'outgoing': r.out, 'state': r.state.name, 'encrypted': true, 'via': 'net', 'notice': ?r.notice};

  /// What the friend wrote that nobody has read yet: how many, and the newest [most] of them, the oldest first.
  Future<core.ChatUnread> unread(int thread, int most) => _chats.chatUnread(thread, most);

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
  Future<int> send(String address, String body, {int? tries, Duration? every}) async {
    final part = _part;
    final offer = await _chats.chatOffer(address: address, empty: body.isEmpty, tries: tries, everyUs: every?.inMicroseconds);
    if (offer == null) throw StateError('Only words can be sent to a friend by username yet');
    return _deliver(part, offer, address, body);
  }

  /// A notification's offer was resolved and marked read together by the core.
  Future<int> reply(core.UsernameOffer offer, String body) => _deliver(_part, offer, offer.address, body);

  Future<int> _deliver(core.CorePart? part, core.UsernameOffer offer, String address, String body) async {
    void attached() {
      if (part == null || !identical(part, _part)) throw StateError('The conversations closed during delivery');
    }

    for (var attempt = 1; ; attempt++) {
      attached();
      if (!await _chats.chatOfferCurrent(offer)) throw StateError('The original conversation is no longer available');
      attached();
      final sent = await sendBy(address, body);
      switch (core.usernameDelivery(sent: sent, attempt: attempt, tries: offer.tries)) {
        case core.DeliveryStep.sent:
          // A route already accepted it. A later close must not cause another copy.
          return offer.thread;
        case core.DeliveryStep.failed:
          attached();
          if (!await _chats.chatNotSent(offer, body)) throw StateError('The original conversation is no longer available');
          return offer.thread;
        case core.DeliveryStep.retry:
          attached();
          await Future<void>.delayed(Duration(microseconds: offer.everyUs));
      }
    }
  }

  // --- what has been read --------------------------------------------------------------------------------------------

  /// The conversation open in front of the person (its page sets it only while the app is in front:
  /// lib/ui/chat/thread.dart): what comes into it is read as it comes. -1 for none.
  Future<void> setOpen(int thread) => _chats.chatOpen(_open = thread);

  int _open = -1;

  /// The conversation is read on this device, up to its newest message.
  Future<void> markRead(int thread) => _chats.chatRead(thread);

  // --- what the person said of a conversation ------------------------------------------------------------------------

  /// Notes how the conversations stood before the person's word on them was kept.
  Future<void> findMarks() => _chats.chatsFindMarks();

  Future<void> archive(int thread, bool on) => _chats.chatMark(thread: thread, mark: core.ChatMark.archived, on: on);

  /// Sets a conversation's 'pinned' or 'muted'; any other name changes nothing.
  Future<void> flag(String name, int thread, bool on) => _chats.usernameFlag(name: name, thread: thread, on: on);

  String? draft(int thread) => this[thread]?.draft;

  /// Keeps what is half written in a conversation (nothing, where it is empty). The screens are not told.
  Future<void> setDraft(int thread, String text) => _chats.chatDraft(thread, text);

  Future<void> delete(Iterable<int> ids) => _chats.chatsDelete([...ids]);

  /// One adapter for the calls shared by a standalone device and a phone overlay.
  /// A different platform call may use 'id' or 'thread' for a text identifier.
  Future<Object?> answer(
    String method,
    Map a,
    void Function(int id) dismiss, {
    SmsCalls? phone,
    Object? pass,
    void Function(String)? keepBuddies,
    String? textsOffMessage,
  }) async {
    int? number(String key) => switch (a[key]) {
      final num value when value.isFinite => value.toInt(),
      _ => null,
    };
    final id = number('thread');
    final route = core.usernameDispatch((
      method: method, overlay: phone != null, own: id != null && ownsThread(id),
      address: a['address'] is String ? a['address'] as String : null,
      row: number('id') ?? 0, base: base, offset: number('offset') ?? 0,
      limit: number('limit') ?? 0, pinned: a['pinned'] == true, textsOff: Sms.textsOff,
      addresses: [if (a['addresses'] case final List entries) for (final address in entries) '$address'],
    ));
    final source = route.phone ? phone : null;
    int thread() => (a['thread'] as num).toInt();
    List<int> threads() => [for (final value in (a['threads'] as List? ?? const [])) (value as num).toInt()];
    switch (route.action) {
      case core.UsernameAction.forward:
        return pass;
      case core.UsernameAction.nothing:
        return null;
      case core.UsernameAction.buddies:
        keepBuddies!((a['json'] as String?) ?? '[]');
        return pass;
      case core.UsernameAction.states:
        if (source == null) return friends.states();
        return [...FriendDirectory.phoneRecords(await source.invokeMethod<List>(method)), ...friends.states()];
      case core.UsernameAction.search:
        final found = await source?.invokeMethod<List>(method, a);
        final matches = friends.search('${a['query'] ?? ''}');
        return found == null ? matches : [...found, ...matches];
      case core.UsernameAction.conversations:
        final found = await source?.invokeMethod<List>(method, a);
        final rows = [for (final chat in await sorted()) conversation(chat)];
        return found == null ? rows : [...found, ...rows];
      case core.UsernameAction.page:
        final result = source == null
            ? <String, Object?>{'items': const [], 'next': null}
            : Map<String, Object?>.from(await source.invokeMethod<Map>(method, a) ?? const {});
        if (route.local) {
          final local = await page(archived: a['archived'] == true, offset: route.offset, limit: route.limit, pinned: route.pinned);
          final rows = [for (final chat in local.items) conversation(chat)];
          if (source == null) return {'items': rows, 'next': local.next};
          result['items'] = [...?(result['items'] as List?), ...rows];
        }
        return result;
      case core.UsernameAction.count:
        final count = await source?.invokeMethod<num>(method, a);
        await _told();
        if (!_isOpen) return count?.toInt() ?? 0;
        return _chats.usernameArchived(count?.toInt());
      case core.UsernameAction.deleteTogether:
        final theirs = await seat.running.usernameDelete(threads());
        if (theirs.isNotEmpty) await source!.invokeMethod('deleteThreads', {...a, 'threads': theirs});
      case core.UsernameAction.deleteThreads:
        await delete(threads());
      case core.UsernameAction.open:
        return threadWith(route.recipient!);
      case core.UsernameAction.send:
        return send(route.recipient!, '${a['body'] ?? ''}');
      case core.UsernameAction.missingThread:
        return -1;
      case core.UsernameAction.invalidSend:
        throw StateError('Only words to one friend can be sent from this iPhone yet');
      case core.UsernameAction.usernameAlone:
        throw StateError('A friend by username can only be written to on their own yet');
      case core.UsernameAction.textsOff:
        throw StateError(textsOffMessage!);
      case core.UsernameAction.state:
        return friends.stateOf('${a['address']}');
      case core.UsernameAction.person:
        return friends.person('${a['address']}');
      case core.UsernameAction.callNote:
        await callNote('${a['address']}', '${a['body']}', (a['at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch, out: a['out'] == true);
      case core.UsernameAction.conversation:
        final chat = this[thread()];
        return chat == null ? null : conversation(chat);
      case core.UsernameAction.people:
        final chat = this[thread()];
        return chat == null ? const [] : [friends.person(chat.address)];
      case core.UsernameAction.messages:
        return messages(thread(), (a['limit'] as num?)?.toInt() ?? 0);
      case core.UsernameAction.read:
        await markRead(thread());
        dismiss(thread());
      case core.UsernameAction.setOpen:
        await setOpen((a['thread'] as num?)?.toInt() ?? -1);
        return pass;
      case core.UsernameAction.deleteThread:
        await delete([thread()]);
      case core.UsernameAction.deleteMessage:
        await deleteRow((a['id'] as num).toInt());
      case core.UsernameAction.archive:
        await archive(thread(), a['archived'] == true);
      case core.UsernameAction.flag:
        await flag('${a['name']}', thread(), a['on'] == true);
      case core.UsernameAction.draft:
        return draft(thread());
      case core.UsernameAction.saveDraft:
        await setDraft(thread(), '${a['text'] ?? ''}');
    }
    return null;
  }

  /// The list of friends is another. An old relay label may now refer to the same friend.
  void directoryChanged() {
    friends.changed();
    if (_part != null) _tellFriends(_chats);
  }

  void _tellFriends(core.Core core) {
    final all = friends.buddies();
    core.usernameFriends([for (final b in all) (state: b.state, username: b.username)]).ignore();
  }
}
