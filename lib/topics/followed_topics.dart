// Topics a person follows across chats, each a list of references to messages. The words themselves are never saved.
// Kept per account, and the same on its devices (lib/account/shared_parts.dart). The pages are in lib/ui/chat/followed_topics.dart.
import 'dart:convert';
import 'dart:io' show File;

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../account/account.dart';
import '../app_lock/app_lock.dart';
import '../app_state.dart';
import '../circles/circles.dart' show Circles;
import '../chat/effects.dart';
import '../friends/buddies.dart';
import '../inbox/inbox.dart';
import '../inbox/merged_chats.dart';
import '../inbox/scams.dart';
import '../inbox/workspaces.dart';
import '../net/net.dart';
import '../plugins/workspace_access.dart';
import '../sms.dart';
import '../chat/snooze.dart';
import '../standalone/chat_notice.dart';
import '../standalone/friend_directory.dart';
import '../ai/summaries.dart';
import '../voice/channels.dart' show Voice;
import '../voice/hangout.dart' show HangoutMessage;
import '../voice/recorder.dart' show CallRecorder, Recording;
import '../voice/scribe.dart' show CallScribe, SaidLine, Transcript;
import '../voice/voice.dart' show VoiceChannel;

/// The durable part of a source. Its identifier and version come from the
/// same code that reads account snapshots. The six on-disk fields never change.
@immutable
class TopicRef {
  const TopicRef.fromCore(this.value);

  static TopicRef named(core.TopicReference ref) {
    FollowedTopics.debugDigests += 4;
    return TopicRef.fromCore(ref);
  }

  final core.TopicReference value;
  String get provider => value.provider;
  String get scope => value.scope;
  String get chat => value.chat;
  String get message => value.message;
  int get at => value.at;
  String get revision => value.revision;
  String get id => value.id;
  String get version => value.version;

  List<Object> toJson() => (jsonDecode(core.topicWriteRef(value)) as List).cast<Object>();

  static TopicRef from(Object? raw) {
    final ref = core.topicReadRef(jsonEncode(raw));
    if (ref == null) throw const FormatException();
    return TopicRef.fromCore(ref);
  }
}

typedef TopicChange = core.TopicCorrection;

class FollowedTopic {
  FollowedTopic(this.name, this.refs, [this.change, this.suggest = true, this.dismissed = const {}]);

  FollowedTopic._(core.TopicDetails it)
      : name = it.name,
        refs = it.refs.map(TopicRef.fromCore).toList(),
        change = it.change,
        suggest = it.suggest,
        dismissed = it.dismissed.toSet();

  final String name;
  final List<TopicRef> refs;
  final TopicChange? change;
  final bool suggest;
  final Set<String> dismissed;

  FollowedTopic updated(List<TopicRef> sources, TopicChange? confirmed) =>
      FollowedTopic(name, sources, confirmed, suggest, dismissed);

  Map<String, Object?> toJson() => jsonDecode(core.topicWriteDetails((
    name: name, refs: [for (final r in refs) r.value], change: change, suggest: suggest, dismissed: dismissed.toList(),
  ))) as Map<String, Object?>;

  static FollowedTopic from(Map raw) {
    final topics = core.topicSaved(jsonEncode([raw])).topics;
    if (topics.isEmpty) throw const FormatException();
    return FollowedTopic._(topics.single);
  }
}

/// A live, locally resolved quote. Recreate for every visit and before
/// navigation. This object is deliberately never serialized.
class TopicSource {
  TopicSource._(
    this.ref,
    this.words,
    this.title,
    this.author,
    this.mine,
    this.direct, {
    this.conversation,
    this.network,
    this.workspace,
    this.space,
    this.recording,
    this.line,
  });

  final TopicRef ref;
  final String words, title, author;
  final bool mine, direct;
  final Conversation? conversation;
  final InboxNetwork? network;
  final WorkspaceRef? workspace;
  final VoiceChannel? space;
  final Recording? recording;
  final SaidLine? line;

  String get via {
    if (line != null) return 'Call · ${Transcript.clock(line!.start)}';
    final c = conversation;
    if (c != null && !direct && c.groupId == null && !c.people.any((p) => FriendDirectory.isUsername(p.address))) {
      return 'Text message';
    }
    return network?.name ?? 'Uplink';
  }

  String get destination => '$title · $via';
  String get fromAccount => workspace?.account ?? network?.account ?? network?.name ?? Account.instance.address ?? Net.instance.id ?? '';
  bool get canDraft => core.topicCanDraft(
    mine: mine, direct: direct,
    workspace: workspace == null ? null : workspace!.check(network!, WorkspaceEffect.draft) == WorkspaceResult.completed,
  );

  static bool eligibleText(Message m) => core.topicEligibleText(
    kind: m.kind, notice: m.notice != null, missing: m.missing != null, state: m.state,
    outgoing: m.outgoing, blocked: !m.outgoing && Buddies.instance.isBlockedAddress(m.address),
    words: ChatNotice.words(sentWith(m.body).text),
  );

  static bool readable(Conversation c) => core.topicConversation(
    archived: c.archived, ignored: Summaries.ignored(c), snoozed: Snoozed.instance.hides(Snoozed.text(c.id)),
  );

  static TopicSource? text(Conversation c, Message m) {
    if (!eligibleText(m) || !readable(c)) return null;
    final direct = core.topicDirect(group: c.group, people: c.people.length,
        username: c.people.isNotEmpty && FriendDirectory.isUsername(c.people.first.address));
    final words = ChatNotice.words(sentWith(m.body).text);
    final peer = direct ? Buddies.instance.byAddress(c.people.single.address) : null;
    final source = core.topicTextRef(
      message: (chat: '${c.id}', message: m.key, at: m.date.millisecondsSinceEpoch, sender: m.address,
          mine: m.outgoing, words: words, edited: m.edited),
      group: c.group, groupId: c.groupId, people: [for (final p in c.people) p.address],
      friend: peer?.id, contested: peer?.state == Buddies.contestedState,
    );
    if (source == null) return null;
    final ref = TopicRef.named(source);
    return TopicSource._(ref, words, c.title, m.outgoing ? 'You' : (c.group ? m.address : c.title), m.outgoing, direct, conversation: c);
  }

  static TopicSource? linked(InboxNetwork n, String chatId, InboxMessage m, {InboxChat? visible}) {
    if (!core.topicLinkedMessage(
      merged: n is MergedChats, ready: n.state == InboxState.ready, event: m.event,
      id: m.id, threaded: m.thread != null, state: m.state, words: m.shownText, mine: m.mine,
      sender: m.senderId, blocked: !m.mine && m.senderId.isNotEmpty && n.isBlocked(m.senderId),
    )) {
      return null;
    }
    final c = visible ?? n.shownChats.where((c) => c.id == chatId).firstOrNull;
    if (c == null || !core.topicLinkedChat(service: c.service, muted: c.muted, blocked: n.isBlocked(chatId), scam: scamOf(c) != null)) return null;
    final workspaceChat = workspacesOf(n) != null;
    final workspace = workspaceChat ? WorkspaceRef.capture(n, chatId, message: m) : null;
    final source = core.topicLinkedRef(
      message: (chat: chatId, message: m.id, at: m.date.millisecondsSinceEpoch, sender: m.senderId,
          mine: m.mine, words: m.shownText, edited: m.edited),
      network: n.id, account: workspaceChat ? workspace?.handle : n.topicAccountFor(chatId, m.id),
      versions: m.versions.length, permitted: !workspaceChat || workspace?.check(n, WorkspaceEffect.follow) == WorkspaceResult.completed,
    );
    if (source == null) return null;
    return TopicSource._(
      TopicRef.named(source),
      m.shownText,
      c.title,
      m.mine ? 'You' : (m.sender.isEmpty ? c.title : m.sender),
      m.mine,
      !c.group,
      network: n,
      workspace: workspace,
    );
  }

  static bool _visible(VoiceChannel c) {
    final voice = Voice.instance;
    final room = voice.heldHangout(c);
    final me = Net.instance.id;
    final circle = c.circle == null ? null : Circles.instance.circleOf(c);
    final manifest = circle?.manifest;
    return core.topicSpaceVisible(
      signedIn: me != null, archived: voice.archived(c), snoozed: Snoozed.instance.hides(Snoozed.space(c.room)),
      excluded: room?.putOut != null, outside: room?.outOfBlend == true, circle: c.circle != null,
      present: circle?.space(c.seed) != null, removed: manifest?.removed.contains(me) == true,
      kicked: manifest?.kicked.containsKey(me) == true, admins: c.adminsOnlyBy != null,
      admin: me != null && manifest?.canSign(me) == true,
      paid: manifest?.pay?.sellsAccess == true, broken: manifest?.payBroken == true,
    );
  }

  /// What a space's message was last referred to by, and the room it was in then. A message stays the same object
  /// until its words are others, and every space is gone through again for one new message.
  static final _inSpace = Expando<({String room, TopicRef ref})>();

  /// [blocked]: the ids of those blocked, from whoever asks of many messages ([Buddies.isBlocked] walks the friends).
  static TopicSource? inSpace(VoiceChannel c, HangoutMessage m, {Set<String>? blocked}) {
    if (!core.topicSpaceMessage(
      hangout: c.hangout, editable: m.editable, words: m.text,
      blocked: blocked?.contains(m.from) ?? Buddies.instance.isBlocked(m.from), excluded: Circles.instance.putOutOf(c, m.from),
    ) || !_visible(c)) {
      return null;
    }
    final mine = m.from == (Voice.instance.heldHangout(c)?.me ?? Net.instance.id);
    final had = _inSpace[m];
    final TopicRef ref;
    if (had != null && had.room == c.room && had.ref.chat == c.chatRoom) {
      ref = had.ref;
    } else {
      ref = TopicRef.named(core.topicSpaceRef(
        room: c.room, chat: c.chatRoom, message: m.id, at: m.at, sender: m.from, words: m.text, edited: m.edited,
      ));
      _inSpace[m] = (room: c.room, ref: ref);
    }
    return TopicSource._(ref, m.text, c.name, mine ? 'You' : m.name, mine, false, space: c);
  }

  /// A transcript line is addressed by its range and speaker, never by
  /// position in a transcript. The path, space seed and speaker stay local
  /// to the recording. Existing transcripts only have display names, so
  /// do not surface them when a blocked voice cannot be ruled out.
  static TopicSource? moment(Recording r, SaidLine line) => transcriptReader(r)?.call(line);

  /// Whether [line] may be quoted at all: a code said aloud is no one's to read here. Nothing else keeps a line of a
  /// call that may be read ([transcriptReader]) from having a [moment].
  static bool quotable(SaidLine line) => core.recapTopicAllowed(line.text);

  /// Check the file, block list and channel once for a transcript scan.
  static TopicSource? Function(SaidLine)? transcriptReader(Recording r) {
    if (!core.topicTranscript(seed: r.seed, people: r.people.isNotEmpty, blocked: Buddies.instance.blocked.isNotEmpty,
        exists: File(r.path).existsSync())) {
      return null;
    }
    final c = Voice.instance.channels.where((c) => c.seed == r.seed).firstOrNull;
    if (c == null || !_visible(c)) return null;
    return (line) => _moment(r, c, line);
  }

  static TopicSource? _moment(Recording r, VoiceChannel c, SaidLine line) {
    final ref = core.topicCallRef(
      room: c.room, recording: r.id, start: line.start.inMilliseconds, end: line.end.inMilliseconds,
      at: r.at.add(line.start).millisecondsSinceEpoch, speaker: line.who, words: line.text,
    );
    return ref == null ? null : TopicSource._(TopicRef.named(ref), line.text, r.space, line.who, false, false, recording: r, line: line);
  }
}

/// Bound to the owner who opened the surface. A delayed sheet action can't
/// write into the next account, even when both have the same thread ids.
class FollowedTopics {
  FollowedTopics(this.app) : _owner = _current;

  /// Source digests computed when a live quote was first named.
  @visibleForTesting
  static int debugDigests = 0;
  final AppState app;
  final core.TopicOwner? _owner;
  static String? get owner => _current?.digest;

  static core.TopicOwner? get _current {
    final id = Net.instance.id, address = Account.instance.address, locked = AppLock.instance.locked;
    if (_owned case (final i, final a, final l, final value) when i == id && a == address && l == locked) return value;
    final value = core.topicOwner(id: id, address: address, locked: locked);
    _owned = (id, address, locked, value);
    return value;
  }

  static (String?, String?, bool, core.TopicOwner?)? _owned;

  static Listenable get accounts => Listenable.merge([Net.instance, Account.instance, AppLock.instance]);
  bool get active => _owner != null && _owner == _current;
  String get _key => _owner!.key;
  String get snapshot => active ? app.choice(_key, '[]') : '[]';

  // A redraw of an unchanged account must not reparse its references.
  static (String, List<FollowedTopic>, core.TopicSaved)? _decoded;

  List<FollowedTopic> get all {
    if (!active) return [];
    final saved = snapshot;
    if (_decoded case (final words, final topics, _) when words == saved) return topics;
    final view = core.topicSaved(saved);
    final topics = List<FollowedTopic>.unmodifiable(view.topics.map(FollowedTopic._));
    debugDigests += view.topics.fold<int>(0, (sum, topic) => sum + 2 * topic.refs.length);
    _decoded = (saved, topics, view);
    return topics;
  }

  /// A damaged snapshot is distinct from following nothing.
  bool get readable {
    if (!active) return false;
    return all.isNotEmpty || _decoded!.$3.readable;
  }

  core.TopicScan? get scan {
    if (all.isEmpty) return null;
    return core.topicScanOpen(_decoded!.$3.topics);
  }

  /// The account adapter tells the core which local references have tombstones.
  void take(Map<String, List<TopicRef>> refs, Map<String, bool> suggest, bool Function(String name, TopicRef ref) gone) {
    if (!active) return;
    final now = core.topicTake(
      raw: snapshot,
      more: [for (final e in refs.entries) (name: e.key, refs: [for (final r in e.value) r.value])],
      choices: [for (final e in suggest.entries) (name: e.key, suggest: e.value)],
      removed: [for (final t in all) (name: t.name, refs: [for (final r in t.refs) if (gone(t.name, r)) r.value])],
    );
    if (now != null) app.set(_key, now);
  }

  FollowedTopic? named(String name) => all.where((t) => t.name == name).firstOrNull;

  bool _edit(String action, String name, List<TopicRef> refs, {bool flag = false,
      Iterable<TopicSource?> visible = const [], TopicChange? change}) {
    if (!active) return false;
    final next = core.recapEditTopics(snapshot, (
      action: action, name: name, refs: [for (final r in refs) r.value],
      visible: [for (final source in visible) if (source != null) source.ref.value],
      flag: flag, earlier: change?.earlier ?? '', later: change?.later ?? '',
    ));
    if (next == null) return false;
    if (next.save case final value?) app.set(_key, value);
    return true;
  }

  void remove(String name, [TopicRef? ref]) => _edit('remove', name, [?ref]);
  void suggestions(String name, bool on) => _edit('suggest', name, [], flag: on);
  void dismiss(String name, TopicRef ref) => _edit('dismiss', name, [ref]);

  /// Only look at conversations chosen by the user, and only at locally
  /// held messages. Never call load, markRead or the summarizer.
  static final textLimit = core.topicTextLimit();
  static Future<TopicSource?> readText(int thread, String key) async => (await _readThread(thread, {key}))[key];

  static Future<Map<String, TopicSource?>> _readThread(int thread, Set<String> keys) async {
    try {
      final c = await Sms.instance.conversation(thread, localOnly: true);
      if (c == null || !TopicSource.readable(c)) return {};
      final messages = await Sms.instance.messages(thread, limit: textLimit, localOnly: true);
      final positions = core.topicTextRows(keys.toList(), [for (final m in messages) m.key]);
      return {for (final i in positions) messages[i].key: TopicSource.text(c, messages[i])};
    } catch (_) {
      return {};
    }
  }

  Future<TopicSource?> resolve(TopicRef ref) async => (await resolveAll([ref]))[ref.id];

  /// Read each selected thread once. Check live adapters *after* waiting
  /// for the phone, in case an account or a quote changed in the meantime.
  Future<Map<String, TopicSource?>> resolveAll(List<TopicRef> refs) async {
    if (!active) return {};
    final lookups = core.topicLookups([for (final r in refs) r.value]);
    final texts = <String, Map<String, TopicSource?>>{};
    for (final entry in lookups.texts) {
      if (!active) return {};
      texts[entry.chat] = await _readThread(entry.id, entry.messages.toSet());
    }
    for (final entry in lookups.chats) {
      if (!active) return {};
      final n = Inbox.instance.named(entry.network), chat = entry.chat;
      if (n == null || n.holds(chat)) continue;
      n.messagesOf(chat);
      await n.heldMessages(chat);
    }
    if (!active) return {};
    final rows = <String, TopicSource?>{};
    final transcripts = <String, Transcript?>{};
    for (final (i, ref) in refs.indexed) {
      final candidates = switch (lookups.kinds[i]) {
        core.TopicLookupKind.text => [texts[ref.chat]?[ref.message]],
        core.TopicLookupKind.space => [_space(ref)],
        core.TopicLookupKind.call => _moments(ref, transcripts),
        core.TopicLookupKind.linked => [_linked(ref)],
      };
      final match = core.topicMatchSource(ref.id, [for (final source in candidates) source?.ref.id]);
      rows[ref.id] = match == null ? null : candidates[match];
    }
    return rows;
  }

  TopicSource? _space(TopicRef ref) {
    final c = Voice.instance.channels.where((c) => c.hangout && c.chatRoom == ref.chat).firstOrNull;
    if (c == null) return null;
    final m = Voice.instance.messagesIn(c).where((m) => m.id == ref.message).firstOrNull;
    return m == null ? null : TopicSource.inSpace(c, m);
  }

  List<TopicSource?> _moments(TopicRef ref, Map<String, Transcript?> transcripts) {
    final r = CallRecorder.instance.kept.where((r) => r.id == ref.chat).firstOrNull;
    if (r == null) return const [];
    final transcript = transcripts.putIfAbsent(r.id, () => CallScribe.instance.of(r));
    final lines = transcript?.lines ?? const <SaidLine>[];
    final positions = core.topicMoments(
      recordedUs: r.at.microsecondsSinceEpoch, offsetsUs: [for (final line in lines) line.start.inMicroseconds], at: ref.at,
    );
    return [for (final i in positions) TopicSource.moment(r, lines[i])];
  }

  TopicSource? _linked(TopicRef ref) {
    final n = Inbox.instance.named(ref.provider);
    if (n == null || n.state != InboxState.ready) return null;
    final m = n.shownMessages(ref.chat).where((m) => m.id == ref.message).firstOrNull;
    return m == null ? null : TopicSource.linked(n, ref.chat, m);
  }

  Future<bool> attach(String name, TopicRef ref, {bool suggestion = false}) async =>
      _edit('attach', name, [ref], flag: suggestion, visible: [await resolve(ref)]);

  Future<bool> reviewEdit(String name, TopicRef current) async =>
      _edit('review', name, [current], visible: [await resolve(current)]);

  Future<bool> confirm(String name, TopicRef before, TopicRef after, {bool suggestion = false}) async =>
      _edit('confirm', name, [before, after], flag: suggestion, visible: (await resolveAll([before, after])).values);

  void undoChange(String name) => _edit('undo', name, []);

  Future<TopicSource?> destination(String name, TopicChange change, {required TopicRef to}) async {
    final refs = core.topicDestinationRefs(raw: snapshot, name: name, change: change, to: to.value);
    if (refs == null) return null;
    final rows = await resolveAll(refs.map(TopicRef.fromCore).toList());
    final target = rows[to.id];
    if (target == null || !target.canDraft) return null;
    return _edit('destination', name, [to], visible: rows.values, change: change) ? target : null;
  }
}
