/// Prepare the sections most likely to be read next. Calls never open a
/// screen, subscribe as a reader, mark a conversation read or join a room.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' show ChatKind, withRows;

import '../ai/qwen.dart';
import '../ai/summary_pacer.dart';
import '../app/app_seen.dart';
import '../app_state.dart';
import '../claude/claude_network.dart' show ClaudeNetwork;
import '../chat/open_chat.dart';
import '../friends/buddies.dart' show Buddies;
import '../inbox/inbox.dart';
import '../inbox/merged_chats.dart';
import '../inbox/scams.dart' show scamOf;
import '../inbox/threads.dart';
import '../inbox/workspaces.dart';
import '../perf/profile.dart';
import '../platform_info.dart';
import '../sms.dart';
import '../chat/snooze.dart';
import '../ai/summaries.dart';
import '../ui/chat/chat_rail.dart' show ChatRail, RailMark;
import '../voice/channels.dart' show Voice;
import '../voice/hangout.dart' show HangoutMessage;
import '../voice/voice.dart' show VoiceChannel;
import 'chat_map_data.dart';
import 'chat_topics.dart';

class ChatMapWarmup {
  ChatMapWarmup({bool? phone}) : _phone = phone ?? (PlatformInfo.isAndroid || PlatformInfo.isIOS);
  final bool _phone;
  static final instance = ChatMapWarmup();

  AppState? _app;
  Listenable? _changes;
  Timer? _timer;
  bool _running = false, _fetching = false, _enabled = false;
  int _generation = 0;
  final _pending = <String, FutureOr<void> Function()>{};
  final _history = <String, Future<void> Function()>{};
  final _requested = <String, DateTime>{};
  final _readInbox = <String, (InboxNetwork, String?, int)>{};
  final _readSpaces = <String, int>{};
  final _readTexts = <int, (DateTime, String, bool)>{};
  String _blocked = '';
  List<Conversation> _texts = const [];
  final _joined = <String, (String, List<WorkspaceChannel>)>{};
  final _nearby = <(String, String)>{};
  final _nearbySpaces = <String>{};

  /// How many chats were taken up to be looked at, in debug builds alone: a test counts by it
  /// (test/topics/perf_audit6_topics_test.dart).
  @visibleForTesting
  static int debugTasks = 0;

  void start(AppState app) {
    if (identical(_app, app)) return;
    if (_app != null) dispose();
    _app = app;
    if (_phone) {
      AppSeen.follow();
      AppSeen.front.addListener(_settings);
    }
    // MergedChats also forwards Inbox changes and changes to linked accounts.
    _changes = Listenable.merge([MergedChats.instance, ...ClaudeNetwork.visible, Voice.instance, Snoozed.instance])
      ..addListener(_schedule);
    _blocked = _blockedNow();
    Buddies.instance.addListener(_friendsChanged);
    app.addListener(_settings);
    Summaries.instance.addListener(_settings);
    Qwen.instance.summaryChanges.addListener(_resetModel);
    _settings();
  }

  void dispose() {
    if (_phone) AppSeen.front.removeListener(_settings);
    _changes?.removeListener(_schedule);
    Buddies.instance.removeListener(_friendsChanged);
    _app?.removeListener(_settings);
    Summaries.instance.removeListener(_settings);
    Qwen.instance.summaryChanges.removeListener(_resetModel);
    _enabled = false;
    _app = null;
    _texts = const [];
    _joined.clear();
    _nearby.clear();
    _nearbySpaces.clear();
    _cancel();
  }

  void _resetModel() {
    _cancel();
    _schedule();
  }

  String _blockedNow() => Buddies.instance.blocked.map((b) => b.id).join(',');

  void _friendsChanged() {
    final blocked = _blockedNow();
    if (blocked == _blocked) return;
    _blocked = blocked;
    _cancel();
    _schedule();
  }

  void _cancel() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    _pending.clear();
    _history.clear();
    _requested.clear();
    _readInbox.clear();
    _readSpaces.clear();
    _readTexts.clear();
  }

  void _settings() {
    final app = _app;
    final enabled = (!_phone || AppSeen.front.value) && app != null && ChatTopics.canGenerate && Summaries.chosen(app) && Summaries.mapChosen(app);
    if (enabled == _enabled) return;
    _enabled = enabled;
    _cancel();
    if (enabled) _schedule();
  }

  /// The feed has already checked permission and resolved contact names.
  void textRows(List<Conversation> items) {
    _texts = items.where((c) => !c.archived).take(12).toList();
    _schedule();
  }

  // Lazy list builders also encounter older conversations, including search
  // results. Keep a small moving window and resolve eligibility at read time.
  void textInView(Conversation row) {
    if (!_enabled || row.archived || _texts.any((c) => c.id == row.id)) return;
    _texts = [row, ..._texts.take(11)];
    _schedule();
  }

  void inboxInView(String network, String id) {
    if (!_enabled || !_nearby.add((network, id))) return;
    if (_nearby.length > 10) _nearby.remove(_nearby.first);
    _schedule();
  }

  void spaceInView(String room) {
    if (!_enabled || !_nearbySpaces.add(room)) return;
    if (_nearbySpaces.length > 4) _nearbySpaces.remove(_nearbySpaces.first);
    _schedule();
  }

  /// Slack and Discord also list joined channels with no local chat yet.
  void workspace(InboxNetwork network, String id, List<WorkspaceChannel> channels) {
    if (_phone) return;
    final recent = channels.where((c) => c.member && !c.archived && !c.muted).toList()
      ..sort((a, b) => (b.last?.millisecondsSinceEpoch ?? 0).compareTo(a.last?.millisecondsSinceEpoch ?? 0));
    _joined[network.id] = (id, recent.take(8).toList());
    _schedule();
  }

  void _schedule() {
    if (!_enabled) return;
    _timer ??= Timer(ChatTopics.settle, () {
      _timer = null;
      if (!_enabled) return;
      final delay = SummaryPacer.instance.cpuDelay?.call();
      if (delay != null) {
        _timer = Timer(delay, () {
          _timer = null;
          _schedule();
        });
        return;
      }
      _collect();
    });
  }

  InboxChat? _channel(InboxNetwork network, String id) {
    final chat = network.chatById(id);
    if (chat != null) return chat;
    final w = workspacesOf(network);
    final channel = w?.channelOf(id);
    if (channel == null || !channel.member || w!.workspaceOf(id) == null) return null;
    return InboxChat(network: network.id, id: id, title: channel.name,
        date: channel.last ?? DateTime.fromMillisecondsSinceEpoch(0), group: true, unread: channel.unread);
  }

  /// The newest messages of a space as they are now, and whose they are read as.
  static int _spaceStamp(String? me, List<HangoutMessage> messages) =>
      Object.hash(me, messages.length, Object.hashAll(messages.reversed.take(ChatTopics.reach)));

  void _collect() {
    if (!_enabled || !ChatTopics.on) return;
    final generation = _generation;
    bool current() => generation == _generation && _enabled && ChatTopics.on;
    final networks = [...Inbox.instance.ready, MergedChats.instance, ...ClaudeNetwork.visible];
    final byId = {for (final n in networks) n.id: n};
    final visible = <(InboxNetwork, InboxChat)>[
      for (final (network, id) in _nearby.toList().reversed)
        if (byId[network] case final n?)
          if (_channel(n, id) case final c?) (n, c),
    ];
    // Give the workspace just visited a few places even when its channel
    // directory has no activity timestamps. Fill the rest by recency.
    final joined = _phone ? <(InboxNetwork, InboxChat)>[] : <(InboxNetwork, InboxChat)>[
      for (final n in networks)
        if (_joined[n.id] case (final id, final channels))
          for (final channel in channels)
            if (workspacesOf(n)?.workspaceOf(channel.chatId)?.id == id)
              if (_channel(n, channel.chatId) case final c?) (n, c),
    ];
    final chats = _phone ? <(InboxNetwork, InboxChat)>[] : <(InboxNetwork, InboxChat)>[
      ...joined,
      for (final n in networks)
        for (final c in n.shownChats.take(12)) (n, c),
    ]..sort((a, b) => b.$2.date.compareTo(a.$2.date));
    final cutoff = DateTime.now().subtract(const Duration(minutes: 15));
    _requested.removeWhere((key, at) => at.isBefore(cutoff));
    final seen = <String>{};
    for (final (n, c) in [...visible, ...joined.take(4), ...chats]) {
      final key = ChatMapData.inboxKey(n.id, c.id);
      if (seen.length >= (_phone ? 4 : 16)) break;
      if (seen.contains(key) || !_canRead(n, c)) continue;
      seen.add(key);
      final account = n.account;
      if (_readInbox[key] == (n, account, n.stampFor(c.id))) continue;
      bool allowed() {
        if (!current() || n.account != account || n.state != InboxState.ready) return false;
        final fresh = _channel(n, c.id);
        return fresh != null && _canRead(n, fresh);
      }
      _pending[key] = () async {
        if (!allowed()) return;
        final all = n.holds(c.id) ? n.shownMessages(c.id) : await n.shownOnceHeld(c.id);
        if (!allowed()) return;
        if (all.length >= ChatRail.fewest) {
          _readInbox[key] = (n, account, n.stampFor(c.id));
          _prepareInbox(n, c, all, allowed);
          return;
        }
        // Keep slow history requests off the path for locally held chats.
        // Linked chats share their members' history. Loading the composite
        // would issue duplicate requests for all of its members.
        // Discord watches for programs that use an account, and a chat read
        // that nobody opened is one: its history comes when it is opened.
        if (_phone || n is ClaudeNetwork || n is MergedChats || n.id == 'discord') {
          // Too few for a map, and nothing brings more of them but a change of the chat.
          _readInbox[key] = (n, account, n.stampFor(c.id));
          return;
        }
        if (_requested.containsKey(key)) return;
        _history[key] = () async {
          if (!allowed() || _requested.containsKey(key)) return;
          _requested[key] = DateTime.now();
          await n.load(c.id);
          if (!allowed()) return;
          _readInbox[key] = (n, account, n.stampFor(c.id));
          _prepareInbox(n, c, await n.shownOnceHeld(c.id), allowed);
        };
        unawaited(_fetch());
      };
    }
    _readInbox.removeWhere((key, _) => !seen.contains(key));
    _pending.removeWhere((key, _) => key.startsWith('inbox:') && !seen.contains(key));
    _history.removeWhere((key, _) => !seen.contains(key));
    final voice = Voice.instance;
    final spaces = <(VoiceChannel, int)>[];
    for (final v in voice.channels) {
      if (!v.hangout || voice.archived(v) || (_phone && !_nearbySpaces.contains(v.room))) continue;
      final last = voice.lastMessage(v);
      if (last != null) spaces.add((v, last.at));
    }
    spaces.sort((a, b) {
      final first = _nearbySpaces.contains(a.$1.room), second = _nearbySpaces.contains(b.$1.room);
      return first == second ? b.$2.compareTo(a.$2) : (first ? -1 : 1);
    });
    _readSpaces.removeWhere((key, _) => !spaces.take(8).any((e) => key == e.$1.room));
    for (final (v, _) in spaces.take(8)) {
      final key = 'space:${v.room}';
      bool allowed() => current() && !voice.archived(v) && !Snoozed.instance.hides(Snoozed.space(v.room));
      if (!allowed()) continue;
      // One with no room yet is read from its file at each asking, other objects each time: that is left to its turn.
      final held = voice.heldHangout(v);
      if (held != null && _readSpaces[v.room] == _spaceStamp(held.me, held.messages)) continue;
      _pending[key] = () {
        if (!allowed()) return;
        final me = voice.heldHangout(v)?.me ?? voice.me;
        final messages = voice.messagesIn(v);
        final stamp = _spaceStamp(me, messages);
        if (_readSpaces[v.room] == stamp) return;
        _readSpaces[v.room] = stamp;
        final threads = <String?, List<HangoutMessage>>{};
        for (final m in messages.reversed) {
          (threads[m.thread] ??= []).add(m);
        }
        var prepared = 0;
        for (final entry in threads.entries) {
          if (entry.value.length < ChatRail.fewest) continue;
          if (entry.key != null && prepared++ >= 2) continue;
          final chat = entry.key == null ? key : ChatMapData.threadKey(key, entry.key!);
          _prepare(chat, [for (final m in entry.value.take(ChatTopics.reach)) ChatMapData.space(m, me)], allowed);
        }
      };
    }
    final app = _app!;
    _readTexts.removeWhere((id, _) => !_texts.any((c) => c.id == id));
    for (final c in _texts.take(_phone ? 4 : 12)) {
      final key = 'sms:${c.id}';
      bool allowed() => current() && _texts.any((x) => x.id == c.id && !Summaries.ignored(x) && !x.archived) &&
          !Snoozed.instance.hides(Snoozed.text(c.id));
      final stamp = (c.date, c.snippet, app.foldReactions);
      if (_readTexts[c.id] == stamp || !allowed()) continue;
      _pending[key] = () async {
        if (!allowed()) return;
        // Match the opening page. Only whole sections inside the newest
        // twenty messages are eligible to go to the model.
        final page = await Sms.instance.messages(c.id, limit: _phone ? Summaries.most : 120);
        if (!allowed()) return;
        _readTexts[c.id] = stamp;
        final byKey = {for (final m in page) m.key: m};
        final shown = withRows(
          kind: c.people.isNotEmpty && c.people.every((p) => p.address.startsWith('@')) ? ChatKind.friend : ChatKind.texts,
          folds: app.foldReactions,
          said: [for (final m in page.reversed) OpenChat.said(m, flat: false)],
        );
        String sender(Message m) => c.people.where((p) => p.address == m.address).firstOrNull?.label ??
            (c.people.length == 1 ? c.people.first.label : m.address);
        _prepare(key, [for (final key in shown) if (byKey[key] case final m?) ChatMapData.text(m, sender(m))], allowed);
      };
    }
    unawaited(_drain());
  }

  Future<void> _fetch() async {
    if (_fetching) return;
    _fetching = true;
    try {
      bool wanted() => _enabled && _history.isNotEmpty;
      while (wanted()) {
        if (SummaryPacer.instance.cpuDelay != null &&
            (!await SummaryPacer.instance.mayPrepare(ProfileTask.prefetch, wanted) || !wanted())) {
          break;
        }
        final task = _history.remove(_history.keys.first)!;
        try {
          await task();
        } catch (_) {
          // An offline adapter can retry on its next refresh.
        }
        if (_history.isNotEmpty) await Future<void>.delayed(const Duration(seconds: 1));
      }
    } finally {
      _fetching = false;
    }
  }

  bool _canRead(InboxNetwork n, InboxChat c) {
    if (n.state != InboxState.ready || c.muted || c.service || scamOf(c) != null ||
        n.localList('archived').contains(c.id) || n.hiddenFromDirectory.contains(c.id)) {
      return false;
    }
    if (n is MergedChats) {
      final members = n.membersOf(c.id);
      return members.length > 1 && members.every((m) => m.text != null
          ? !m.text!.archived && !Summaries.ignored(m.text!) && !Snoozed.instance.hides(Snoozed.text(m.text!.id))
          : _canRead(m.network!, m.chat!));
    }
    final w = workspacesOf(n);
    final workspace = w?.workspaceOf(c.id);
    if (workspace != null && (!workspace.connected || workspace.mutedNow || !w!.synced(workspace.id) || w.hidden(workspace.id))) {
      return false;
    }
    final channel = w?.channelOf(c.id);
    return channel == null || (channel.member && !channel.archived && !channel.muted);
  }

  void _prepareInbox(InboxNetwork n, InboxChat c, List<InboxMessage> all, bool Function() allowed) {
    if (!allowed() || all.length < ChatRail.fewest) return;
    final chat = ChatMapData.inboxKey(n.id, c.id);
    final threads = InboxThreads.of(all);
    List<RailMark> marks(List<InboxMessage> messages) =>
        [for (final m in messages.reversed.take(ChatTopics.reach)) ChatMapData.inbox(m, n, c.title)];
    _prepare(chat, marks(threads.timeline), allowed, turns: n is ClaudeNetwork);
    final roots = threads.roots.where((root) => threads.repliesOf(root).length >= ChatRail.fewest).toList()
      ..sort((a, b) => threads.repliesOf(b).last.date.compareTo(threads.repliesOf(a).last.date));
    for (final root in roots.take(2)) {
      _prepare(ChatMapData.threadKey(chat, root), marks(threads.repliesOf(root)), allowed);
    }
  }

  void _prepare(String chat, List<RailMark> marks, bool Function() allowed, {bool turns = false}) {
    if (marks.length < ChatRail.fewest) return;
    ChatTopics.instance.prepare(chat, marks, allowed: allowed, turns: turns, bookmarks: ChatMapData.bookmarks(_app, chat), app: _app);
  }

  Future<void> _drain() async {
    if (_running) return;
    _running = true;
    try {
      bool wanted() => _enabled && _pending.isNotEmpty;
      while (wanted()) {
        if (SummaryPacer.instance.cpuDelay != null &&
            (!await SummaryPacer.instance.mayPrepare(ProfileTask.prefetch, wanted) || !wanted())) {
          break;
        }
        final task = _pending.remove(_pending.keys.first)!;
        assert(++debugTasks > 0);
        try {
          await task();
        } catch (_) {
          // An offline adapter must not stop preparation for other chats.
        }
        if (_pending.isNotEmpty) await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    } finally {
      _running = false;
    }
  }
}
