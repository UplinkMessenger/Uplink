import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding, WidgetsBindingObserver, AppLifecycleState;

import 'package:uplink_core/uplink_core.dart' as core;

import '../app_state.dart';
import '../circles/circles.dart' show Circles;
import '../chat/effects.dart' show sentWith;
import '../friends/buddies.dart';
import '../inbox/inbox.dart';
import '../inbox/merged_chats.dart';
import '../sms.dart';
import '../chat/snooze.dart';
import '../standalone/chat_notice.dart' show ChatNotice;
import '../voice/channels.dart' show Voice;
import '../voice/recorder.dart' show CallRecorder;
import '../voice/scribe.dart' show CallScribe;
import '../voice/voice.dart' show VoiceChannel;
import 'chat_map_data.dart';
import 'followed_topics.dart';

/// The index only retains references. The timeline checks them again to
/// show the actual quotes, and confirmation checks both revisions again.
typedef TopicHit = ({TopicRef ref, TopicRef? before, String? flag, int score});

String? _label(core.TopicDifference? difference) => switch (difference) {
  core.TopicDifference.timeAndPlace => 'Time and place',
  core.TopicDifference.time => 'Time',
  core.TopicDifference.place => 'Place',
  core.TopicDifference.date => 'Date',
  core.TopicDifference.plan => 'Plan',
  null => null,
};

/// Whether a space may be shown, and what was recorded there, as far as [Voice] alone tells of it.
Object _gate(VoiceChannel c) {
  final voice = Voice.instance, room = voice.heldHangout(c);
  return (c.circle, c.adminsOnlyBy, voice.archived(c), room?.putOut, room?.outOfBlend);
}

/// A room's messages are replaced, never changed in place. A space with no room yet is read from its file at each asking:
/// that is never known to be the same.
Object _spaceStamp(VoiceChannel c) {
  final messages = Voice.instance.heldHangout(c)?.messages;
  return messages == null ? Object() : (_gate(c), messages, messages.length);
}

/// Owned by the app's topic surfaces. They share a single scan. Listen only
/// while mounted and keep no index on disk. A linked network never receives a
/// search query, a history request or a read receipt from this code.
class TopicSuggestions extends ChangeNotifier with WidgetsBindingObserver {
  TopicSuggestions(this.app);
  static final _instances = Expando<TopicSuggestions>();
  static TopicSuggestions of(AppState app) => _instances[app] ??= TopicSuggestions(app);

  static final _limits = core.topicScanLimits();
  static int get limit => _limits.cap;
  static int get recent => _limits.recent;

  /// How many looks were begun and how many messages' words they went through, in debug builds alone: a test counts by
  /// them (test/topics/perf_audit6_topics_test.dart).
  @visibleForTesting
  static int debugLooks = 0, debugRead = 0;

  /// Whether a look is going on or about to begin, for a test to wait for its end.
  @visibleForTesting
  bool get debugLooking => _busy || _timer != null;
  final AppState app;
  core.TopicScan? _scanHandle;
  core.TopicState _state = core.topicScanState();
  core.TopicBatch _batch = (read: const [], results: const []);
  List<core.TopicExample> _examples = const [];

  // Stamps include Dart objects with identity equality (e.g. an immutable
  // message list). Give each such value a stable token while it is held.
  final _stamps = <String, Map<String, (Object, int)>>{};
  int _next = 0;
  int _clients = 0;
  late final _accounts = FollowedTopics.accounts;
  final _listeners = <Listenable, VoidCallback>{};
  StreamSubscription<int>? _texts;
  Timer? _timer;
  bool _busy = false;
  String? _owner;
  String _snapshot = '';
  bool _foreground = true;

  bool get _visible => _foreground && _scanHandle != null && _owner == FollowedTopics.owner;

  List<TopicHit> forTopic(String name) {
    if (!_visible) return const [];
    return [
      for (final hit in core.topicScanHits(_state, name))
        (ref: TopicRef.fromCore(hit.source), before: hit.before == null ? null : TopicRef.fromCore(hit.before!),
         flag: _label(hit.flag), score: hit.score),
    ];
  }

  int _count(String? name) {
    return _visible ? core.topicScanCount(_state, name) : 0;
  }

  int changesFor(String name) => _count(name);
  int get changeCount => _count(null);

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    attach();
  }

  /// The shell and all open topic surfaces share one foreground subscription.
  void attach() {
    if (++_clients != 1) return;
    WidgetsBinding.instance.addObserver(this);
    _foreground = (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) == AppLifecycleState.resumed;
    app.addListener(_settings);
    _accounts.addListener(_settings);
    _settings();
  }

  void _listen(Listenable l, VoidCallback fn) {
    _listeners[l] = fn;
    l.addListener(fn);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    detach();
  }

  void detach() {
    if (--_clients != 0) return;
    WidgetsBinding.instance.removeObserver(this);
    app.removeListener(_settings);
    _accounts.removeListener(_settings);
    _reset();
    _owner = null;
    _snapshot = '';
  }

  /// While another window is in front nothing is shown and nothing gone through, but what was found stays for as long as
  /// its owner does: the return shows it at once, and only what changed meanwhile is gone through.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final was = _foreground;
    _foreground = state == AppLifecycleState.resumed;
    _settings();
    // A phone's messages may change while the app is put away, and nobody tell of it.
    final wake = core.topicScanWake(
      was: was, front: _foreground, paused: state == AppLifecycleState.paused,
      attached: _texts != null, paired: Sms.paired, phone: Sms.phoneTexts,
    );
    if (wake.invalidate) _invalidate('text');
    if (wake.tell) _tell();
    if (wake.texts) _invalidate('text', revisit: true);
    if (wake.revisit) {
      _sources.plan.groups.forEach(_told);
      if (core.topicScanPending(_state)) _schedule();
    }
    if (wake.cancel) {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _tell() => scheduleMicrotask(() {
    if (hasListeners) notifyListeners();
  });

  void _reset() {
    _timer?.cancel();
    _timer = null;
    _state = core.topicScanState();
    _batch = (read: const [], results: const []);
    _examples = const [];
    _scanHandle = null;
    _stamps.clear();
    _texts?.cancel();
    _texts = null;
    for (final e in _listeners.entries) {
      e.key.removeListener(e.value);
    }
    _listeners.clear();
  }

  void _settings() {
    final store = FollowedTopics(app);
    final owner = FollowedTopics.owner;
    final snapshot = owner == null ? '' : store.snapshot;
    if (_owner == owner && snapshot == _snapshot) return;
    _owner = owner;
    _snapshot = snapshot;
    _reset();
    _tell();
    if (owner == null) return;
    _scanHandle = store.scan;
    if (_scanHandle == null) return;
    _texts = Sms.instance.changes.stream.listen((thread) => _invalidate('text', thread: thread));
    _listen(Sms.instance.deletions, () => _invalidate('text'));
    final sources = _sources;
    for (final network in sources.networks) {
      _listen(network, () => _told(network.id));
    }
    _listen(Voice.instance, () => sources.plan.voice.forEach(_told));
    _listen(CallRecorder.instance, () => _invalidate('call'));
    _listen(CallScribe.instance, () => _invalidate('call'));
    // What a network's messages ask before they are shown is none of these three.
    _listen(Circles.instance, () => sources.plan.voice.forEach(_invalidate));
    void people() => sources.plan.people.forEach(_invalidate);
    _listen(Snoozed.instance, people);
    List<Object> friends() => [for (final b in Buddies.instance.all) (b.id, b.state, b.username)];
    var known = friends();
    _listen(Buddies.instance, () {
      final now = friends();
      if (listEquals(now, known)) return;
      known = now;
      people();
    });
    refresh();
  }

  ({List<InboxNetwork> networks, core.TopicSources plan}) get _sources {
    final networks = Inbox.instance.networks;
    final plan = core.topicScanSources([for (final n in networks) (id: n.id, composite: n is MergedChats)]);
    return (networks: [for (final i in plan.linked) networks[i]], plan: plan);
  }

  void refresh() => _invalidate('*');

  void _invalidate(String group, {int? thread, bool revisit = false}) {
    final scan = _scanHandle;
    if (scan == null) return;
    _state = core.topicScanChanged(state: _state, provider: group, thread: thread, revisit: revisit);
    _schedule();
  }

  void _told(String group) {
    final scan = _scanHandle;
    if (scan == null || !_foreground || !core.topicScanListen(_state, group)) return;
    final next = core.topicScanNotice(state: _state, group: _group(group), busy: _busy);
    if (next == null) return;
    _state = next;
    _schedule();
  }

  core.TopicStamps _group(String provider) {
    final stamps = _now(provider);
    return (provider: provider, chats: stamps == null ? null : [
      for (final entry in stamps.entries) (chat: entry.key, stamp: entry.value),
    ]);
  }

  Map<String, int>? _now(String group) {
    final values = _objects(group);
    if (values == null) return null;
    final was = _stamps[group];
    final now = _stamps[group] = {
      for (final e in values.entries)
        e.key: (e.value, was?[e.key]?.$1 == e.value ? was![e.key]!.$2 : ++_next),
    };
    return {for (final e in now.entries) e.key: e.value.$2};
  }

  /// What [group] is gone through in, each with its stamp now; null where it can not be read.
  Map<String, Object>? _objects(String group) {
    try {
      switch (group) {
        case 'text':
          return const {};
        case 'call':
          final gates = {for (final c in Voice.instance.channels) c.seed: _gate(c)};
          return {for (final r in CallRecorder.instance.kept) r.id: gates[r.seed] ?? ()};
        case 'space':
          return {
            for (final c in Voice.instance.channels)
              if (c.hangout) c.chatRoom: _spaceStamp(c),
          };
      }
      final n = Inbox.instance.ready.where((n) => n.id == group).firstOrNull;
      if (n == null) return const {};
      // A list is the very same until it changes, which another device makes it do with nobody told.
      final blocked = n.localList('blocked');
      return {
        for (final c in n.shownChats)
          if (core.topicLinkedChat(service: c.service, muted: c.muted, blocked: blocked.contains(c.id), scam: false)) c.id: (n.stampFor(c.id), blocked, n.localList('deleted_msg_${c.id}')),
      };
    } catch (_) {
      return null;
    }
  }

  void _schedule() {
    final delay = core.topicScanDelay(busy: _busy, scheduled: _timer != null, attached: _texts != null, front: _foreground);
    if (delay == null) return;
    _timer = Timer(Duration(milliseconds: delay), () {
      _timer = null;
      unawaited(_scan());
    });
  }

  bool _current(core.TopicScan handle) => _foreground && _scanHandle == handle;

  Future<void> _scan() async {
    final handle = _scanHandle;
    if (handle == null || !_foreground) return;
    final start = core.topicScanBegin(_state, _state.heard.map(_group).toList());
    _state = start.state;
    if (start.providers.isEmpty && start.threads.isEmpty) return;
    _busy = true;
    assert(++debugLooks > 0);
    var remaining = start.providers;
    var threads = start.threads;
    try {
      final store = FollowedTopics(app);
      final rows = await store.resolveAll(handle.refs.map(TopicRef.fromCore).toList());
      if (!_current(handle) || !store.active) return;
      _examples = [for (final row in rows.values) if (row != null) (source: row.ref.value, words: row.words)];
      final sources = _sources;
      final networks = {for (final n in sources.networks) n.id: n};
      final plan = core.topicScanPlan(
        pass: (state: _state, providers: remaining, threads: threads), scan: handle, rows: _examples,
        asked: handle.providers.map(_group).toList(), providers: sources.plan.order,
      );
      _state = plan.state;
      remaining = plan.providers.toList();
      threads = plan.threads;
      for (final provider in plan.providers) {
        if (!_current(handle) || !store.active) return;
        _batch = (read: const [], results: const []);
        var failed = false;
        try {
          switch (provider) {
            case 'space':
              await _spaces(handle);
            case 'call':
              await _calls(handle);
            case 'text':
              await _messages(threads, handle);
            default:
              await _linked(networks[provider]!, handle);
          }
        } catch (_) {
          // One unavailable provider must not prevent the others from working.
          failed = true;
        }
        if (!_current(handle) || !store.active) return;
        _state = core.topicScanFinish(
          state: _state, provider: provider, batch: _batch, threads: threads, failed: failed,
          current: _state.heard.contains(provider) ? _group(provider) : null,
        );
        remaining.remove(provider);
      }
      threads = const [];
    } finally {
      _examples = const [];
      _batch = (read: const [], results: const []);
      _busy = false;
      if (_current(handle)) notifyListeners();
      final end = core.topicScanEnd((state: _state, providers: remaining, threads: threads), handle == _scanHandle);
      _state = end.state;
      if (end.again) _schedule();
    }
  }

  void _remember(String chat, int stamp) {
    _batch = core.topicScanNamed(batch: _batch, topics: const [], stamp: (chat: chat, stamp: stamp),
        previous: const [], rows: const []);
  }

  /// Pass a page of local words. Only the matches need to be resolved, and
  /// the matched ids remain distinct from what is currently allowed to show.
  void _page<T>(core.TopicScan handle, String provider, String chat, List<T> page,
      ({String message, int at, String words}) Function(T) words, TopicSource? Function(T) source,
      {int? stamp, List<String>? previous}) {
    assert((debugRead += page.length) >= 0);
    final rows = page.map(words).toList();
    final fits = core.topicScanWords(
      topics: handle.topics, examples: _examples, provider: provider, chat: chat,
      rows: [for (final row in rows) (at: row.at, words: row.words)],
    );
    _batch = core.topicScanNamed(
      batch: _batch, topics: handle.topics, stamp: stamp == null ? null : (chat: chat, stamp: stamp),
      previous: previous ?? const [],
      rows: [for (final it in fits)
        (message: rows[it.position].message, source: source(page[it.position])?.ref.value, matches: it.matches)],
    );
  }

  Map<String, core.TopicChat> _chats(String provider) {
    final group = _group(provider);
    if (group.chats == null) throw StateError('Provider unavailable');
    return {for (final row in core.topicScanChats(_state, group)) row.chat: row};
  }

  List<T> _recent<T>(List<T> messages, String Function(T) id, List<String>? previous) {
    final page = [for (final i in core.topicScanWindow(core.TopicWindowKind.messages, messages.length)) messages[i]];
    final indices = core.topicScanPositions(page.map(id).toList(), previous);
    return [for (final i in indices) page[i]];
  }

  Future<void> _linked(InboxNetwork n, core.TopicScan handle) async {
    final budget = Stopwatch()..start();
    final stamps = _chats(n.id);
    if (stamps.isEmpty) return;
    for (final c in n.shownChats) {
      if (!_current(handle) || n.state != InboxState.ready) return;
      final row = stamps[c.id];
      if (row == null) continue;
      final stamp = row.stamp, fits = row.previous;
      if (!row.fetch) {
        _remember(c.id, stamp);
        continue;
      }
      final messages = await n.shownOnceHeld(c.id, newest: recent);
      if (!_current(handle)) return;
      _page(handle, n.id, c.id, _recent(messages, (m) => m.id, fits), (m) => (message: m.id, at: m.date.millisecondsSinceEpoch, words: m.shownText),
          (m) => TopicSource.linked(n, c.id, m, visible: c), stamp: stamp, previous: fits);
      if (budget.elapsedMilliseconds >= _limits.slice) {
        await Future<void>.delayed(Duration.zero);
        budget.reset();
      }
    }
  }

  Future<void> _spaces(core.TopicScan handle) async {
    final stamps = _chats('space');
    for (final c in Voice.instance.channels) {
      if (!_current(handle)) return;
      if (!c.hangout) continue;
      final row = stamps[c.chatRoom];
      if (row == null) continue;
      final stamp = row.stamp, fits = row.previous;
      if (!row.fetch) {
        _remember(c.chatRoom, stamp);
        continue;
      }
      final blocked = ChatMapData.blockedIds();
      _page(handle, 'space', c.chatRoom, _recent(Voice.instance.messagesIn(c), (m) => m.id, fits), (m) => (message: m.id, at: m.at, words: m.text), (m) => TopicSource.inSpace(c, m, blocked: blocked), stamp: stamp, previous: fits);
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> _calls(core.TopicScan handle) async {
    _now('call')!.forEach(_remember);
    for (final recording in CallRecorder.instance.kept) {
      if (!_current(handle)) return;
      final read = TopicSource.transcriptReader(recording);
      if (read == null) continue;
      final transcript = CallScribe.instance.of(recording);
      if (transcript == null) continue;
      for (final part in core.topicScanChunks(transcript.lines.length)) {
        if (!_current(handle)) return;
        final lines = transcript.lines.sublist(part.start, part.end);
        _page(handle, 'call', recording.id, lines,
            (line) => (message: '', at: recording.at.add(line.start).millisecondsSinceEpoch, words: line.text), read);
        if (part.pause) await Future<void>.delayed(Duration.zero);
      }
    }
  }

  Future<void> _thread(Conversation c, core.TopicScan handle) async {
    if (!TopicSource.readable(c)) return;
    final messages = await Sms.instance.messages(c.id, limit: recent, localOnly: true);
    if (!_current(handle)) return;
    final page = [for (final i in core.topicScanWindow(core.TopicWindowKind.texts, messages.length)) messages[i]];
    _page(handle, 'text', '${c.id}', page, (m) => (
      message: m.key, at: m.date.millisecondsSinceEpoch, words: ChatNotice.words(sentWith(m.body).text),
    ), (m) => TopicSource.text(c, m));
    await Future<void>.delayed(Duration.zero);
  }

  Future<void> _messages(List<int> threads, core.TopicScan handle) async {
    if (threads.isNotEmpty) {
      for (final id in threads) {
        if (!_current(handle)) return;
        try {
          final c = await Sms.instance.conversation(id, localOnly: true);
          if (c != null) await _thread(c, handle);
        } catch (_) {
          // The conversation may have been removed.
        }
      }
      return;
    }
    final seen = <int>{};
    var offset = 0;
    while (_current(handle)) {
      final page = await Sms.instance.conversationsPage(limit: recent, offset: offset, localOnly: true);
      final step = core.topicScanPage(
        rows: [for (final c in page.items) (id: c.id, seen: seen.contains(c.id))], offset: offset, next: page.next,
      );
      for (final i in step.positions) {
        if (!_current(handle)) return;
        final c = page.items[i];
        seen.add(c.id);
        try {
          await _thread(c, handle);
        } catch (_) {
          continue;
        }
      }
      final next = step.next;
      if (next == null) break;
      offset = next;
    }
  }
}
