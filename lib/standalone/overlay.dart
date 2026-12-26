import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../me/call_sign.dart';
import '../me/me.dart' show Me;
import '../friends/buddies.dart';
import '../friends/friends.dart' show Friends;
import '../sms.dart';
import 'chat_notice.dart';
import 'chats.dart';
import 'friend_directory.dart';

/// On the Android phone: its friends by username, beside its texts. Android's store of texts has no room for someone
/// with no number, so their conversations are the app's own ([UsernameChats]) and this stands in front of the
/// phone's channel ([inner]):
///
/// - What is about an `@username` address, or a conversation or row this keeps, is answered here.
/// - The list, contacts and where encryption stands are the phone's with these added.
/// - Everything else goes to the phone as it did.
///
/// Its ids start at [UsernameChats.base], 2^40, far past any Android hands out. A paired computer, which asks the
/// phone's Android side, does not see these conversations yet.
class OverlayCalls extends UsernameOverlay implements PhoneSide {
  OverlayCalls(super.inner, super.file) {
    Sms.instance.chatActions.stream.listen((a) => unawaited(chatAction(a.what, a.thread, a.text).catchError((_) {})));
  }

  static const base = UsernameOverlay.base;

  /// Where the phone keeps it: the app's own files.
  static File defaultFile() => File('${Directory.systemTemp.parent.path}/files/username_chats.json');
}

/// Friends by username kept in Dart in front of other calls ([inner]): the phone's ([OverlayCalls]), and a computer
/// paired with one that has friends and circles of its own (lib/desktop/own_calls.dart). [answerOwn] answers first
/// what the one built on this keeps itself.
abstract class UsernameOverlay implements SmsCalls {
  UsernameOverlay(this.inner, this.file) {
    chats = UsernameChats(base: base, buddies: () => _buddies, onRead: (address, at) => Friends.ifStarted?.noteRead(address, at), notes: () => Me.instance.username != null);
  }

  // 2^40, written out: `1 << 40` is 0 in a browser, where a shift keeps 32 bits (test/source_guards_test.dart).
  static const base = 0x10000000000;

  /// What the one built on this answers itself, before anything here; [pass] for what it leaves to this.
  Future<Object?> answerOwn(String method, Map a) async => pass;

  /// The friends by username kept, as their list was last given.
  List<Buddy> get buddyList => _buddies;

  /// The calls this stands in front of, and the file an older version keeps the conversations with friends by username in,
  /// which still has them from now and then ([UsernameChats.keepOldForm]). The core keeps them in a database beside it.
  final SmsCalls inner;
  final File file;
  late final UsernameChats chats;
  List<Buddy> _buddies = const [];

  /// Opens the conversations kept, and reads the friends by username from where [inner] keeps their list. False where they
  /// can't be opened just now, as on a full disk. What [inner] answers goes on without them.
  Future<bool> load() async {
    try {
      keepBuddies(await inner.invokeMethod<String>('buddiesKept') ?? '[]');
    } catch (_) {}
    UsernameChats.app = chats;
    try {
      file.parent.createSync(recursive: true);
      await chats.open(
        file: '${file.path.replaceFirst(RegExp(r'\.json$'), '')}.db',
        oldForm: file.path,
        marks: await _choice(_marks),
        keepMarks: (marks) => unawaited(inner.invokeMethod<void>('setPref', {'key': _marks, 'value': marks}).catchError((_) {})),
      );
      return true;
    } on Exception {
      return false;
    }
  }

  static const _marks = 'chat_marks';

  Future<String> _choice(String key) async {
    try {
      return '${(await inner.invokeMethod<Map>('prefs'))?[key] ?? ''}';
    } catch (_) {
      return '';
    }
  }

  /// Takes the friends' list as JSON; a list that cannot be read is no friends.
  void keepBuddies(String json) {
    try {
      _buddies = [for (final j in jsonDecode(json) as List) ?Buddy.fromJson(j)];
    } catch (_) {
      _buddies = const [];
    }
    chats.directoryChanged();
  }

  @visibleForTesting
  Future<void> flushed() => chats.settled();

  /// A friend's notification's button (GMFB-133, tintin: "quick buttons: reply, mark as read, mute"; android
  /// Notifier.chat): [text] sent to them and the conversation read, the conversation read, or muted. Nothing for a
  /// conversation not kept here.
  ///
  /// The reply is offered until the relay is reached ([replyTries], [UsernameChats.send]): a notification is answered
  /// with the app out of sight, where Android has cut it off or it has only now been started.
  Future<void> chatAction(String what, int thread, String text) async {
    final chat = chats[thread];
    if (chat == null) return;
    switch (what) {
      case 'reply' when text.trim().isNotEmpty:
        await chats.markRead(thread);
        await chats.send(chat.address, text.trim(), tries: replyTries, every: replyEvery);
      case 'read':
        await chats.markRead(thread);
      case 'mute':
        await chats.flag('muted', thread, true);
    }
  }

  /// How often a notification's reply is offered to the routes before it is kept as not sent, and how far apart: half
  /// a minute, where the relay is reached again in a second or two (android HubPeek.act keeps the app running so long).
  static const replyTries = 30;
  @visibleForTesting
  static Duration replyEvery = const Duration(seconds: 1);

  /// A friend's notification: what it says and when ([ChatNotice]), said by [sayNotice].
  late final ChatNotice notices = ChatNotice(chats, say: (n) => unawaited(sayNotice(n).catchError((_) {})));

  /// Says a friend's notification on this device ([ChatNotice.of]'s map), and [dropNotice] takes it away once the
  /// conversation is read: the phone's own, which sees only Android's store and so is told (android Notifier.chat). A
  /// computer with friends of its own says its own (lib/desktop/own_calls.dart).
  @protected
  Future<void> sayNotice(Map<String, Object?> notice) async {
    final sign = CallSign.fromScore(notice['score']);
    if (sign != null) {
      try {
        notice = {...notice, 'callsign': await sign.render()};
      } catch (_) {
        // Let Android use its normal notification channel.
      }
      if (notices.wanted(notice['thread']! as int) == null) return;
    }
    await inner.invokeMethod('notifyChat', notice);
  }

  @protected
  Future<void> dropNotice(int thread) async => inner.invokeMethod('cancelChat', {'thread': thread});

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    final a = arguments is Map ? arguments : const {};
    final mine = await _answer(method, a);
    if (!identical(mine, _pass)) return mine as T?;
    return inner.invokeMethod<T>(method, arguments);
  }

  /// Not answered here: the phone's.
  static const pass = Object();
  static const _pass = pass;

  bool _isName(Object? address) => address is String && FriendDirectory.isUsername(address);

  /// What this answers of a call, or [pass] for what goes on to [inner].
  Future<Object?> _answer(String method, Map a) async {
    final own = await answerOwn(method, a);
    if (!identical(own, pass)) return own;
    final thread = (a['thread'] as num?)?.toInt();
    final ours = thread != null && chats.ownsThread(thread);
    final row = (a['id'] as num?)?.toInt() ?? 0, ourRow = row > base;
    switch (method) {
      // The list kept where the phone works out the sealing keys: passed on, and read here too.
      case 'buddiesKeep':
        keepBuddies((a['json'] as String?) ?? '[]');
        return _pass;

      // What friends write: each under its own name where one is said (`mid`), so one that is here already is kept
      // once (UsernameChats.textOut).
      case 'netTextOut' when _isName(a['address']):
        return chats.textOut(a['address'] as String, '${a['body']}', at: (a['at'] as num?)?.toInt(), mid: a['mid'] as String?, state: a['state'] as String?);
      case 'callNote' when _isName(a['address']):
        await chats.callNote(a['address'] as String, '${a['body']}', (a['at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch, out: a['out'] == true);
        return null;
      // A new device's history (GMFB-53): the conversations with friends by username are kept here, not by Android.
      // For a device catching up, only what was kept here `since` a time and `before` another, where the call says
      // them.
      case 'netHistory':
        return chats.historyAnswer(keptSince: (a['since'] as num?)?.toInt(), keptBefore: (a['before'] as num?)?.toInt());
      case 'netHistoryKeep' when _isName(a['address']):
        return chats.keepHistory(a['address'] as String, UsernameChats.pastRows(a['rows']), readAt: (a['readAt'] as num?)?.toInt());
      // Read marks, to and from this account's other devices (Friends.readKind): these conversations' alone, and
      // answered here whoever is asked about, so nothing of them goes on to a store that has no such call.
      case 'netReadMarks':
        return chats.readMarks();
      case 'netReadKeep':
        final address = a['address'], moved = address is String && _isName(address) && await chats.readUpTo(address, (a['at'] as num?)?.toInt() ?? 0);
        // Read on another device: its notification here goes, as it does when it is read here.
        if (moved) {
          if (chats.withAddress(address) case final chat? when !chat.unread) unawaited(dropNotice(chat.id).catchError((_) {}));
        }
        return moved;
      case 'netTextIn' when _isName(a['address']):
        final address = a['address'] as String, body = '${a['body']}';
        final kept = await chats.textIn(address, body, (a['at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch, fresh: a['fresh'] != false, mid: a['mid'] as String?);
        // Android's notifications see only its own store: told of this one (android Notifier.chat). Not of a copy
        // the account has read already on another device, nor of one that is here already (its copy, or the friend's
        // app sending it again): the person was told when it came, and the conversation may still be unread.
        if (kept.tell) notices.soon(kept.thread, body, score: a['score']);
        // When it is kept at here, for its copy to say (lib/sms.dart netTextIn).
        return kept.at;
      case 'netTextState' when ourRow:
        await chats.textState(row, '${a['state']}');
        return null;
      case 'netTextDrop' when ourRow:
        await chats.dropRow(row);
        return null;
      case 'deleteMessage' when ourRow:
        await chats.deleteRow(row);
        return null;

      // Where encryption stands: friends by username are on, and friends.
      case 'e2eList':
        return [...FriendDirectory.phoneRecords(await inner.invokeMethod<List>('e2eList')), ...chats.friends.states()];
      case 'e2e' when _isName(a['address']):
        return chats.friends.stateOf(a['address'] as String);
      case 'friendSet' when _isName(a['address']):
        return null;
      case 'contact' when _isName(a['address']):
        return chats.friends.person(a['address'] as String);
      case 'searchContacts':
        final found = [...?(await inner.invokeMethod<List>('searchContacts', a))];
        return [...found, ...chats.friends.search('${a['query'] ?? ''}')];

      // The list: the phone's, with these.
      case 'conversations':
        // Texts off (Sms.textsOff): Android's list is not asked for; these alone.
        return [if (!Sms.textsOff) ...?(await inner.invokeMethod<List>('conversations', a)), for (final chat in await chats.sorted()) chats.conversation(chat)];
      case 'conversationsPage':
        final page = Sms.textsOff ? <String, Object?>{'items': const [], 'next': null} : Map<String, Object?>.from((await inner.invokeMethod<Map>('conversationsPage', a)) ?? const {});
        // On the first lot: they are few, and the list sorts them in by date.
        if (((a['offset'] as num?)?.toInt() ?? 0) == 0) {
          page['items'] = [...((page['items'] as List?) ?? const []), for (final chat in await chats.sorted(archived: a['archived'] == true)) chats.conversation(chat)];
        }
        return page;
      case 'archivedCount':
        return (Sms.textsOff ? 0 : (((await inner.invokeMethod('archivedCount', a)) as num?)?.toInt() ?? 0)) + (await chats.sorted(archived: true)).length;

      // A conversation kept here.
      case 'conversation' when ours:
        return chats.conversation(chats[thread]!);
      case 'messages' when ours:
        return chats.messages(thread, (a['limit'] as num?)?.toInt() ?? 0);
      case 'people' when ours:
        return [chats.friends.person(chats[thread]!.address)];
      case 'markRead' when ours:
        await chats.markRead(thread);
        unawaited(dropNotice(thread).catchError((_) {}));
        return null;
      case 'archive' when ours:
        await chats.archive(thread, a['archived'] == true);
        return null;
      case 'threadFlag' when ours:
        await chats.flag('${a['name']}', thread, a['on'] == true);
        return null;
      case 'draft' when ours:
        return chats.draft(thread);
      case 'setDraft' when ours:
        await chats.setDraft(thread, '${a['text'] ?? ''}');
        return null;
      case 'deleteThread' when ours:
        await chats.delete([thread]);
        return null;
      case 'deleteThreads':
        final ids = [for (final id in (a['threads'] as List? ?? const [])) (id as num).toInt()];
        await chats.delete(ids.where(chats.ownsThread));
        final theirs = ids.where((id) => !chats.ownsThread(id)).toList();
        if (theirs.isNotEmpty) await inner.invokeMethod('deleteThreads', {...a, 'threads': theirs});
        return null;
      case 'setOpenThread':
        await chats.setOpen(thread ?? -1);
        return _pass;
      case 'threadFor':
        final addresses = ((a['addresses'] as List?) ?? const []).map((x) => '$x').toList();
        if (addresses.length == 1 && _isName(addresses.first)) {
          return chats.threadWith(addresses.first);
        }
        // A number, with texts off: said why, not Android's refusal.
        if (Sms.textsOff) throw StateError(textsOffWords);
        return _pass;
      case 'sendGmGroup':
        if (Sms.textsOff) throw StateError(textsOffWords);
        return _pass;
      case 'send':
        final addresses = ((a['addresses'] as List?) ?? const []).map((x) => '$x').toList();
        if (addresses.any(_isName)) {
          if (addresses.length != 1) throw StateError('A friend by username can only be written to on their own yet');
          return chats.send(addresses.first, '${a['body'] ?? ''}');
        }
        if (Sms.textsOff) throw StateError(textsOffWords);
        return _pass;
    }
    return _pass;
  }
}

/// What is said where a text to a number is asked for with texts off (Sms.textsOff).
const textsOffWords = 'Texts are off. Turn them on in Settings › Texts to text a number.';

/// Sets the phone up to keep its friends by username in Dart, before anything is drawn.
Future<void> overlaySetup({File? file}) async {
  if (Sms.calls is PhoneSide) return;
  final calls = OverlayCalls(Sms.calls, file ?? OverlayCalls.defaultFile());
  await calls.load();
  Sms.calls = calls;
}
