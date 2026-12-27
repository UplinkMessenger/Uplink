// Topics a person follows across chats, each a list of references to messages. The words themselves are never saved.
// Kept per account, and the same on its devices (lib/account/shared_parts.dart). The pages are in lib/ui/chat/followed_topics.dart.
import 'dart:convert';
import 'dart:io' show File;

import 'package:crypto/crypto.dart';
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
import '../plugins/pack/format.dart' show packMayHoldCode;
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

String _digest(List<Object?> values) {
  FollowedTopics.debugDigests++;
  return sha256.convert(utf8.encode(jsonEncode(values))).toString();
}

/// The durable part of a source. No copy of its words, quoted reply, display
/// names, recipient address, network credentials or generated summary.
@immutable
class TopicRef {
  TopicRef._(this.provider, this.scope, this.chat, this.message, this.at, this.revision);
  final String provider, scope, chat, message, revision;
  final int at;

  late final String id = _digest([provider, scope, chat, message, at]);
  late final String version = _digest([id, revision]);

  List<Object> toJson() => [provider, scope, chat, message, at, revision];

  static TopicRef from(Object? raw) => switch (raw) {
    [String n, String account, String c, String m, int t, String rev] => TopicRef._(n, account, c, m, t, rev),
    _ => throw const FormatException(),
  };
}

typedef TopicChange = ({String earlier, String later});

class FollowedTopic {
  FollowedTopic(this.name, this.refs, [this.change, this.suggest = true, this.dismissed = const {}]);
  final String name;
  final List<TopicRef> refs;
  final TopicChange? change;
  final bool suggest;
  final Set<String> dismissed;

  FollowedTopic updated(List<TopicRef> sources, TopicChange? confirmed) => FollowedTopic(name, sources, confirmed, suggest, dismissed);

  Map<String, Object?> toJson() => {
    'name': name,
    'refs': refs,
    if (change case final c?) 'change': [c.earlier, c.later],
    if (!suggest) 'suggest': false,
    if (dismissed.isNotEmpty) 'dismissed': dismissed.toList(),
  };

  static FollowedTopic from(Map raw) {
    final refs = (raw['refs'] as List).map(TopicRef.from).toList();
    final change = switch (raw['change']) {
      [String a, String b] => (earlier: a, later: b),
      _ => null,
    };
    return FollowedTopic(
      raw['name'] as String,
      refs,
      change,
      raw['suggest'] != false,
      (raw['dismissed'] as List? ?? const []).whereType<String>().toSet(),
    );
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
  bool get canDraft =>
      mine && direct && (workspace == null || workspace!.check(network!, WorkspaceEffect.draft) == WorkspaceResult.completed);

  static bool _allowed(String words) => words.trim().isNotEmpty && core.signInCode(words) == null && !packMayHoldCode(words);

  static bool eligibleText(Message m) =>
      m.kind != 'pending' &&
      m.notice == null &&
      m.missing == null &&
      !const {'failed', 'waiting', 'sending', 'pending', 'queued', 'pending_download', 'downloading'}.contains(m.state) &&
      (m.outgoing || !Buddies.instance.isBlockedAddress(m.address)) &&
      _allowed(ChatNotice.words(sentWith(m.body).text));

  static TopicSource? text(Conversation c, Message m) {
    if (!eligibleText(m) || c.archived || Summaries.ignored(c) || Snoozed.instance.hides(Snoozed.text(c.id))) {
      return null;
    }
    final direct = !c.group && c.people.length == 1 && FriendDirectory.isUsername(c.people.single.address);
    // A phone number can fall back to another transport. Offer drafts only
    // for an Uplink username, which the composer never sends by SMS.
    final words = ChatNotice.words(sentWith(m.body).text);
    final peer = direct ? Buddies.instance.byAddress(c.people.single.address) : null;
    if (peer?.state == Buddies.contestedState) return null;
    final scope = _digest([c.groupId, if (!c.group) ...c.people.map((p) => p.address), peer?.id, m.address, m.outgoing]);
    final ref = TopicRef._('text', scope, '${c.id}', m.key, m.date.millisecondsSinceEpoch, _digest([scope, words, m.edited]));
    return TopicSource._(ref, words, c.title, m.outgoing ? 'You' : (c.group ? m.address : c.title), m.outgoing, direct, conversation: c);
  }

  static TopicSource? linked(InboxNetwork n, String chatId, InboxMessage m, {InboxChat? visible}) {
    if (n is MergedChats ||
        n.state != InboxState.ready ||
        m.event ||
        m.id.isEmpty ||
        m.thread != null ||
        m.state == 'sending' ||
        m.state == 'failed' ||
        !_allowed(m.shownText) ||
        (!m.mine && m.senderId.isNotEmpty && n.isBlocked(m.senderId))) {
      return null;
    }
    final c = visible ?? n.shownChats.where((c) => c.id == chatId).firstOrNull;
    if (c == null || c.service || c.muted || n.isBlocked(chatId) || scamOf(c) != null) return null;
    WorkspaceRef? workspace;
    String? account;
    if (workspacesOf(n) != null) {
      workspace = WorkspaceRef.capture(n, chatId, message: m);
      if (workspace?.check(n, WorkspaceEffect.follow) != WorkspaceResult.completed) return null;
      account = workspace!.handle;
    } else {
      account = n.topicAccountFor(chatId, m.id);
    }
    if (account == null || account.isEmpty) return null;
    final scope = _digest([n.id, account, m.senderId, m.mine]);
    final ref = TopicRef._(
      n.id,
      scope,
      chatId,
      m.id,
      m.date.millisecondsSinceEpoch,
      _digest([scope, m.shownText, m.edited, m.versions.length]),
    );
    return TopicSource._(
      ref,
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
    if (me == null ||
        voice.archived(c) ||
        Snoozed.instance.hides(Snoozed.space(c.room)) ||
        room?.putOut != null ||
        room?.outOfBlend == true) {
      return false;
    }
    if (c.circle == null) return true;
    final circle = Circles.instance.circleOf(c);
    return circle != null &&
        circle.space(c.seed) != null &&
        !circle.manifest.removed.contains(me) &&
        !circle.manifest.kicked.containsKey(me) &&
        (c.adminsOnlyBy == null || circle.manifest.canSign(me)) &&
        (circle.manifest.pay == null || !circle.manifest.pay!.sellsAccess) &&
        !circle.manifest.payBroken;
  }

  /// What a space's message was last referred to by, and the room it was in then. A message stays the same object
  /// until its words are others, and every space is gone through again for one new message.
  static final _inSpace = Expando<({String room, TopicRef ref})>();

  /// [blocked]: the ids of those blocked, from whoever asks of many messages ([Buddies.isBlocked] walks the friends).
  static TopicSource? inSpace(VoiceChannel c, HangoutMessage m, {Set<String>? blocked}) {
    if (!c.hangout ||
        !m.editable ||
        !_allowed(m.text) ||
        !_visible(c) ||
        (blocked?.contains(m.from) ?? Buddies.instance.isBlocked(m.from)) ||
        Circles.instance.putOutOf(c, m.from)) {
      return null;
    }
    final mine = m.from == (Voice.instance.heldHangout(c)?.me ?? Net.instance.id);
    final had = _inSpace[m];
    final TopicRef ref;
    if (had != null && had.room == c.room && had.ref.chat == c.chatRoom) {
      ref = had.ref;
    } else {
      ref = TopicRef._('space', _digest([c.room, m.from]), c.chatRoom, m.id, m.at, _digest([c.room, m.from, m.text, m.edited]));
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
  static bool quotable(SaidLine line) => _allowed(line.text);

  /// Check the file, block list and channel once for a transcript scan.
  static TopicSource? Function(SaidLine)? transcriptReader(Recording r) {
    if (r.seed.isEmpty || r.people.isEmpty || Buddies.instance.blocked.isNotEmpty || !File(r.path).existsSync()) {
      return null;
    }
    final c = Voice.instance.channels.where((c) => c.seed == r.seed).firstOrNull;
    if (c == null || !_visible(c)) return null;
    return (line) => _moment(r, c, line);
  }

  static TopicSource? _moment(Recording r, VoiceChannel c, SaidLine line) {
    if (!_allowed(line.text)) return null;
    final range = '${line.start.inMilliseconds}:${line.end.inMilliseconds}';
    final ref = TopicRef._(
      'call',
      _digest([c.room, r.id, line.who]),
      r.id,
      range,
      r.at.add(line.start).millisecondsSinceEpoch,
      _digest([r.id, range, line.text]),
    );
    return TopicSource._(ref, line.text, r.space, line.who, false, false, recording: r, line: line);
  }
}

/// Bound to the owner who opened the surface. A delayed sheet action can't
/// write into the next account, even when both have the same thread ids.
class FollowedTopics {
  FollowedTopics(this.app) : _owner = owner;

  /// How many hashes sources, owners and their revisions have been named by, for a test to count.
  @visibleForTesting
  static int debugDigests = 0;
  final AppState app;
  final String? _owner;
  static String? get owner {
    final id = Net.instance.id;
    if (id == null || id.isEmpty || AppLock.instance.locked) return null;
    final address = Account.instance.address;
    if (_owned case (final i, final a, final digest) when i == id && a == address) return digest;
    final digest = _digest([id, address]);
    _owned = (id, address, digest);
    return digest;
  }

  static (String, String?, String)? _owned;

  static Listenable get accounts => Listenable.merge([Net.instance, Account.instance, AppLock.instance]);
  bool get active => _owner != null && _owner == owner;
  String get _key => 'local_topics_v1_$_owner';
  String get snapshot => active ? app.choice(_key, '[]') : '[]';

  // The topics last read, by the words they are kept as: TL;DR asks for them each time it is drawn, and each of their
  // references works out its hashes once.
  static (String, List<FollowedTopic>)? _decoded;

  List<FollowedTopic> get all {
    if (!active) return [];
    final saved = snapshot;
    if (_decoded case (final words, final topics) when words == saved) return topics;
    try {
      final topics = List<FollowedTopic>.unmodifiable((jsonDecode(saved) as List).map((r) => FollowedTopic.from(r as Map)));
      _decoded = (saved, topics);
      return topics;
    } catch (_) {
      return [];
    }
  }

  /// Whether what is kept can be read: [all] is empty where it can't, which is not the same as following nothing.
  bool get readable => active && (snapshot == '[]' || all.isNotEmpty);

  /// Takes the account's topics: [refs] by the topic, whether each suggests more, and which of those here were taken
  /// away. What only this device can have in one stays in it.
  void take(Map<String, List<TopicRef>> refs, Map<String, bool> suggest, bool Function(String name, TopicRef ref) gone) {
    if (!active) return;
    final next = <FollowedTopic>[];
    for (final t in all) {
      final more = refs[t.name] ?? const [];
      final kept = [for (final r in t.refs) if (!gone(t.name, r)) r], had = {for (final r in kept) r.id};
      final joined = [...kept, for (final r in more) if (!had.contains(r.id)) r];
      if (joined.isEmpty) continue;
      final left = {for (final r in joined) r.version}, c = t.change;
      next.add(FollowedTopic(t.name, joined, c != null && left.containsAll([c.earlier, c.later]) ? c : null, suggest[t.name] ?? t.suggest, t.dismissed));
    }
    final here = {for (final t in all) t.name};
    for (final e in refs.entries) {
      if (!here.contains(e.key) && e.value.isNotEmpty) next.add(FollowedTopic(e.key, e.value, null, suggest[e.key] ?? true));
    }
    final now = jsonEncode(next);
    if (now != jsonEncode(all)) app.set(_key, now);
  }

  FollowedTopic? named(String name) => all.where((t) => t.name == name).firstOrNull;

  void _save(FollowedTopic topic) {
    if (!active) return;
    final rest = all.where((t) => t.name != topic.name);
    app.set(_key, jsonEncode([if (topic.refs.isNotEmpty) topic, ...rest]));
  }

  void remove(String name, [TopicRef? ref]) {
    final topic = named(name);
    if (topic == null) return;
    final refs = topic.refs.where((r) => ref != null && r.id != ref.id).toList();
    final c = topic.change;
    _save(topic.updated(refs, c != null && (c.earlier == ref?.version || c.later == ref?.version) ? null : c));
    if (ref != null && refs.isNotEmpty) dismiss(name, ref);
  }

  void suggestions(String name, bool on) {
    final t = named(name);
    if (t != null) _save(FollowedTopic(name, t.refs, t.change, on, t.dismissed));
  }

  void dismiss(String name, TopicRef ref) {
    final t = named(name);
    if (t == null) return;
    // Only a revision fingerprint is remembered. An edit can be relevant again.
    final hidden = {ref.version, ...t.dismissed.take(199)};
    _save(FollowedTopic(name, t.refs, t.change, t.suggest, hidden));
  }

  /// Only look at conversations chosen by the user, and only at locally
  /// held messages. Never call load, markRead or the summarizer.
  static const textLimit = 1500;
  static Future<TopicSource?> readText(int thread, String key) async => (await _readThread(thread, {key}))[key];

  static Future<Map<String, TopicSource?>> _readThread(int thread, Set<String> keys) async {
    try {
      final c = await Sms.instance.conversation(thread, localOnly: true);
      if (c == null || c.archived || Summaries.ignored(c)) return {};
      final messages = await Sms.instance.messages(thread, limit: textLimit, localOnly: true);
      return {
        for (final m in messages)
          if (keys.contains(m.key)) m.key: TopicSource.text(c, m),
      };
    } catch (_) {
      return {};
    }
  }

  Future<TopicSource?> resolve(TopicRef ref) async => (await resolveAll([ref]))[ref.id];

  /// Read each selected thread once. Check live adapters *after* waiting
  /// for the phone, in case an account or a quote changed in the meantime.
  Future<Map<String, TopicSource?>> resolveAll(List<TopicRef> refs) async {
    if (!active) return {};
    final threads = <String, Set<String>>{};
    for (final r in refs) {
      if (r.provider == 'text') (threads[r.chat] ??= {}).add(r.message);
    }
    final texts = <String, Map<String, TopicSource?>>{};
    for (final entry in threads.entries) {
      if (!active) return {};
      final id = int.tryParse(entry.key);
      if (id != null) texts[entry.key] = await _readThread(id, entry.value);
    }
    // The page that shows a message of another app draws it from its chat, which is held from here on.
    for (final (network, chat) in {for (final r in refs) (r.provider, r.chat)}) {
      final n = Inbox.instance.named(network);
      if (n == null || n.holds(chat)) continue;
      n.messagesOf(chat);
      await n.heldMessages(chat);
    }
    if (!active) return {};
    final rows = <String, TopicSource?>{};
    final transcripts = <String, Transcript?>{};
    for (final ref in refs) {
      final s = ref.provider == 'text' ? (texts[ref.chat]?[ref.message]) : _held(ref, transcripts);
      rows[ref.id] = s?.ref.id == ref.id ? s : null;
    }
    return rows;
  }

  TopicSource? _held(TopicRef ref, Map<String, Transcript?> transcripts) {
    if (ref.provider == 'space') {
      final c = Voice.instance.channels.where((c) => c.hangout && c.chatRoom == ref.chat).firstOrNull;
      if (c == null) return null;
      final m = Voice.instance.messagesIn(c).where((m) => m.id == ref.message).firstOrNull;
      return m == null ? null : TopicSource.inSpace(c, m);
    } else if (ref.provider == 'call') {
      final r = CallRecorder.instance.kept.where((r) => r.id == ref.chat).firstOrNull;
      if (r == null) return null;
      final transcript = transcripts.putIfAbsent(r.id, () => CallScribe.instance.of(r));
      for (final line in transcript?.lines ?? const <SaidLine>[]) {
        if (r.at.add(line.start).millisecondsSinceEpoch != ref.at) continue;
        final source = TopicSource.moment(r, line);
        if (source?.ref.id == ref.id) return source;
      }
      return null;
    } else {
      final n = Inbox.instance.named(ref.provider);
      if (n == null || n.state != InboxState.ready) return null;
      final m = n.shownMessages(ref.chat).where((m) => m.id == ref.message).firstOrNull;
      return m == null ? null : TopicSource.linked(n, ref.chat, m);
    }
  }

  Future<bool> attach(String name, TopicRef ref, {bool suggestion = false}) async {
    name = name.trim();
    if (name.isEmpty || name.length > 80 || (await resolve(ref))?.ref.version != ref.version || !active) return false;
    final topic = named(name);
    if (suggestion && (topic == null || !topic.suggest || topic.dismissed.contains(ref.version))) return false;
    final refs = [
      for (final r in topic?.refs ?? <TopicRef>[])
        if (r.id != ref.id) r,
      ref,
    ]..sort((a, b) => a.at != b.at ? a.at.compareTo(b.at) : a.id.compareTo(b.id));
    _save(topic?.updated(refs, topic.change) ?? FollowedTopic(name, refs));
    return true;
  }

  Future<bool> reviewEdit(String name, TopicRef current) async {
    if ((await resolve(current))?.ref.version != current.version) return false;
    final topic = named(name);
    if (topic == null || !topic.refs.any((r) => r.id == current.id)) return false;
    final refs = [for (final r in topic.refs) r.id == current.id ? current : r];
    final change = topic.change;
    final versions = refs.map((r) => r.version).toSet();
    _save(topic.updated(refs, change != null && versions.containsAll([change.earlier, change.later]) ? change : null));
    return true;
  }

  Future<bool> confirm(String name, TopicRef before, TopicRef after, {bool suggestion = false}) async {
    final rows = await resolveAll([before, after]);
    if (before.at >= after.at || rows[before.id]?.ref.version != before.version || rows[after.id]?.ref.version != after.version) {
      return false;
    }
    final topic = named(name);
    if (topic == null || !topic.refs.any((r) => r.id == before.id)) return false;
    final add = !topic.refs.any((r) => r.id == after.id);
    if (add && (!suggestion || !topic.suggest || topic.dismissed.contains(after.version))) return false;
    final refs = [
      for (final r in topic.refs)
        if (r.id == before.id) before else if (r.id == after.id) after else r,
      if (add) after,
    ]..sort((a, b) => a.at.compareTo(b.at));
    _save(topic.updated(refs, (earlier: before.version, later: after.version)));
    return true;
  }

  void undoChange(String name) {
    final topic = named(name);
    if (topic != null) _save(topic.updated(topic.refs, null));
  }

  /// Both quotes and the separately chosen outgoing message must still
  /// exist in this topic, unchanged, under their original accounts.
  Future<TopicSource?> destination(String name, TopicChange change, {required TopicRef to}) async {
    final topic = named(name);
    if (topic == null || topic.change != change) return null;
    final a = topic.refs.where((r) => r.version == change.earlier).firstOrNull;
    final b = topic.refs.where((r) => r.version == change.later).firstOrNull;
    if (a == null || b == null || a.at >= b.at || to.at >= b.at || !topic.refs.any((r) => r.version == to.version)) {
      return null;
    }
    final rows = await resolveAll([a, b, if (to.version != a.version) to]);
    final earlier = rows[a.id], later = rows[b.id], target = rows[to.id];
    if (named(name)?.change != change ||
        target == null ||
        !target.canDraft ||
        target.ref.version != to.version ||
        earlier?.ref.version != change.earlier ||
        later?.ref.version != change.later) {
      return null;
    }
    return target;
  }
}
