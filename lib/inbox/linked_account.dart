/// The accounts at other apps whose chats the core has (native/core/src/linked, src/helpers).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';

import '../app_core.dart';
import '../app_state.dart';
import '../desktop/profile.dart';
import '../files/received_file.dart' show markFetchedFile, markFoundFile;
import '../l10n/words.dart';
import '../platform_info.dart';
import 'connection_check.dart';
import 'helper_start.dart';
import 'inbox_network.dart';

part 'linked_host.dart';

/// What an account's helper is to the app: lines out, lines in. A process or a library in the app; a stand-in in a test.
abstract class HelperLink {
  /// What the helper says, a JSON object in each line.
  Stream<String> get heard;
  void say(String line);
  Future<void> close();
}

/// Has the core do something under a number, by which it says what came of it.
typedef Asking = Future<void> Function(Core core, LinkedService network, int number);

/// An account at another app, reached through a helper that speaks for it on this device.
///
/// The core has the account itself: its chats and messages, what is kept of them, how a sign-in goes, and what the helper
/// says and is asked. Here is what the app has to do with it: the helper's program and the account's files; and what the
/// core shows, as the screens read it ([take]).
abstract class LinkedAccount extends InboxNetwork {
  LinkedAccount({this.link, this.folder});

  /// The helper, in a test. Null: [startHelper].
  final Future<HelperLink?> Function()? link;

  /// Where the account's session and files are, and the chats as an older version of the app keeps them. Null: this app's
  /// own folder.
  final String? folder;
  String get dir => folder ?? dirOf(id);

  /// A network's own folder on this device: under the app's files on the phone, the desktop store's on a computer.
  static String dirOf(String id) =>
      PlatformInfo.isAndroid ? '${Directory.systemTemp.parent.path}/files/$id' : '${DeskProfile.current.dataDir.path}/$id';

  /// What the core knows the service by. Null for one that is no longer offered.
  LinkedService? get there;

  /// Starts this device's helper. Null where there is none.
  @protected
  Future<HelperLink?> startHelper();

  /// The helper that runs.
  @protected
  HelperLink? get helper => _helper;
  HelperLink? _helper;
  StreamSubscription<String>? _sub;

  /// The app's preferences, for later use.
  AppState? get app => _app;
  AppState? _app;

  bool get isDisposed => _isDisposed;
  bool _isDisposed = false;

  @override
  InboxState get state => _state;
  @protected
  set state(InboxState it) => _state = it;
  InboxState _state = InboxState.unavailable;

  @override
  String? get error => _error;
  @protected
  set error(String? words) => _error = words;
  String? _error;

  /// What the core last said went wrong, or the answer for a file did.
  (LinkedTrouble?, String?) _wrong = (null, null);

  @override
  String? get account => news?.name;

  /// The account's own id at the service, once signed in.
  String? get myServiceId => news?.me;
  String? get portableAccountId => myServiceId;

  // --- the account in the core --------------------------------------------------------------------------------------

  /// The core it is in, from when it is first started until the network is let go of.
  LinkedHost? _seat;
  @protected
  bool get isUp => _seat != null;
  Core get core => _seat!.running;
  LinkedService? inCore(Core running) => identical(_seat?.running, running) ? there : null;

  /// The list can read this row in place when the account runs in its core.
  ({LinkedService service, LinkedChat row})? listSource(Core running, String id) {
    final service = there, row = rows[id]?.chat;
    if (service == null || row == null || !identical(_seat?.running, running)) return null;
    return (service: service, row: row);
  }
  late final _part = CorePart(begin: _begin);
  StreamSubscription<LinkedNews>? _shown;
  Future<void>? _begun;

  /// Has the core take the account up, with what is kept of it.
  @protected
  Future<void> takeUp(AppState app) async {
    _app = app;
    if (_seat == null && there != null) {
      final seat = _seat = AppCore.of(app);
      seat._accounts[there!] = this;
      seat.running.add(_part);
    }
    await _begun;
  }

  void _begin(Core core) {
    _letGoOfAsked();
    _begun = beginIn(core).then(begun, onError: (Object e) => debugPrint('$id: $e'));
    if (_watching != null) tell(core.linkedWatch(there!, _watching));
    // The core began again, and the helper went on.
    if (_helper != null) tell(core.linkedStarted(there!));
  }

  @protected
  Future<String?> beginIn(Core core) =>
      core.linkedBegin(network: there!, oldForm: '$dir/chats.json', off: const [], hidden: const [], leaving: signOutWaits);

  /// [chosen]: what was given to be kept of messages that were chosen.
  @protected
  void begun(String? chosen) {}

  /// Lets go of the account in the core, where it stays kept.
  @protected
  Future<void> putDown() async {
    final seat = _seat;
    if (seat == null) return;
    _seat = null;
    unawaited(_shown?.cancel());
    _shown = null;
    _telling?.cancel();
    _telling = null;
    _letGoOfAsked();
    _moves();
    seat.running.remove(_part);
    if (seat._accounts[there] != this) return;
    seat._accounts.remove(there);
    await seat.running.linkedEnd(there!).catchError((_) {});
  }

  /// Nobody waits for [turn]. One that failed had the core begin again ([_begin]).
  @protected
  static void tell(Future<void> turn) => unawaited(turn.catchError((_) {}));

  int _number = 0;
  final _doing = <int, Completer<LinkedEnd>>{};
  final _asked = <int, Completer<Object?>>{};
  final _pinged = <int, Completer<LinkAnswer?>>{};

  static const LinkedEnd _away = (ticket: 0, refusal: LinkedRefusal.away, words: '', chat: null, found: [], people: [], group: null, next: '');

  /// Has the core do something the person asked for, and gives what came of it.
  Future<LinkedEnd> does(Asking what) {
    if (_seat == null) return Future.value(_away);
    final number = ++_number, done = _doing[number] = Completer<LinkedEnd>();
    tell(what(core, there!, number).onError((_, _) => _doing.remove(number)?.complete(_away)));
    return done.future;
  }

  /// [end], or an error with why nothing came of it: [gone] for what has no words of its own.
  @protected
  LinkedEnd went(LinkedEnd end, {String gone = 'The original conversation is unavailable', String? unknown}) => switch (end.refusal) {
    null => end,
    .told => throw StateError(wordsOf(null, end.words)!),
    .away => throw StateError(notThere),
    .late => throw StateError(tooLate),
    .messageGone => throw StateError('The original message is unavailable'),
    .unknown => throw UnsupportedError(unknown ?? 'Update the helper to send this message'),
    .chatGone || .unfit || .already || .unsure => throw StateError(gone),
  };

  @protected
  String get notThere => _helper == null ? '$name isn\'t running' : '$name isn\'t connected';
  @protected
  String get tooLate => '$name took too long to answer';

  /// Asks the helper for [op], which is no part of the account in the core, and waits for its answer: the result, or a
  /// [StateError] with the helper's reason.
  Future<Object?> ask(String op, [Map<String, Object?> args = const {}]) {
    if (_helper == null || _seat == null) return Future.error(StateError('$name isn\'t running'));
    final number = ++_number, done = _asked[number] = Completer<Object?>();
    tell(core.linkedAsk(network: there!, number: number, op: op, args: jsonEncode(args)).onError((_, _) => _answered(number, null, '')));
    return done.future;
  }

  void _answered(int number, String? said, String words) {
    final done = _asked.remove(number);
    said != null ? done?.complete(jsonDecode(said)) : done?.completeError(StateError(words.isEmpty ? '$name isn\'t running' : words));
  }

  @override
  bool get canPing => true;
  @override
  Future<LinkAnswer?> ping({bool now = false}) {
    if (_seat == null) return Future.error(StateError('$name isn\'t running'));
    final number = ++_number, done = _pinged[number] = Completer<LinkAnswer?>();
    tell(core.linkedPing(network: there!, number: number, byHand: now).onError((_, _) => _pingedBack(number, null)));
    return done.future;
  }

  void _pingedBack(int number, LinkedAnswer? it) => _pinged.remove(number)?.complete(
    it == null
        ? null
        : LinkAnswer(
            connected: it.connected,
            answered: it.answered,
            heard: maybeTimeAt(it.heard),
            took: it.took == null ? null : Duration(milliseconds: it.took!),
            held: it.held,
            phoneIdle: it.phoneIdle,
            out: it.out,
          ),
  );

  /// Nothing will be said any more of what was asked so far.
  void _letGoOfAsked() {
    for (final number in [..._doing.keys]) {
      _doing.remove(number)?.complete(_away);
    }
    for (final number in [..._asked.keys]) {
      _answered(number, null, '');
    }
    for (final number in [..._pinged.keys]) {
      _pingedBack(number, null);
    }
  }

  // --- the helper ---------------------------------------------------------------------------------------------------

  /// Hears [link], the helper now running, and knows when it ends. Between its start and this nothing may be waited for, or
  /// what it says first is heard by no one.
  @protected
  void listen(HelperLink link) {
    _helper = link;
    _sub = link.heard.listen(heard, onDone: () => ended(link));
    _shown ??= core.linked(there!).listen(_show, onError: (Object e) => debugPrint('$id: $e'));
    tell(core.linkedStarted(there!));
  }

  final _heard = <String>[];
  bool _isTaking = false;

  /// One line from the helper. What comes while the core takes in the lines before goes to it together.
  @protected
  void heard(String line) {
    _heard.add(line);
    if (!_isTaking) unawaited(_takeAll());
  }

  Future<void> _takeAll() async {
    _isTaking = true;
    while (_heard.isNotEmpty) {
      await passOn();
    }
    _isTaking = false;
  }

  /// Gives the core what was heard and it wasn't given yet.
  @protected
  Future<void> passOn() async {
    if (_heard.isEmpty || _seat == null) return _heard.clear();
    final lines = _heard.join('\n');
    _heard.clear();
    await core.linkedCame(there!, lines).catchError((_) => false);
  }

  /// The helper ended (a crash, or the system let it go). What it was signed in to still shows. False for one that was let
  /// go of before.
  @protected
  @mustCallSuper
  bool ended(HelperLink link) {
    if (!identical(_helper, link) || _isDisposed) return false;
    unawaited(passOn());
    _helper = null;
    unawaited(_sub?.cancel());
    _sub = null;
    tell(core.linkedLost(there!));
    _moves();
    return true;
  }

  /// Waits until the helper said whether it is signed in, or ended.
  @protected
  Future<void> untilItStands() => until((it) => it.standing != .away || _helper == null);

  /// Waits for the sign-in under way to end. Whether the account is signed in and nothing went wrong.
  @protected
  Future<bool> untilSignedIn() async {
    await until((it) => it.signing == null);
    if (_state == .signingIn) _state = .signedOut;
    return _state == .ready && news?.why == null;
  }

  Completer<void>? _next;
  void _moves() {
    _next?.complete();
    _next = null;
  }

  @protected
  Future<void> until(bool Function(LinkedNews it) isSo) async {
    while (_seat != null && switch (news) { null => _helper != null, final it => !isSo(it) }) {
      await (_next ??= Completer()).future;
    }
  }

  // --- signing out ---------------------------------------------------------------------------------------------------

  /// Signed out of while the helper was not there to hear it: its session is still on this device, and the next start
  /// would sign in with it again. Kept until a helper has taken the sign-out.
  @protected
  bool get signOutWaits {
    final marker = linkedSignOutMarker(id, true);
    return app?.choice(marker.key, '') == marker.value;
  }

  set signOutWaits(bool waits) {
    if (waits) ConnectionCheck.instance.forget(this);
    if (waits == signOutWaits) return;
    final marker = linkedSignOutMarker(id, waits);
    app?.set(marker.key, marker.value);
  }

  /// Said of a sign-in not begun, the helper still having the session signed out of.
  @protected
  String get stillSignedIn => 'That took too long. Try again.'.t;

  @override
  Future<void> signOut() async {
    signOutWaits = true;
    await letGo();
    _state = isThere ? InboxState.signedOut : InboxState.unavailable;
    _error = null;
    notifyListeners();
  }

  /// Whether the account can be signed in to here.
  @protected
  bool get isThere => _helper != null;

  /// Lets go of all that is held and kept of the account here, and the files brought down for it. The helper is told, or the
  /// next one is.
  @protected
  Future<void> letGo() async {
    _files.clear();
    final app = _app ?? listStore, wasUp = isUp;
    if (app != null) await takeUp(app);
    if (isUp) {
      final end = await does((core, on, number) {
        Future<void> out() => core.linkedSignOut(on, number);
        // The core that failed has begun again, and is told again.
        return out().onError((_, _) => out());
      });
      if (end.refusal == null) signOutWaits = false;
      if (!wasUp) await putDown();
    }
    await forgetFiles();
  }

  @protected
  Future<void> forgetFiles() => forgetHelperFiles(dir);

  // --- what the core shows --------------------------------------------------------------------------------------------

  /// The last that was shown, for what stands in each.
  @protected
  LinkedNews? news;

  @protected
  final rows = <String, LinkedRow>{};
  final _chats = <String, InboxChat>{};

  /// The messages of the chats that were asked for ([messagesOf]), oldest first.
  final _messages = <String, List<InboxMessage>>{};
  final _opened = <String>{};
  @protected
  final people = <String, LinkedFace>{};

  void _show(LinkedNews it) {
    final had = news, was = _state;
    // Someone's first name comes with what they wrote. Another, or a face, may show in any chat.
    final isKnown = it.people.any((one) => one.picture.isNotEmpty || one.contact || people.containsKey(one.id));
    final told = {for (final row in it.rows) row.chat.id, ...it.gone, for (final one in it.lines) one.chat};
    news = it;
    if ((had?.leaving ?? false) && !it.leaving) signOutWaits = false;
    _state = switch (it.standing) {
      .ready => .ready,
      .signedOut => it.signing == null ? .signedOut : .signingIn,
      // What it was signed in to still shows, until it is known better.
      .away => unsaid,
    };
    final wrong = (it.why, it.trouble), isNews = wrong != _wrong;
    _wrong = wrong;
    if (isNews) _error = wordsOf(it.why, it.trouble);
    if (_state != was) {
      if (_state == .ready) _error = null;
      // Whether a chat can be written in goes by it.
      touch();
    }
    take(it);
    stood(was, had);
    final stands = !isNews && _standsAs(had, it), isWide = it.whole || isKnown || it.workspaces != null || it.listings != null || !stands;
    if (it.stage.lists && stands) {
      _tellSoon();
    } else if (told.length == 1 && !isWide) {
      tellAside(() => notifyChat(told.single));
    } else if (told.isNotEmpty || isWide || (it.presence.isEmpty && it.seen.isEmpty)) {
      // Who is active is in no chat's row.
      _telling?.cancel();
      _telling = null;
      tellAside(notifyListeners);
    }
    _moves();
  }

  /// While the list of chats comes, everyone is told of it a few times a second.
  Timer? _telling;
  void _tellSoon() => _telling ??= Timer(const Duration(milliseconds: 40), () {
    _telling = null;
    tellAside(notifyListeners);
  });

  /// Whether an account stands the same in both, whatever is in it.
  static bool _standsAs(LinkedNews? a, LinkedNews b) =>
      a != null &&
      (a.standing, a.name, a.signing, a.stage, a.me, a.own, a.knowsMentions, a.knowsThreads) ==
          (b.standing, b.name, b.signing, b.stage, b.me, b.own, b.knowsMentions, b.knowsThreads);

  /// How it stands while its helper has not said.
  @protected
  InboxState get unsaid => _state == .signingIn ? .signedOut : _state;

  /// Why it is not signed in, or what went wrong last, in the helper's own [words] where it had any.
  @protected
  String? wordsOf(LinkedTrouble? why, String? words) => switch (why) {
    null => words,
    .stillOut => stillSignedIn,
    .removed => '$name signed this device out. Sign in again to carry on.',
    _ => words ?? (_helper == null ? notThere : 'The sign-in did not finish. Try again.'.t),
  };

  /// It stands otherwise than it did, as [was] and [had] say, and nobody was told yet.
  @protected
  void stood(InboxState was, LinkedNews? had) {}

  /// What the helper said that is no part of the account in the core.
  @protected
  void said(String ev, String line) {}

  /// Takes what changed into what the screens read. Until then that is as it was before.
  @protected
  @mustCallSuper
  void take(LinkedNews it) {
    if (it.whole) {
      for (final all in [rows, _chats, _messages, people]) {
        all.clear();
      }
      _opened.clear();
      touch();
    }
    for (final one in it.people) {
      people[one.id] = one;
    }
    for (final row in it.rows) {
      final chat = row.chat.id, had = rows[chat];
      rows[chat] = row;
      if (had != null && _readsAs(had, row)) continue;
      touch(chat);
      if (had?.chat != row.chat) _chats[chat] = chatOf(row.chat);
    }
    for (final chat in it.gone) {
      for (final all in [rows, _chats, _messages]) {
        all.remove(chat);
      }
      _opened.remove(chat);
      touch(chat);
    }
    for (final LinkedLines(:chat, :before, :after, :messages) in it.lines) {
      final had = _messages[chat] ?? const [];
      _messages[chat] = List.unmodifiable([
        ...had.take(before),
        for (final m in messages) messageOf(chat, m),
        ...had.skip(had.length - after),
      ]);
      _opened.add(chat);
      touch(chat);
    }
  }

  /// Whether two of a chat's rows differ in nothing but who writes in it now.
  static bool _readsAs(LinkedRow a, LinkedRow b) =>
      a.chat == b.chat &&
      a.channel == b.channel &&
      (a.workspace, a.kind, a.who, a.personal, a.writes, a.older, a.waits, a.page, a.origin, a.deleted.length, a.news?.id) ==
          (b.workspace, b.kind, b.who, b.personal, b.writes, b.older, b.waits, b.page, b.origin, b.deleted.length, b.news?.id);

  /// What a chat is called that nobody in it gives a name.
  @protected
  String untitled({required bool isGroup}) => '$name ${isGroup ? 'group' : 'chat'}';

  /// Who wrote [m], by name; empty where that isn't known.
  @protected
  String senderOf(LinkedMessage m) => m.name;

  /// Whose profile their name opens; empty for nobody's.
  @protected
  String senderIdOf(LinkedMessage m) => m.from;

  /// Those who gave one reaction, for one that says who.
  @protected
  Future<List<String>> Function()? reactorsOf(String chat, LinkedMessage m, LinkedReaction r) => null;

  /// The line under a chat's name.
  @protected
  String snippetOf(LinkedChat c) =>
      c.invite ? (c.group ? 'Invited you to this room' : 'Wants to chat with you') : _Drawn._line(c.said, c.kind);

  /// What the service itself warns of.
  @protected
  String? flagOf(LinkedChat c) => c.flag;

  InboxChat chatOf(LinkedChat c) => InboxChat(
    network: id,
    id: c.id,
    title: c.title.isNotEmpty ? c.title : untitled(isGroup: c.group),
    date: timeAt(c.at),
    snippet: snippetOf(c),
    unread: c.unread,
    group: c.group,
    avatar: c.picture,
    lastFromMe: c.fromMe,
    pinned: c.pinned,
    service: c.service,
    stranger: c.stranger,
    cold: c.cold,
    flag: flagOf(c),
    muted: c.muted,
    listed: c.listed,
  );

  /// A message as the screens have it.
  InboxMessage messageOf(String chat, LinkedMessage m) {
    final quote = m.quote;
    return InboxMessage(
      id: m.id,
      localId: m.row == m.id ? null : m.row,
      text: m.locked ? 'This message is encrypted and this device has no key for it yet.' : m.text,
      date: timeAt(m.at),
      mine: m.mine,
      sender: m.mine ? '' : senderOf(m),
      senderId: senderIdOf(m),
      state: m.sending ? 'sending' : (m.failed ? 'failed' : 'sent'),
      media: [for (final a in m.media) _Drawn._mediaOf(a)],
      reactions: [
        for (final r in m.reactions) InboxReaction(emoji: r.emoji, count: r.count, mine: r.mine, loadNames: reactorsOf(chat, m, r)),
      ],
      replyTo: quote == null || quote.id.isEmpty ? null : quote.id,
      replyText: quote == null ? null : orNull(_Drawn._line(quote.said, quote.kind)),
      replySender: quote == null ? null : (quote.mine ? 'You' : orNull(quote.name)),
      replyAuthor: quote == null ? null : orNull(quote.author),
      event: m.event,
      edited: m.edited,
      versions: m.versions,
      pinned: m.pinned,
      broadcast: m.broadcast,
      unreadReply: m.unread,
      mentioned: m.namesMe,
      mentions: [for (final a in m.mentions) _Drawn._mentionOf(a)],
      thread: m.thread,
      replyCount: m.replies,
      replyUsers: m.repliers,
      lastReply: maybeTimeAt(m.lastReply),
      cards: [for (final c in m.cards) _Drawn._cardOf(c)],
      cardsOnly: m.cardsOnly,
      stays: m.stays,
      unsends: m.unsends,
    );
  }

  // --- the chats and their messages, as the screens have them ---------------------------------------------------------

  /// Whether a chat is put out of sight.
  @protected
  bool isOff(String chat) => !(rows[chat]?.chat.listed ?? true);

  @override
  InboxChat? chatById(String chatId) => isOff(chatId) ? null : _chats[chatId];

  @override
  List<InboxChat> get chats => chatsWhere((it) => !it.archived);
  @protected
  List<InboxChat> chatsWhere(bool Function(LinkedChat it) shows) => [
    for (final MapEntry(key: id, value: it) in _chats.entries)
      if (shows(rows[id]!.chat) && !isOff(id)) it,
  ]..sort((a, b) => b.date.compareTo(a.date));

  /// What of [chatId] is held here. The first time that is nothing, and the core is asked for it.
  @override
  List<InboxMessage> messagesOf(String chatId) {
    if (_shown != null && _opened.add(chatId)) {
      if (_toOpen.isEmpty) _opening = Future.microtask(_openThem);
      _toOpen.add(chatId);
    }
    return _messages[chatId] ?? const [];
  }

  /// The chats first asked for in one go, which the core is asked for together, and that asking.
  final _toOpen = <String>[];
  Future<void>? _opening;
  Future<void> _openThem() async {
    final chats = [..._toOpen], now = _opening;
    _toOpen.clear();
    if (isUp) await core.linkedOpen(there!, chats).catchError((_) {});
    if (_opening == now) _opening = null;
  }

  /// Those of its messages that are here, without asking for more.
  @protected
  List<InboxMessage> heldIn(String chat) => _messages[chat] ?? const [];

  @override
  bool holds(String chatId) => _messages.containsKey(chatId);

  @override
  Future<List<InboxMessage>> heldMessages(String chatId, {int? newest}) async {
    if (_opening case final opening? when _opened.contains(chatId)) await opening;
    if (_messages[chatId] case final held?) return held;
    if (!isUp) return const [];
    return [for (final m in await core.linkedMessages(network: there!, chat: chatId, newest: newest ?? 0xffffffff)) messageOf(chatId, m)];
  }

  /// Someone's name, empty where it isn't known, and their picture.
  @protected
  String nameOf(String who) => people[who]?.name ?? '';
  @override
  String? faceOf(String user) => orNull(people[user]?.picture ?? '');

  /// The account's id, for a message that stays where it is.
  @override
  String? topicAccountFor(String chat, String message) =>
      (heldIn(chat).where((m) => m.id == message).firstOrNull?.stays ?? false) ? portableAccountId : null;

  /// Whether [chatId] may have messages before the oldest kept here.
  bool hasOlder(String chatId) => rows[chatId]?.older ?? true;

  @override
  Future<void> load(String chatId, {bool older = false}) async {
    if (_state == .ready) await does((core, on, number) => core.linkedLoad(network: on, number: number, chat: chatId, older: older));
  }

  /// The chat open on screen: what arrives in it is not counted unread.
  String? _watching;
  @override
  set watching(String? chatId) {
    if (_watching == chatId) return;
    _watching = chatId;
    if (isUp) tell(core.linkedWatch(there!, chatId));
  }

  @override
  Future<void> markRead(String chatId) => read([chatId], .chat);
  @protected
  Future<void> read(List<String> chats, LinkedReading how) async {
    if (isUp && chats.isNotEmpty) await core.linkedRead(network: there!, chats: chats, how: how);
  }

  // --- sending ------------------------------------------------------------------------------------------------------

  @override
  bool get canReact => true;
  @override
  Future<void> react(String chatId, String messageId, String emoji, {bool remove = false}) async => went(
    await does((core, on, number) => core.linkedReact(network: on, number: number, chat: chatId, id: messageId, emoji: emoji, takes: remove)),
  );

  @override
  bool get canReply => true;
  @override
  Future<void> reply(String chatId, String messageId, String text) => post(chatId, wordsWith(text, target: messageId));
  @override
  Future<void> send(String chatId, String text) => post(chatId, wordsWith(text));

  @protected
  static LinkedWords wordsWith(
    String text, {
    String? target,
    String? thread,
    List<Map<String, Object>> mentions = const [],
    bool notify = false,
    bool broadcast = false,
  }) => (text: text, target: target, thread: thread, mentions: mentionsOf(mentions), notify: notify, broadcast: broadcast);
  @protected
  static List<LinkedMention> mentionsOf(List<Map<String, Object>> all) =>
      [for (final one in all) (start: one['start']! as int, length: one['length']! as int, user: '${one['user']}')];

  /// Sends text: its bubble is shown at once as "sending", then takes the service's id and time, or is marked failed.
  @protected
  Future<void> post(String chatId, LinkedWords words) async {
    if (words.text.trim().isEmpty || _state != .ready) return sendFailed();
    final end = await does((core, on, number) => core.linkedSend(network: on, number: number, chat: chatId, words: words));
    switch (end.refusal) {
      case null:
        return;
      case .chatGone || .messageGone || .unknown:
        went(end);
      case .away || .late:
        _error = end.refusal == .late ? tooLate : notThere;
        notifyListeners();
      case _:
    }
    sendFailed();
  }

  @override
  bool get canSendFiles => true;
  @override
  Future<void> sendFiles(String chatId, List<String> paths, {String caption = '', bool voice = false, bool sticker = false}) async {
    if (_state != .ready) return sendFailed();
    for (final (i, path) in paths.indexed) {
      final words = wordsWith(i == paths.length - 1 ? caption : '');
      try {
        went(await sendFile(chatId, path, words, place: i, voice: voice, sticker: sticker));
      } catch (e) {
        _error = saidBy(e);
        notifyListeners();
        return sendFailed();
      }
    }
  }

  /// Whether a copy of a file that is sent is kept in the account's folder, for its bubble.
  @protected
  bool get keepsSent => true;

  /// Sends one file, that is at [place] among those sent together.
  @protected
  Future<LinkedEnd> sendFile(String chatId, String path, LinkedWords words, {int place = 0, bool voice = false, bool sticker = false}) async {
    final name = path.split(PlatformInfo.pathSeparator).last;
    final kept = keepsSent ? '$dir/files/sent-${DateTime.now().millisecondsSinceEpoch}-$place${keptEnding(name)}' : path;
    final file = (path: path, kept: kept, name: name, voice: voice);
    final copying = keepsSent ? _keepSent(path, kept) : null;
    final end = await does(
      (core, on, number) => core.linkedSendFile(network: on, number: number, chat: chatId, file: file, words: words, sticker: sticker),
    );
    if (copying == null) return end;
    if (end.chat case final chat?) {
      // Whoever sends a file may delete it afterwards.
      if (!await copying) _showItself(file, chat);
    } else {
      // The service says it back by itself, or it did not go.
      copying.then((_) => File(kept).delete()).ignore();
    }
    return end;
  }

  static Future<bool> _keepSent(String path, String kept) async {
    try {
      await File(kept).parent.create(recursive: true);
      await File(path).copy(kept);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The bubble of a [file] sent in [chat] has the file itself, as no copy could be made.
  void _showItself(LinkedFile file, String chat) {
    if (_isDisposed) return;
    for (final it in messagesOf(chat).expand((m) => m.media)) {
      if (it.path == file.kept) tell(core.linkedFileHere(network: there!, file: it.fileId, path: file.path));
    }
  }

  /// An error as the person is shown it: the helper's own words where it gave them.
  @protected
  static String saidBy(Object e) => switch (e) { StateError(:final message) => message, UnsupportedError(message: final message?) => message, _ => '$e' };

  /// Your own message can be unsent for everyone; anyone else's is hidden only here.
  @override
  bool canDeleteForEveryone(String chatId, InboxMessage message) => message.unsends;

  @override
  Future<void> deleteMessage(String chatId, String messageId, {bool forEveryone = false}) async => didOrSay(
    await does((core, on, number) => core.linkedDelete(network: on, number: number, chat: chatId, id: messageId, everyone: forEveryone)),
  );
  @override
  Future<void> deleteChat(String chatId) async =>
      didOrSay(await does((core, on, number) => core.linkedDeleteChat(network: on, number: number, chat: chatId)));

  /// Says why nothing came of it, where the core has not said so itself.
  @protected
  void didOrSay(LinkedEnd end) {
    if (end.refusal != .away && end.refusal != .late) return;
    _error = end.refusal == .late ? tooLate : notThere;
    notifyListeners();
  }

  // --- files --------------------------------------------------------------------------------------------------------

  @override
  void wantFile(int fileId) => unawaited(fileOf(fileId));
  @override
  Future<String?>? bring(int fileId) => fileOf(fileId);

  final _files = <int, String>{};

  /// Files being brought down now, by id: asked for again while one is coming (a picture asks each time it is drawn,
  /// lib/ui/inbox/inbox_ui.dart), the one download is waited for.
  final _fetching = <int, Future<String?>>{};

  @override
  Future<String?> fileOf(int fileId) async {
    // A block, not an arrow: remove's value is this very future, which whenComplete would wait for, forever.
    return _files[fileId] ?? await (_fetching[fileId] ??= _fetch(fileId).whenComplete(() {
      _fetching.remove(fileId);
    }));
  }

  /// Whether a file comes under another name first, so that one that was cut short is not taken for all of it.
  @protected
  bool get bringsInParts => false;

  /// Brings the file [fileId] down through the helper; its path on this device, or null where it can't be had.
  Future<String?> _fetch(int fileId) async {
    if (!isUp) return null;
    final place = await core.linkedFile(there!, fileId);
    if (place == null) return null;
    if (place.local case final local? when File(local).existsSync()) return isHere(fileId, local);
    final path = '$dir/files/${place.name}', here = File(path);
    if (here.existsSync()) {
      if (!bringsInParts || here.lengthSync() >= place.size) {
        await markFoundFile(path);
        return isHere(fileId, path);
      }
      await here.delete().catchError((_) => here);
    }
    await here.parent.create(recursive: true);
    final came = bringsInParts ? File('$path.part') : here;
    final end = await does((core, on, number) => core.linkedBring(network: on, number: number, file: fileId, path: came.path));
    if (end.refusal == null) return brought(fileId, came, path);
    if (bringsInParts) came.delete().ignore();
    // A picture asks for its file as it is drawn, so it does again when its chat is next drawn. Nobody is told, or it
    // would ask without end.
    _error = switch (end.refusal) {
      .away => notThere,
      .late => tooLate,
      .told => end.words,
      _ => _error,
    };
    _wrong = (_wrong.$1, orNull(end.words));
    for (final MapEntry(key: chat, value: all) in _messages.entries) {
      if (all.any((m) => m.media.any((a) => a.fileId == fileId))) touch(chat);
    }
    return null;
  }

  /// A file has come to [came], and is to be at [path].
  @protected
  Future<String?> brought(int fileId, File came, String path) async {
    if (came.path != path) await came.rename(path);
    await markFetchedFile(path);
    return isHere(fileId, path);
  }

  @protected
  Future<String> isHere(int fileId, String path) async {
    _files[fileId] = path;
    if (isUp) await core.linkedFileHere(network: there!, file: fileId, path: path);
    return path;
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    unawaited(putDown());
    unawaited(_sub?.cancel());
    unawaited(_helper?.close());
    super.dispose();
  }
}
