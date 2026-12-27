import 'dart:async';

import 'package:flutter/foundation.dart';

import 'dart:io' show Directory, File;

import '../app_state.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../app/finding.dart';
import '../files/files_store.dart';
import '../files/received_file.dart';
import '../friends/file_card.dart';
import '../friends/friend_files.dart';
import '../platform_info.dart';
import '../voice/voice.dart' show VoiceChannel;
import '../friends/friends.dart';
import '../sms.dart';
import '../chat/sending.dart';
import 'chat_links.dart';
import 'inbox.dart';

typedef MergedChatMember = ({String address, InboxNetwork? network, String chatId, InboxChat? chat, Conversation? text});

/// A linked chat sent a file card, but the separate caption was refused.
/// Retrying the file card as well would deliver duplicate attachments.
class LinkedCaptionFailed implements Exception {
  const LinkedCaptionFailed();
}

/// One person's chats on several networks as one chat.
///
/// It is a network of its own to the screens ([id] 'linked', a chat for each person, by the person's id from
/// [ChatLinks]), so the list draws its row and lib/ui/inbox/inbox_ui.dart its page with the composer every network's chat has.
/// Under that it is its members': a chat on another network, or a conversation with one person kept with the phone's
/// messages (an Uplink friend's, or a number's texts). It is never in [Inbox.networks], so Settings never lists it;
/// [Inbox.named] finds it by its id, so whatever finds a chat's network by its id (marking read, a message kept to send
/// later) finds it too.
///
/// - **History**: every member's messages, oldest first by when each was written, each with [InboxMessage.via] saying
///   where. A message's [InboxMessage.id] is its member's address and its own id, so what is done to it (a reaction, a
///   reply, deleting it) is done on its own network.
/// - **Where the next message goes** ([target]): the member where the conversation was last (the newest message, theirs
///   or yours), unless the person chose another from the dropdown since ([ChatLinks.choose]).
/// - **The list**: one row while two or more of the person's chats are here; a member alone is drawn as itself. Its
///   unread count is its members', summed; its row is pinned where any member is; it is in the Archive once every
///   member is archived, and archiving it archives them all.
class MergedChats extends InboxNetwork {
  MergedChats._();
  static MergedChats instance = MergedChats._();

  @visibleForTesting
  static void reset() => instance = MergedChats._();

  /// Whether [address] is an Uplink friend: their conversation goes over the internet. Replaced in a test.
  static bool Function(String address) isFriend = (address) => Friends.instance.isFriend(address);

  /// Sends [words] to [address]'s conversation: to a friend over the internet, as their own page does, else as a text.
  /// Replaced in a test.
  static Future<void> Function(String address, String words) sendWords = (address, words) => sendTo(core.Asks.together, [address], words, friend: isFriend(address));

  static const networkId = 'linked';

  @override
  String get id => networkId;

  /// Where the next message goes, as the composer says it ("Message on Telegram"): the name of [target]'s network.
  @override
  String get name => _chosenName ?? 'Linked chats';
  String? _chosenName;

  @override
  InboxState get state => InboxState.ready;

  @override
  String? get error => null;

  @override
  String? get account => null;

  // --- the conversations with one person kept with the phone's messages, as the list has them ------------------------

  /// Each one-person conversation the list holds, by its person's address: told by the list as it reads them
  /// (lib/ui/chat/conversations.dart), since the phone's store is read there.
  final Map<String, Conversation> _texts = {};

  /// The list read its conversations: those with one person are kept, by address. Says whether any linked one changed.
  bool noteTexts(Iterable<Conversation> conversations) {
    final batch = conversations.toList(growable: false);
    if (batch.isEmpty) return false;
    final linked = ChatLinks.instance;
    core.MergedPhone snapshot(Conversation c) {
      final address = c.people.firstOrNull?.address;
      final had = _texts[address];
      return (
        people: c.people.length, group: c.group,
        linked: address != null && linked.personOf(ChatLinks.text(address)) != null,
        previous: had != null, dateChanged: had?.date != c.date,
        wordsChanged: had?.snippet != c.snippet, unreadChanged: had?.unread != c.unread,
        archiveChanged: had?.archived != c.archived,
      );
    }
    final plan = core.mergedPhones([for (final c in batch) snapshot(c)]);
    for (final index in plan.keep) {
      final c = batch[index];
      _texts[c.people.first.address] = c;
    }
    if (plan.changed) _changedSoon();
    return plan.changed;
  }

  /// Every one-person conversation the list has told of.
  Iterable<Conversation> get texts => _texts.values;

  /// The one-person conversation with [address], where the list has it.
  Conversation? textOf(String address) => _texts[address];

  /// Told after the frame being built: the list tells of its conversations while it is built.
  bool _due = false;
  void _changedSoon() {
    if (_due) return;
    _due = true;
    scheduleMicrotask(() {
      _due = false;
      notifyListeners();
    });
  }

  // --- members ---------------------------------------------------------------------------------------------------------

  /// One of a person's chats, as it stands here now.
  MergedChatMember? _member(String address) {
    final source = core.mergedAddress(address, false);
    if (source == null) return null;
    final chatId = source.chat;
    if (source.network == null) {
      final c = _texts[chatId];
      return c == null ? null : (address: address, network: null, chatId: chatId, chat: null, text: c);
    }
    final n = Inbox.instance.named(source.network!);
    if (n == null || n.state != InboxState.ready) return null;
    // Listed or archived; one deleted, blocked or held back here (lib/inbox/human_check.dart) is not one of theirs now.
    final c = n.shownChats.where((c) => c.id == chatId).firstOrNull ?? n.archivedChats.where((c) => c.id == chatId).firstOrNull;
    return c == null ? null : (address: address, network: n, chatId: chatId, chat: c, text: null);
  }

  /// [person]'s chats that are here now, in the order they were linked.
  List<MergedChatMember> membersOf(String person) =>
      [for (final a in ChatLinks.instance.membersOf(person)) ?_member(a)];

  /// The person [address] is drawn as, where it is linked to one with another chat here: then the list draws that
  /// person's row and not this chat's own.
  String? foldedInto(String address) {
    final person = ChatLinks.instance.personOf(address);
    if (person == null) return null;
    return chatOf(person)?.id;
  }

  /// Whether the list leaves out [c]'s own row, it being drawn in a person's.
  bool folds(InboxChat c) => c.network != networkId && foldedInto(ChatLinks.chat(c.network, c.id)) != null;

  /// Whether the list leaves out the conversation [c], it being drawn in a person's.
  bool foldsText(Conversation c) => core.mergedPrivate(c.people.length, c.group) && foldedInto(ChatLinks.text(c.people.first.address)) != null;

  /// Where a member is: the network's id, 'uplink' for a friend's conversation, 'sms' for texts.
  static String viaOf(String address) {
    final source = core.mergedAddress(address, false);
    if (source == null) return '';
    if (source.network != null || source.card) return source.via;
    return core.mergedAddress(address, isFriend(source.chat))!.via;
  }

  /// What a member's place is called: its network's name, "Uplink", or "Text message".
  static String placeName(String address) {
    final via = viaOf(address);
    return via == 'uplink' ? 'Uplink' : via == 'sms' ? 'Text message' : (Inbox.instance.named(via)?.name ?? via);
  }

  static bool _archived(MergedChatMember m) =>
      m.text != null ? m.text!.archived : !m.network!.shownChats.any((c) => c.id == m.chatId);

  /// Whether any of [person]'s chats is called something [query] finds: a search for the name they have on one network
  /// finds the chat they are drawn in.
  bool answers(String person, String query) {
    return filterInbox(membersOf(person), query.toLowerCase(),
        (m) => foundBy((m.text?.title ?? m.chat!.title).toLowerCase())).isNotEmpty;
  }

  static DateTime _dateOf(MergedChatMember m) => m.text?.date ?? m.chat!.date;

  static InboxChat lineOf(core.PersonLine line, {DateTime? date}) => InboxChat(
    network: networkId, id: line.id, title: line.title,
    date: date ?? DateTime.fromMillisecondsSinceEpoch(line.at), snippet: line.said,
    unread: line.unread, avatar: line.picture, lastFromMe: line.mine,
    pinned: line.pinned, muted: line.muted,
  );

  InboxChat? _chatOf(String person, List<MergedChatMember> members, {bool? archived}) {
    final line = core.listPerson(
      id: person, page: archived,
      members: [
        for (final m in members) (
          id: m.address, title: m.text?.title ?? m.chat!.title, at: _dateOf(m).microsecondsSinceEpoch,
          said: m.text?.snippet ?? m.chat!.snippet,
          mine: m.chat?.lastFromMe ?? false,
          unread: m.text == null ? m.chat!.unread : m.text!.unread ? 1 : 0,
          picture: m.text?.people.first.photo ?? m.chat?.avatar,
          pinned: m.text?.pinned ?? m.network!.isPinned(m.chat!), muted: m.text?.muted ?? m.chat!.muted,
        ),
      ],
      archived: [for (final m in members) archived != null && _archived(m)],
    );
    return line == null ? null : lineOf(line, date: DateTime.fromMicrosecondsSinceEpoch(line.at));
  }

  /// How many times every linked person's chats have been walked ([_people]): a test counts by it.
  @visibleForTesting
  static int walks = 0;

  /// How many messages have been put together from a member's own ([_as]), counted in debug builds alone: a test counts
  /// by it.
  @visibleForTesting
  static int copies = 0;

  /// Each person with two or more chats here, as a chat: those with any member not archived ([archived] false), or
  /// those with every member archived.
  List<InboxChat> _people({required bool archived}) {
    walks++;
    final out = <InboxChat>[];
    for (final person in ChatLinks.instance.people.keys) {
      final c = _personIn(person, archived: archived);
      if (c != null) out.add(c);
    }
    final order = core.linkedChatOrder([for (final c in out) (at: c.date.microsecondsSinceEpoch, off: false, archived: archived)], archived);
    return [for (final i in order) out[i]];
  }

  /// [person] as [_people] has them; null where they are not among them.
  InboxChat? _personIn(String person, {required bool archived}) => _chatOf(person, membersOf(person), archived: archived);

  /// The open page asks at each build of it: only that person's chats are walked, not everyone's.
  @override
  InboxChat? chatById(String chatId) => chatId.isEmpty ? null : _personIn(chatId, archived: false);

  @override
  List<InboxChat> get chats => _people(archived: false);

  @override
  List<InboxChat> get shownChats => chats;

  @override
  List<InboxChat> get archivedChats => _people(archived: true);

  /// [person] drawn as one chat, archived or not; null where fewer than two of their chats are here.
  InboxChat? chatOf(String person) => _chatOf(person, membersOf(person));

  @override
  int get unreadChats => countUnread(chats, const {});

  // --- where the next message goes -------------------------------------------------------------------------------------

  /// The member [person]'s next message goes to: the one chosen from the dropdown, unless something newer has happened
  /// in another since; else the one with the newest message.
  String? target(String person) => _choice(person).target;

  core.MergedChoice _choice(String person, [String? selecting]) {
    final chosen = ChatLinks.instance.chosen(person);
    return core.mergedChoice(
      members: [for (final m in membersOf(person)) (address: m.address, micros: _dateOf(m).microsecondsSinceEpoch)],
      chosen: chosen?.address, at: chosen?.at.microsecondsSinceEpoch ?? 0, selecting: selecting,
    );
  }

  /// Sends [person]'s next messages on [address], from the dropdown. Kept as a choice even where it is the one already
  /// kept, since a newer message elsewhere may have outdone it ([target]); nothing is written where it is where the next
  /// goes already.
  void choose(String person, String address) {
    if (!_choice(person, address).change) return;
    ChatLinks.instance.choose(person, address);
    notifyListeners();
  }

  /// The member the composer of [person]'s chat writes to, as [name] and the abilities ask it: set by the page.
  String? _writing;
  set writing(String? person) {
    _writing = person;
    final t = person == null ? null : target(person);
    _chosenName = t == null ? null : placeName(t);
  }

  MergedChatMember? get _writer {
    final p = _writing;
    if (p == null) return null;
    final t = target(p);
    return t == null ? null : _member(t);
  }

  @override
  void notifyListeners() {
    // The name the composer says follows the target, which follows what is newest.
    if (_writing != null) writing = _writing;
    super.notifyListeners();
  }

  // --- messages --------------------------------------------------------------------------------------------------------

  /// The parts of a message's id here: its member's address, then its own id.
  static (String, String)? split(String id) => switch (core.mergedKey(id)) {
    null => null,
    final key => (key.address, key.id),
  };

  /// Recover the original text key (including its kind) for a selected
  /// message. The current sending target has no bearing on this lookup.
  static List<int> _smsRows(List<Message> raw, [String? id]) =>
      core.mergedSmsRows([for (final m in raw) (kind: m.kind, id: m.id)], id);

  Message? originalText(String address, String id) {
    final raw = _textRaw[address];
    if (raw == null) return null;
    final index = _smsRows(raw, id).firstOrNull;
    return index == null ? null : raw[index];
  }

  /// Each conversation of texts' messages once read, by address, the oldest first: as the phone gave them, and as
  /// they are drawn here (made again as a picture of theirs is brought down).
  final Map<String, List<Message>> _textRaw = {};
  final Map<String, List<InboxMessage>> _textMessages = {};

  /// Where each file of a conversation of texts is to be had, by its number here: a part of a text the phone keeps
  /// (its id), or a file on a card a friend sent ([FileCard]: its space and the file). And where each is on this
  /// device once brought down.
  final Map<int, Object> _textFiles = {};
  final Map<int, String> _textPaths = {};
  final Map<int, Future<String?>> _textFetching = {};

  /// Reads a part of a text from the phone. Replaced in a test.
  static Future<Uint8List?> Function(int id) readPart = (id) => Sms.instance.part(id);

  /// Brings down a file a friend's card names. Replaced in a test.
  static Future<String> Function(VoiceChannel space, SpaceFile file) fetchCardFile = (space, file) => FilesStore.instance.fetch(space, file);

  /// Sends files to a friend by username, as their conversation does. Replaced in a test.
  static Future<void> Function(String address, List<String> paths) sendFriendFiles = sendFilesToFriend;

  /// Sends files to a number as a picture message, [caption] with them. Replaced in a test.
  static Future<void> Function(String address, String caption, List<String> paths) sendTextFiles =
      (address, caption, paths) => Sms.instance.send([address], caption, attachments: paths);

  /// The files of every member's messages by a number of their own here, and back: two networks may each have a file 7.
  final Map<(String, int), int> _fileIds = {};
  final Map<int, (String, int)> _files = {};
  int _nextFile = 1;
  int _fileOf(String address, int id) => _fileIds[(address, id)] ??= () {
        final n = _nextFile++;
        _files[n] = (address, id);
        return n;
      }();

  /// The messages as last put together, and what they were put together from.
  final Map<String, (String, List<InboxMessage>)> _made = {};
  final Map<String, InboxMessage> _originals = {};

  @override
  List<InboxMessage> messagesOf(String chatId) {
    final members = membersOf(chatId);
    // A network's member by its own chat's stamp ([InboxNetwork.stampFor]): by the whole network's, a word in any other
    // chat there had every message of these put together again, and every row of the open page drawn again (the sixth
    // performance audit, list35). With it what changes without telling anyone: which list of them it hands out
    // ([_listIn]), and the list of those left out here, as by another device's word. Two chats of one network go by the
    // whole of it, as they did: it may not hold both, and each asking would then make both anew.
    final shared = core.mergedSharedSources([for (final m in members) m.address]);
    final key = [
      for (final (index, m) in members.indexed)
        '${m.address}@${switch (m.network) {
          final n? when shared[index] => n.stamp,
          final n? => '${n.stampFor(m.chatId)}/${_listIn(n, m.chatId)}/${identityHashCode(n.localList('deleted_msg_${m.chatId}'))}',
          null => '${viaOf(m.address)}/${identityHashCode(_textMessages[m.address])}',
        }}',
    ].join('|');
    final had = _made[chatId];
    if (had != null && had.$1 == key) return had.$2;
    final originals = [
      for (final m in members) m.network?.shownMessages(m.chatId) ?? _textMessages[m.address] ?? const <InboxMessage>[],
    ];
    final order = core.mergedHistory([
      for (final (i, m) in members.indexed) (
        address: m.address,
        friend: m.network == null && isFriend(m.chatId),
        messages: [for (final x in originals[i])
          (at: x.date.microsecondsSinceEpoch, id: x.id, local: x.localId, reply: x.replyTo, via: x.via)],
      ),
    ]);
    final sorted = <InboxMessage>[];
    for (final e in order) {
      final x = originals[e.source][e.index], m = members[e.source];
      _originals[e.id] = x;
      assert(() {
        copies++;
        return true;
      }());
      sorted.add(_as(x, e, m.address));
    }
    _made[chatId] = (key, sorted);
    return sorted;
  }

  @override
  List<InboxMessage> shownMessages(String chatId) => messagesOf(chatId);

  @override
  bool holds(String chatId) => core.mergedHeld([for (final m in membersOf(chatId)) m.network?.holds(m.chatId)]);

  @override
  Future<List<InboxMessage>> heldMessages(String chatId, {int? newest}) async {
    messagesOf(chatId);
    await Future.wait([for (final m in membersOf(chatId)) ?m.network?.heldMessages(m.chatId)]);
    return messagesOf(chatId);
  }

  /// Which list of [chatId]'s messages [n] hands out now; 0 while there are none. It is another once a picture of
  /// theirs is found on this device, which nobody may be told of.
  static int _listIn(InboxNetwork n, String chatId) {
    final now = n.messagesOf(chatId);
    return now.isEmpty ? 0 : identityHashCode(now);
  }

  InboxMessage _as(InboxMessage x, core.MergedEntry entry, String address) => InboxMessage(
        id: entry.id,
        localId: entry.local,
        text: x.text,
        date: x.date,
        mine: x.mine,
        sender: x.sender,
        state: x.state,
        media: [
          for (final f in x.media)
            InboxMedia(
                kind: f.kind,
                fileId: entry.renumber ? _fileOf(address, f.fileId) : f.fileId,
                mime: f.mime,
                path: f.path,
                name: f.name,
                size: f.size,
                width: f.width,
                height: f.height,
                duration: f.duration,
                thumbId: f.thumbId == null || !entry.renumber ? f.thumbId : _fileOf(address, f.thumbId!),
                thumbPath: f.thumbPath),
        ],
        reactions: x.reactions,
        replyTo: entry.reply,
        replyText: x.replyText,
        replySender: x.replySender,
        event: x.event,
        edited: x.edited,
        versions: x.versions,
        mentions: x.mentions,
        senderId: x.senderId,
        cards: x.cards,
        cardsOnly: x.cardsOnly,
        via: entry.via,
      );

  /// A text of [address]'s conversation as a message of a network's is: its pictures and files as media, a friend's
  /// card of files ([FileCard]) as the files it names.
  InboxMessage fromText(String address, Message m) {
    final card = m.attachments.isEmpty ? FileCard.of(m.body, by: m.outgoing ? 'me' : m.address, at: m.date.millisecondsSinceEpoch) : null;
    InboxMedia media(int key, Object source, {required String kind, String? mime, String? name, int size = 0, int width = 0, int height = 0}) {
      final id = _fileOf(address, key);
      _textFiles[id] = source;
      return InboxMedia(kind: kind, fileId: id, mime: mime, path: _textPaths[id], name: name, size: size, width: width, height: height);
    }

    final row = core.mergedText(address: address, kind: m.kind, id: m.id, via: m.via, state: m.state);
    return InboxMessage(
      id: row.id,
      via: row.via,
      // A card's words are where its files are, for an app that can't draw them: its files are drawn instead.
      text: card != null ? '' : m.body,
      date: m.date,
      mine: m.outgoing,
      state: row.state,
      media: card != null
          ? [
              for (final (i, f) in card.files.indexed)
                // Kept apart from the phone's parts, whose ids are never below zero.
                media(core.mergedCardPart(m.id, i), (FileCard.channelOf(card.seed), f),
                    kind: InboxMedia.kindOf(f.mime), mime: f.mime, name: f.name, size: f.size, width: f.width, height: f.height),
            ]
          : [
              for (final a in m.attachments)
                media(a.id, a.id, kind: core.mergedSmsMedia(mime: a.type, name: a.name, heic: readsHeic()).name, mime: a.type, name: a.name),
            ],
    );
  }

  /// Draws [address]'s conversation of texts again from what the phone gave.
  void _remakeText(String address) {
    final raw = _textRaw[address];
    if (raw == null) return;
    _textMessages[address] = [for (final i in _smsRows(raw)) fromText(address, raw[i])];
  }

  /// The file of a conversation of texts numbered [id] here, brought to this device: a part read from the phone and
  /// kept where a conversation's own files are (lib/ui/chat/text_attachment.dart), or a card's file brought down.
  Future<String?> _textFile(int id) async {
    final had = _textPaths[id];
    if (had != null) return had;
    final source = _textFiles[id];
    String? path;
    try {
      if (source is (VoiceChannel, SpaceFile)) {
        path = await fetchCardFile(source.$1, source.$2);
      } else if (source is int) {
        core.MergedPart part(int? size) => core.mergedPart(tmp: Directory.systemTemp.path, separator: PlatformInfo.pathSeparator, id: source, size: size);
        final file = File(part(null).path);
        if (await file.exists() && part(await file.length()).present) {
          path = file.path;
        } else {
          final bytes = await readPart(source);
          if (bytes != null && part(bytes.length).present) {
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes, flush: true);
            // Drawn at once: a picture doesn't wait for its mark.
            unawaited(markFromInternet(file.path));
            path = file.path;
          }
        }
      }
    } catch (e) {
      debugPrint('linked: a file of a conversation of texts was not brought: $e');
    }
    if (path == null) return null;
    _textPaths[id] = path;
    final address = _files[id]?.$1;
    if (address != null) {
      _remakeText(address);
      notifyListeners();
    }
    return path;
  }

  /// [_textFile], the one bringing waited for by all that ask while it is under way.
  Future<String?> _bringText(int id) => _textFetching[id] ??= _textFile(id).whenComplete(() {
        _textFetching.remove(id);
      });

  StreamSubscription<int>? _smsChanges;

  Future<void> _loadText(String address) async {
    final c = _texts[core.mergedAddress(address, false)?.chat];
    if (c == null) return;
    try {
      final list = await Sms.instance.messages(c.id);
      // The phone gives the newest first.
      _textRaw[address] = list;
      _remakeText(address);
      notifyListeners();
    } catch (e) {
      debugPrint('linked: $address\'s texts were not read: $e');
    }
    _smsChanges ??= Sms.instance.changes.stream.listen((thread) {
      final reload = core.mergedThreads([
        for (final e in _textMessages.keys) (address: e, thread: _texts[core.mergedAddress(e, false)?.chat]?.id),
      ], thread);
      for (final e in reload) {
        unawaited(_loadText(e));
      }
    });
  }

  Iterable<MergedChatMember> _apply(String id, core.MergedAction action) {
    final all = membersOf(id);
    final indices = core.mergedApply(action, [
      for (final m in all) (
        phone: m.text != null, unread: m.text?.unread ?? (m.chat!.unread > 0),
        pinned: m.text?.pinned ?? false, archived: m.text?.archived ?? false,
      ),
    ]);
    return indices.map((i) => all[i]);
  }

  @override
  Future<void> load(String chatId, {bool older = false}) async {
    await Future.wait([for (final m in _apply(chatId, older ? .older : .load))
      m.network?.load(m.chatId, older: older) ?? _loadText(m.address)]);
  }

  @override
  Future<void> markRead(String chatId) async {
    await Future.wait([for (final m in _apply(chatId, .read))
      m.network?.markRead(m.chatId) ?? Sms.instance.markRead(m.text!.id)]);
  }

  /// The person whose chat is open, whose members were told they are watched.
  String? _watched;

  @override
  set watching(String? chatId) {
    final was = _watched;
    _watched = chatId;
    writing = chatId;
    for (final m in membersOf(chatId ?? was ?? '')) {
      if (m.network != null) m.network!.watching = chatId == null ? null : m.chatId;
    }
  }

  @override
  Future<void> send(String chatId, String text) async {
    final t = target(chatId);
    final m = t == null ? null : _member(t);
    if (m == null) throw StateError('None of these chats is signed in');
    if (m.network != null) return m.network!.send(m.chatId, text);
    await sendWords(m.chatId, text);
  }

  /// Files go everywhere a chat's own page sends them: a network's where it can, an Uplink friend's as a card, a number's
  /// as a picture message.
  core.MergedWriter get _capabilities {
    final writer = _writer, service = writer?.network;
    return core.mergedWriter(writer?.address, service == null ? null : (
      files: service.canSendFiles, react: service.canReact, reply: service.canReply,
    ));
  }

  @override
  bool get canSendFiles => _capabilities.files;

  @override
  Future<void> sendFiles(String chatId, List<String> paths, {String caption = '', bool voice = false, bool sticker = false}) async {
    final t = target(chatId);
    final m = t == null ? null : _member(t);
    if (m == null) throw StateError('None of these chats is signed in');
    final n = m.network;
    if (n != null) return n.sendFiles(m.chatId, paths, caption: caption, voice: voice, sticker: sticker);
    // A conversation kept with the phone's messages: to a friend by username as a card of files, then the words; to a
    // number as a picture message with the words.
    if (core.mergedAddress(m.address, false)!.card) {
      final destination = friendDestination(m.chatId);
      await sendFriendFiles(m.chatId, paths);
      final now = friendDestination(m.chatId);
      switch (core.mergedCaption(
        caption: caption, sender: destination.sender, recipient: destination.recipient,
        nowSender: now.sender, nowRecipient: now.recipient,
      )) {
        case .none:
          return;
        case .refuse:
          throw const LinkedCaptionFailed();
        case .send:
          try {
            await sendWords(m.chatId, caption);
          } catch (_) {
            throw const LinkedCaptionFailed();
          }
      }
      return;
    }
    await sendTextFiles(m.chatId, caption, paths);
  }

  /// The member a message here is from, and its own id there.
  (InboxNetwork, String, String)? _on(String messageId) {
    final s = split(messageId);
    return s == null ? null : _onSource(s.$1, s.$2);
  }

  (InboxNetwork, String, String)? _onSource(String address, String message) {
    final m = _member(address);
    return m?.network == null ? null : (m!.network!, m.chatId, message);
  }

  @override
  Future<String?> fileOf(int fileId) async {
    if (_textFiles.containsKey(fileId)) return _textFile(fileId);
    final f = _files[fileId];
    if (f == null) return null;
    return _member(f.$1)?.network?.fileOf(f.$2);
  }

  @override
  void wantFile(int fileId) {
    if (_textFiles.containsKey(fileId)) {
      if (!_textPaths.containsKey(fileId)) unawaited(_bringText(fileId));
      return;
    }
    final f = _files[fileId];
    if (f != null) _member(f.$1)?.network?.wantFile(f.$2);
  }

  @override
  Future<String?>? bring(int fileId) {
    if (_textFiles.containsKey(fileId)) return _bringText(fileId);
    final f = _files[fileId];
    return f == null ? null : _member(f.$1)?.network?.bring(f.$2);
  }

  @override
  bool get canReact => _capabilities.react;

  @override
  List<String> get reactionChoices => _writer?.network?.reactionChoices ?? super.reactionChoices;

  @override
  bool get anyReaction => _writer?.network?.anyReaction ?? super.anyReaction;

  @override
  Future<void> react(String chatId, String messageId, String emoji, {bool remove = false}) {
    final on = _on(messageId);
    if (on == null) return Future.error(UnsupportedError('Reactions can\'t be put on texts from here'));
    return on.$1.react(on.$2, on.$3, emoji, remove: remove);
  }

  @override
  bool get canReply => _capabilities.reply;

  @override
  bool get hasThreads => false;

  @override
  bool get replyIsThread => false;

  (InboxNetwork, String, String)? replySource(String chatId, String messageId) {
    final key = core.mergedKey(messageId);
    if (key == null) return null;
    final source = core.mergedReply(key: messageId, person: chatId, current: ChatLinks.instance.personOf(key.address));
    return source == null ? null : _onSource(source.address, source.id);
  }

  @override
  Future<void> reply(String chatId, String messageId, String text) async {
    final on = replySource(chatId, messageId);
    if (on == null) throw StateError('The original chat is unavailable');
    return on.$1.reply(on.$2, on.$3, text);
  }

  @override
  bool canEdit(String chatId, InboxMessage m) {
    final on = _on(m.id);
    final x = _originals[m.id];
    return on != null && x != null && on.$1.canEdit(on.$2, x);
  }

  @override
  Future<void> editMessage(String chatId, String messageId, String text) {
    final on = _on(messageId);
    if (on == null) return Future.error(UnsupportedError('This message can\'t be changed from here'));
    return on.$1.editMessage(on.$2, on.$3, text);
  }

  @override
  bool canDeleteForEveryone(String chatId, InboxMessage message) {
    final on = _on(message.id);
    final x = _originals[message.id];
    return on != null && x != null && on.$1.canDeleteForEveryone(on.$2, x);
  }

  @override
  Future<void> deleteMessage(String chatId, String messageId, {bool forEveryone = false}) async {
    final on = _on(messageId);
    if (on == null) return;
    return on.$1.deleteMessage(on.$2, on.$3, forEveryone: forEveryone);
  }

  @override
  InboxPresence? presenceOf(String id) {
    final all = [for (final m in membersOf(id)) ?m.network?.presenceOf(m.chatId)];
    final index = core.mergedActive([for (final p in all) (online: p.online, seen: p.lastSeen?.microsecondsSinceEpoch)]);
    return index == null ? null : all[index];
  }

  @override
  Future<void> archive(String chatId, bool archived) async {
    await Future.wait([
      for (final m in _apply(chatId, archived ? .archive : .unarchive))
        m.network?.archive(m.chatId, archived) ?? Sms.instance.archive(m.text!.id, archived),
    ]);
    notifyListeners();
  }

  @override
  Future<void> pin(String chatId, bool pinned) async {
    await Future.wait([
      for (final m in _apply(chatId, pinned ? .pin : .unpin))
        m.network?.pin(m.chatId, pinned) ?? Sms.instance.threadFlag('pinned', m.text!.id, pinned).then((_) => Sms.instance.changes.add(m.text!.id)),
    ]);
    notifyListeners();
  }

  @override
  bool isPinned(InboxChat chat) => chat.pinned;

  @override
  Future<void> deleteChat(String chatId) async {
    final members = _apply(chatId, .delete);
    ChatLinks.instance.separate(chatId);
    await Future.wait([
      for (final m in members)
        if (m.network != null) m.network!.deleteChat(m.chatId) else if (m.text != null) Sms.instance.deleteThread(m.text!.id),
    ]);
    notifyListeners();
  }

  // --- kept up to date -------------------------------------------------------------------------------------------------

  /// What it listens to while anyone listens to it: every network, and the links.
  Listenable? _from;
  int _listeners = 0;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (_listeners++ == 0) {
      _from = Listenable.merge([Inbox.instance.changes, ChatLinks.instance]);
      _from!.addListener(notifyListeners);
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (_listeners > 0 && --_listeners == 0) {
      _from?.removeListener(notifyListeners);
      _from = null;
    }
  }

  @override
  Future<void> start(AppState app) async {}

  @override
  Future<void> signOut() async {}
}
