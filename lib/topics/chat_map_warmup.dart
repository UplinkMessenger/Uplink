/// Prepare the sections most likely to be read next. Calls never open a
/// screen, subscribe as a reader, mark a conversation read or join a room.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../ai/qwen.dart';
import '../ai/summary_pacer.dart';
import '../app/app_seen.dart';
import '../app_state.dart';
import '../claude/claude_network.dart' show ClaudeNetwork;
import '../chat/open_chat.dart';
import '../friends/buddies.dart' show Buddies;
import '../inbox/inbox.dart';
import '../inbox/merged_chats.dart';
import '../ai/recap_access.dart';
import '../inbox/threads.dart';
import '../inbox/workspaces.dart';
import '../perf/profile.dart';
import '../platform_info.dart';
import '../sms.dart';
import '../chat/snooze.dart';
import '../ai/summaries.dart';
import '../ui/chat/chat_rail.dart' show RailMark;
import '../voice/channels.dart' show Voice;
import '../voice/hangout.dart' show HangoutMessage;
import 'chat_map_data.dart';
import 'chat_topics.dart';

class ChatMapWarmup {
  ChatMapWarmup({bool? phone}) : _phone = phone ?? (PlatformInfo.isAndroid || PlatformInfo.isIOS);
  final bool _phone;
  static final instance = ChatMapWarmup();

  AppState? _app;
  Listenable? _changes;
  Timer? _timer;
  bool get _enabled => _state.enabled;
  final _running = <bool>{};
  late core.MapWarmState _state = core.mapWarmOpen(_phone, _blockedNow());
  Object _session = Object();
  final _pending = <String, FutureOr<void> Function()>{};
  final _history = <String, FutureOr<void> Function()>{};
  Map<int, Conversation> _texts = {};
  final _networks = Expando<int>();
  int _next = 0;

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
    _session = Object();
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
    _app = null;
    _texts.clear();
    _state = core.mapWarmOpen(_phone, _blockedNow());
    _session = Object();
    _cancel();
  }

  void _resetModel() {
    _state = core.mapWarmReset(_state, null)!;
    _cancel();
    _schedule();
  }

  List<String> _blockedNow() => Buddies.instance.blocked.map((b) => b.id).toList();

  void _friendsChanged() {
    final changed = core.mapWarmReset(_state, _blockedNow());
    if (changed == null) return;
    _state = changed;
    _cancel();
    _schedule();
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _pending.clear();
    _history.clear();
  }

  void _settings() {
    final app = _app;
    if (app == null) return;
    final changed = core.mapWarmSettings(
      state: _state, front: AppSeen.front.value, generate: ChatTopics.canGenerate,
      summaries: Summaries.chosen(app), maps: Summaries.mapChosen(app),
    );
    if (changed == null) return;
    _state = changed;
    _cancel();
    _schedule();
  }

  void textRows(List<Conversation> items) => _showTexts(items, replace: true);
  void textInView(Conversation row) => _showTexts([row], replace: false);

  void _showTexts(List<Conversation> items, {required bool replace}) {
    final changed = core.mapWarmTexts(state: _state, replace: replace,
        rows: [for (final c in items) (id: c.id, archived: c.archived)]);
    if (changed == null) return;
    _state = changed;
    final available = {..._texts, for (final row in items) row.id: row};
    _texts = {for (final id in changed.texts) id: available[id]!};
    _schedule();
  }

  void _nearby(core.MapWarmState? changed) {
    if (changed == null) return;
    _state = changed;
    _schedule();
  }

  void inboxInView(String network, String id) {
    _nearby(core.mapWarmNear(state: _state, network: network, chat: id));
  }

  void spaceInView(String room) {
    _nearby(core.mapWarmNear(state: _state, network: null, chat: room));
  }

  void workspace(InboxNetwork network, String id, List<WorkspaceChannel> channels) {
    _nearby(core.mapWarmJoined(
      state: _state, network: network.id, workspace: id,
      channels: [for (final c in channels)
        (chat: c.chatId, member: c.member, archived: c.archived, muted: c.muted, at: c.last?.millisecondsSinceEpoch ?? 0)],
    ));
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
    if (channel == null || !core.mapWarmChannel(channel.member, w!.workspaceOf(id) != null)) return null;
    return InboxChat(network: network.id, id: id, title: channel.name,
        date: channel.last ?? DateTime.fromMillisecondsSinceEpoch(0), group: true, unread: channel.unread);
  }

  /// The newest messages of a space as they are now, and whose they are read as.
  static int _spaceStamp(String? me, List<HangoutMessage> messages) =>
      Object.hash(me, messages.length, Object.hashAll([for (final i in core.topicScanWindow(core.TopicWindowKind.chatMap, messages.length)) messages[i]]));

  void _collect() {
    if (!_enabled || !ChatTopics.on) return;
    final session = _session;
    final networks = [...Inbox.instance.ready, MergedChats.instance, ...ClaudeNetwork.visible];
    final byId = {for (final n in networks) n.id: n};
    final window = core.mapWarmWindow(_state, byId.keys.toList());
    if (window == null) return;
    bool current() => identical(session, _session) && _enabled && _state.generation == window.generation && ChatTopics.on;
    final visible = [
      for (final row in window.nearby)
        if (byId[row.network] case final n?)
          if (_channel(n, row.chat) case final c?) (n, c),
    ];
    final joined = [
      for (final row in window.joined)
        if (byId[row.network] case final n?)
          if (workspacesOf(n)?.workspaceOf(row.chat)?.id == row.workspace)
            if (_channel(n, row.chat) case final c?) (n, c),
    ];
    final chats = <(InboxNetwork, InboxChat)>[
      ...visible, ...joined,
      if (window.each != 0)
        for (final n in networks)
          for (final c in n.shownChats.take(window.each)) (n, c),
    ];
    final chosen = core.mapWarmChoose(
      state: _state, visible: visible.length, joined: joined.length,
      now: DateTime.now().millisecondsSinceEpoch,
      chats: [for (final (n, c) in chats)
        (key: ChatMapData.inboxKey(n.id, c.id), at: c.date.microsecondsSinceEpoch, eligible: _canRead(n, c))],
    );
    _state = chosen.state;
    for (final i in chosen.rows) {
      final (n, c) = chats[i];
      final key = ChatMapData.inboxKey(n.id, c.id);
      final account = n.account;
      core.MapRead read([int? count, bool loaded = false]) {
        final step = core.mapWarmRead(
        state: _state, key: key, network: n.id, composite: n is MergedChats, assistant: n is ClaudeNetwork,
        stamp: (adapter: _networks[n] ??= ++_next, account: account, stamp: n.stampFor(c.id)), count: count, loaded: loaded,
        );
        _state = step.state;
        return step.action;
      }
      if (read() == core.MapRead.skip) continue;
      bool allowed() {
        if (!current() || n.account != account || n.state != InboxState.ready) return false;
        final fresh = _channel(n, c.id);
        return fresh != null && _canRead(n, fresh);
      }
      _pending[key] = () async {
        if (!allowed()) return;
        final all = n.holds(c.id) ? n.shownMessages(c.id) : await n.shownOnceHeld(c.id);
        if (!allowed()) return;
        switch (read(all.length)) {
          case core.MapRead.skip:
            return;
          case core.MapRead.prepare:
            _prepareInbox(n, c, all, allowed);
          case core.MapRead.history:
            _history[key] = () async {
              if (!allowed()) return;
              final loading = core.mapWarmLoad(state: _state, key: key, now: DateTime.now().millisecondsSinceEpoch);
              if (loading == null) return;
              _state = loading;
              await n.load(c.id);
              if (!allowed()) return;
              read(all.length, true);
              _prepareInbox(n, c, await n.shownOnceHeld(c.id), allowed);
            };
            unawaited(_drain(history: true));
        }
      };
    }
    final stale = core.mapWarmPrune(chosen: chosen.keys, pending: _pending.keys.toList(), history: _history.keys.toList());
    stale.pending.forEach(_pending.remove);
    stale.history.forEach(_history.remove);
    final voice = Voice.instance;
    final channels = voice.channels.toList();
    final rooms = <core.MapSpace>[
      for (final v in channels) (room: v.room, hangout: v.hangout, archived: voice.archived(v), at: null),
    ];
    for (final i in core.mapWarmProbe(_state, rooms)) {
      final r = rooms[i];
      rooms[i] = (room: r.room, hangout: r.hangout, archived: r.archived, at: voice.lastMessage(channels[i])?.at);
    }
    final spaces = core.mapWarmSpaces(_state, rooms);
    _state = spaces.state;
    for (final index in spaces.rows) {
      final v = channels[index];
      final key = 'space:${v.room}';
      bool allowed() => current() && RecapAccess.space(v);
      if (!allowed()) continue;
      final held = voice.heldHangout(v);
      if (core.mapWarmSpace(state: _state, room: v.room, read: false,
          stamp: held == null ? null : _spaceStamp(held.me, held.messages)) == null) {
        continue;
      }
      _pending[key] = () {
        if (!allowed()) return;
        final me = voice.heldHangout(v)?.me ?? voice.me;
        final messages = voice.messagesIn(v);
        final changed = core.mapWarmSpace(state: _state, room: v.room, stamp: _spaceStamp(me, messages), read: true);
        if (changed == null) return;
        _state = changed;
        for (final part in core.mapWarmParts([for (final m in messages) m.thread])) {
          final chat = part.root == null ? key : ChatMapData.threadKey(key, part.root!);
          _prepare(chat, [for (final i in part.rows) ChatMapData.space(messages[i], me)], allowed);
        }
      };
    }
    final app = _app!;
    for (final id in window.texts) {
      final c = _texts[id]!;
      final key = 'sms:${c.id}';
      bool allowed() => current() && _texts[id] != null && RecapAccess.text(_texts[id]!);
      final stamp = (at: c.date.microsecondsSinceEpoch, snippet: c.snippet, fold: app.foldReactions);
      if (core.mapWarmText(state: _state, id: id, stamp: stamp, read: false) == null || !allowed()) continue;
      _pending[key] = () async {
        if (!allowed()) return;
        final page = await Sms.instance.messages(c.id, limit: window.page);
        if (!allowed()) return;
        _state = core.mapWarmText(state: _state, id: id, stamp: stamp, read: true) ?? _state;
        final people = core.mapWarmPeople(
          [for (final person in c.people) (address: person.address, label: person.label)],
          [for (final m in page) m.address],
        );
        final byKey = {for (final (i, m) in page.indexed) m.key: (m, people.labels[i])};
        final shown = core.withRows(
          kind: people.friend ? core.ChatKind.friend : core.ChatKind.texts,
          folds: app.foldReactions,
          said: [for (final m in page.reversed) OpenChat.said(m, flat: false)],
        );
        _prepare(key, [for (final key in shown) if (byKey[key] case final row?) ChatMapData.text(row.$1, row.$2)], allowed);
      };
    }
    unawaited(_drain(history: false));
  }

  bool _canRead(InboxNetwork n, InboxChat c) {
    if (!RecapAccess.linked(n, c, hidden: n.hiddenFromDirectory.contains(c.id))) return false;
    if (n is MergedChats) {
      final members = n.membersOf(c.id);
      return core.mapWarmMembers([
        for (final m in members) m.text != null ? RecapAccess.text(m.text!) : _canRead(m.network!, m.chat!),
      ]);
    }
    return true;
  }

  void _prepareInbox(InboxNetwork n, InboxChat c, List<InboxMessage> all, bool Function() allowed) {
    if (!allowed() || !core.mapWarmEnough(all.length)) return;
    final chat = ChatMapData.inboxKey(n.id, c.id);
    final threads = InboxThreads.of(all);
    List<RailMark> marks(List<InboxMessage> messages) =>
        [for (final i in core.topicScanWindow(core.TopicWindowKind.chatMap, messages.length)) ChatMapData.inbox(messages[i], n, c.title)];
    _prepare(chat, marks(threads.timeline), allowed, turns: n is ClaudeNetwork);
    final roots = core.mapWarmRoots([
      for (final root in threads.roots)
        (root: root, count: threads.repliesOf(root).length, last: threads.repliesOf(root).lastOrNull?.date.microsecondsSinceEpoch ?? 0),
    ]);
    for (final root in roots) {
      _prepare(ChatMapData.threadKey(chat, root), marks(threads.repliesOf(root)), allowed);
    }
  }

  void _prepare(String chat, List<RailMark> marks, bool Function() allowed, {bool turns = false}) {
    if (!core.mapWarmEnough(marks.length)) return;
    ChatTopics.instance.prepare(chat, marks, allowed: allowed, turns: turns, bookmarks: ChatMapData.bookmarks(_app, chat), app: _app);
  }

  Future<void> _drain({required bool history}) async {
    if (!_running.add(history)) return;
    final queue = history ? _history : _pending;
    try {
      bool wanted() => _enabled && queue.isNotEmpty;
      while (wanted()) {
        if (SummaryPacer.instance.cpuDelay != null &&
            (!await SummaryPacer.instance.mayPrepare(ProfileTask.prefetch, wanted) || !wanted())) {
          break;
        }
        final next = core.mapWarmNext(queue.keys.toList(), history);
        if (next == null) break;
        final task = queue.remove(next.key)!;
        assert(history || ++debugTasks > 0);
        try {
          await task();
        } catch (_) {
          // An offline adapter must not stop preparation for other chats.
        }
        if (queue.isNotEmpty) await Future<void>.delayed(Duration(milliseconds: next.gap));
      }
    } finally {
      _running.remove(history);
    }
  }
}
