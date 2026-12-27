import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../me/call_sign.dart';
import '../me/me.dart' show Me;
import '../friends/buddies.dart';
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
    chats = UsernameChats(base: base, buddies: () => _buddies, notes: () => Me.instance.username != null);
    chats.seat
      ..onNotice = notices.soon
      ..onNoticeGone = (thread) => unawaited(dropNotice(thread).catchError((_) {}));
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

  String get _database => '${file.path.replaceFirst(RegExp(r'\.json$'), '')}.db';

  /// Whether an older version left conversations for [load] to take in, which can be long work.
  Future<bool> leftOver() => core.chatsLeftOver(_database, file.path);

  /// What [load] could not open them for.
  Object? shut;

  /// Opens the conversations kept, and reads the friends by username from where [inner] keeps their list. False where they
  /// can't be opened just now ([shut]), as on a full disk. What [inner] answers goes on without them.
  Future<bool> load() async {
    try {
      keepBuddies(await inner.invokeMethod<String>('buddiesKept') ?? '[]');
    } catch (_) {}
    UsernameChats.app = chats;
    try {
      file.parent.createSync(recursive: true);
      await chats.open(
        file: _database,
        oldForm: file.path,
        marks: await _choice(_marks),
        keepMarks: (marks) => unawaited(inner.invokeMethod<void>('setPref', {'key': _marks, 'value': marks}).catchError((_) {})),
      );
      return true;
    } catch (why) {
      // Errors too: a fault of the core is one, and no reason for the app not to start.
      shut = why;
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
    _buddies = FriendDirectory.read(json);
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
    final press = core.noticeButton(what, text);
    switch (press.action) {
      case core.ButtonAction.reply:
        await chats.markRead(thread);
        await chats.send(chat.address, press.reply, tries: press.tries, every: replyEvery ?? Duration(milliseconds: press.everyMs));
      case core.ButtonAction.markRead:
        await chats.markRead(thread);
      case core.ButtonAction.mute:
        await chats.flag('muted', thread, true);
      case core.ButtonAction.nothing:
        return;
    }
  }

  @visibleForTesting
  static int get replyTries => core.noticeButton('reply', 'ok').tries;
  @visibleForTesting
  static Duration? replyEvery;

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

  /// What this answers of a call, or [pass] for what goes on to [inner].
  Future<Object?> _answer(String method, Map a) async {
    final own = await answerOwn(method, a);
    if (!identical(own, pass)) return own;
    // Unrelated platform calls can use these same names for text.
    int? number(String key) => switch (a[key]) {
      final num value when value.isFinite => value.toInt(),
      _ => null,
    };
    final thread = number('thread');
    final route = core.usernameOverlay(
      method: method, own: thread != null && chats.ownsThread(thread),
      address: a['address'] is String ? a['address'] as String : null,
      row: number('id') ?? 0, base: base,
      offset: number('offset') ?? 0, textsOff: Sms.textsOff,
    );
    switch (method) {
      // The list kept where the phone works out the sealing keys: passed on, and read here too.
      case 'buddiesKeep':
        keepBuddies((a['json'] as String?) ?? '[]');
        return _pass;

      case 'e2eList':
        return [...FriendDirectory.phoneRecords(await inner.invokeMethod<List>('e2eList')), ...chats.friends.states()];
      case 'searchContacts':
        final found = [...?(await inner.invokeMethod<List>('searchContacts', a))];
        return [...found, ...chats.friends.search('${a['query'] ?? ''}')];

      // The list: the phone's, with these.
      case 'conversations':
        // Texts off (Sms.textsOff): Android's list is not asked for; these alone.
        return [if (route.phone) ...?(await inner.invokeMethod<List>('conversations', a)), for (final chat in await chats.sorted()) chats.conversation(chat)];
      case 'conversationsPage':
        final page = !route.phone ? <String, Object?>{'items': const [], 'next': null} : Map<String, Object?>.from((await inner.invokeMethod<Map>('conversationsPage', a)) ?? const {});
        // On the first lot: they are few, and the list sorts them in by date.
        if (route.local) {
          page['items'] = [...((page['items'] as List?) ?? const []), for (final chat in await chats.sorted(archived: a['archived'] == true)) chats.conversation(chat)];
        }
        return page;
      case 'archivedCount':
        return (!route.phone ? 0 : (((await inner.invokeMethod('archivedCount', a)) as num?)?.toInt() ?? 0)) + (await chats.sorted(archived: true)).length;

      case 'deleteThreads':
        final ids = [for (final id in (a['threads'] as List? ?? const [])) (id as num).toInt()];
        final theirs = await chats.seat.running.usernameDelete(ids);
        if (theirs.isNotEmpty) await inner.invokeMethod('deleteThreads', {...a, 'threads': theirs});
        return null;
      case 'threadFor':
      case 'sendGmGroup':
      case 'send':
        final addresses = method == 'sendGmGroup' ? <String>[] : ((a['addresses'] as List?) ?? const []).map((x) => '$x').toList();
        final sending = method == 'send';
        switch (core.outgoingRoute(addresses: addresses, sending: sending, textsOff: Sms.textsOff)) {
          case core.OutgoingRoute.username:
            if (sending) return chats.send(addresses.first, '${a['body'] ?? ''}');
            return chats.threadWith(addresses.first);
          case core.OutgoingRoute.usernameAlone:
            throw StateError('A friend by username can only be written to on their own yet');
          case core.OutgoingRoute.textsOff:
            throw StateError(textsOffWords);
          case core.OutgoingRoute.text:
            return _pass;
        }
    }
    if (!route.local) return _pass;
    final result = await chats.answer(method, a, (id) => unawaited(dropNotice(id).catchError((_) {})));
    return route.phone ? _pass : result;
  }
}

/// What is said where a text to a number is asked for with texts off (Sms.textsOff).
const textsOffWords = 'Texts are off. Turn them on in Settings › Texts to text a number.';

/// Sets the phone up to keep its friends by username in Dart, before anything is drawn.
///
/// What an older version left is taken in where there is a screen. Started with none ([Sms.noScreen]) the app has seconds,
/// and waits for one: a message stays with the relay, and Android says that there is one.
Future<void> overlaySetup({File? file}) async {
  if (Sms.calls is PhoneSide) return;
  final calls = OverlayCalls(Sms.calls, file ?? OverlayCalls.defaultFile());
  if (Sms.noScreen && await calls.leftOver().catchError((_) => false)) await _screen();
  await calls.load();
  Sms.calls = calls;
}

/// Done once the app is in front.
Future<void> _screen() async {
  if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) return;
  final here = Completer<void>();
  final listener = AppLifecycleListener(onResume: here.complete);
  await here.future;
  listener.dispose();
}
