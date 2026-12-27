/// The chat map uses the same sections for navigation, excerpts and optional
/// on-device summaries. Section boundaries are available before the model runs
/// and stay put as it answers. Only recent sections go to the model.
library;

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../ai/qwen.dart';
import '../ai/summary_sync.dart';
import '../app_state.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../ai/local_ai.dart';
import '../perf/profile.dart';
import '../ai/summaries.dart';
import '../ui/chat/chat_rail.dart' show RailMark;
import 'chat_map_store.dart';

String _id(Object id) => id is String ? id : 'local:${identityHashCode(id)}';

core.RecapMark _mark(RailMark mark) {
  final date = DateTime.fromMillisecondsSinceEpoch(mark.at);
  return (id: _id(mark.identity), at: mark.at, day: date.year * 10000 + date.month * 100 + date.day,
    who: mark.who, name: mark.name, mine: mark.mine, text: mark.text, event: mark.quiet, hidden: !mark.summarize);
}

/// Inclusive mark indices, newest first. A section starts on an actual
/// message. Intervening system events occupy space but don't count as speech.
@immutable
class ChatSection {
  const ChatSection({required this.oldest, required this.newest, required this.count, required this.group});

  final int oldest, newest, count;

  /// Assigned from the messages, before any summaries are available.
  final int group;

  core.RecapExcerpt _excerpt(List<RailMark> marks) =>
      core.recapExcerpt([for (var i = oldest; i >= newest; i--) _mark(marks[i])]);

  ({RailMark? first, RailMark? last}) excerpts(List<RailMark> marks) {
    final excerpt = _excerpt(marks);
    RailMark? at(int? i) => i == null ? null : marks[oldest - i];
    return (first: at(excerpt.first), last: at(excerpt.last));
  }

  RailMark? reply(List<RailMark> marks) {
    final i = _excerpt(marks).reply;
    return i == null ? null : marks[oldest - i];
  }
}

/// The words of a section as read by the model, oldest first.
@immutable
class TopicChunk {
  const TopicChunk({required this.section, required this.said, required this.lines, required this.worthSummarizing});

  final ChatSection section;
  final List<int> said;
  final String lines;

  // The exact model input also keys LocalAi's cache. Edits, including in the
  // middle of the growing section, must invalidate the old answer.
  String get key => lines;
  int get size => said.length;

  final bool worthSummarizing;
}

/// One stretch of a chat about one thing, as the map draws it.
@immutable
class RailTopic {
  const RailTopic({required this.newest, required this.oldest, required this.label, required this.group});

  /// Where it is in the chat's marks (newest first): from [newest] to [oldest], both in it.
  final int newest, oldest;

  /// This section’s own summary, even if the subject came up earlier.
  final String label;

  /// Which topic it is, by the order the chat first came to each: stretches of one topic share it, and its colour.
  final int group;

  @override
  bool operator ==(Object other) => other is RailTopic && other.newest == newest && other.oldest == oldest && other.label == label && other.group == group;

  @override
  int get hashCode => Object.hash(newest, oldest, label, group);

  @override
  String toString() => 'RailTopic($label #$group, $oldest..$newest)';
}

class ChatTopics extends ChangeNotifier {
  ChatTopics._() {
    SummarySync.instance.addListener(_syncChanged);
    Qwen.instance.summaryChanges.addListener(() {
      _soon?.cancel();
      _soon = null;
      // In-flight answers are discarded by the identity check in _work.
      _adapters.clear();
      notifyListeners();
    });
  }
  static final ChatTopics instance = ChatTopics._();

  /// Short exchanges already fit in the preview. Keep longer ones within
  /// the input budget of one on-device summary.
  static final _limits = core.chatMapLimits();
  static int get fewest => _limits.least;
  static int get most => _limits.most;
  static int get briefMost => _limits.brief;
  static int get pause => _limits.pause;

  /// The model only reads whole sections within the newest [reach] messages.
  static int get reach => _limits.reach;

  /// Wait for a burst to settle before asking about it.
  static final settle = Duration(milliseconds: _limits.settle);

  /// Stands in for the person's choice and the model being here, in tests.
  static bool Function()? debugOn;

  /// Desktop answers can be displayed even on a phone with no model.
  static bool get on => debugOn?.call() ?? instance._on;

  static bool get canGenerate => debugOn?.call() ?? _sources(false);
  bool get _on => _sources(SummarySync.instance.hasMap);
  static bool _sources(bool synced) => core.chatMapSources(
    chosen: Summaries.instance.topicsChosen, available: Summaries.instance.status == 'available', synced: synced,
  );

  bool _hadMap = SummarySync.instance.hasMap;

  void _syncChanged() {
    final sync = SummarySync.instance;
    final change = core.chatMapSync(previous: _hadMap, desktop: sync.hasMap, sending: sync.sending);
    _hadMap = change.desktop;
    if (!change.publish && !change.notify) return;
    for (final adapter in _adapters.values) {
      final result = core.chatMapSynced(
        panel: adapter.panel, change: change, allowed: change.publish && adapter.allowed?.call() == true,
      );
      adapter.panel = result.panel;
      for (final answer in result.answers) {
        sync.publish(SummaryKind.chatMap, answer.lines, answer.name);
      }
    }
    if (change.notify) notifyListeners();
  }

  static String? _lookup(String lines) => SummarySync.instance.lookup(SummaryKind.chatMap, lines);

  /// All loaded messages, oldest section first. The previous section keeps
  /// any events before the next opening. A new prompt in an assistant chat
  /// starts its own turn, even when the exchange is only two messages long.
  static List<ChatSection> sectionsOf(List<RailMark> marks, {bool turns = false, Set<String> bookmarks = const {}, Map<Object, List<Object>> collapsed = const {}}) {
    final all = marks.reversed.toList();
    var spoken = 0;
    for (final m in all) {
      if (!m.quiet) spoken++;
    }
    // What each message says was found out when it came: it goes through the whole chat at each one that comes or is edited.
    final fresh = <String>{}, unread = <String>{};
    final read = <int>{};
    var left = spoken;
    for (final (i, m) in all.indexed) {
      if (m.quiet) continue;
      final recent = left-- <= _read;
      if (!m.summarize) continue;
      if (!turns && !_asks.containsKey(m.text)) fresh.add(m.text);
      if (recent) {
        read.add(i);
        if (!_subjects.containsKey(m.text)) unread.add(m.text);
      }
    }
    if (_asks.length + fresh.length > 8000 + spoken) {
      _asks.clear();
      fresh.addAll([if (!turns) for (final m in all) if (!m.quiet && m.summarize) m.text]);
    }
    if (_subjects.length + unread.length > 5 * _read) {
      _subjects.clear();
      unread.addAll([for (final i in read) all[i].text]);
    }
    if (fresh.isNotEmpty) {
      final texts = fresh.toList();
      debugQuestionPasses += texts.length;
      _asks.addAll(Map.fromIterables(texts, core.recapAsks(texts)));
    }
    if (unread.isNotEmpty) {
      final texts = unread.toList();
      debugWordPasses += texts.length;
      _subjects.addAll(Map.fromIterables(texts, core.recapSubjects(texts)));
    }
    final named = bookmarks.isNotEmpty || collapsed.isNotEmpty;
    // Messages of one day stand together: the calendar is asked once for each.
    var from = 0, to = 0, day = 0;
    int dayOf(int at) {
      if (at < from || at >= to) {
        final d = DateTime.fromMillisecondsSinceEpoch(at);
        from = DateTime(d.year, d.month, d.day).millisecondsSinceEpoch;
        to = DateTime(d.year, d.month, d.day + 1).millisecondsSinceEpoch;
        day = d.year * 10000 + d.month * 100 + d.day;
      }
      return day;
    }

    final ranges = core.recapRanges(
      marks: [
        for (final (i, m) in all.indexed)
          (
            id: named ? _id(m.identity) : '', at: m.at, day: dayOf(m.at), who: m.who, mine: m.mine, event: m.quiet,
            asks: !turns && !m.quiet && m.summarize && _asks[m.text]!, words: read.contains(i) ? _subjects[m.text]! : const [],
          ),
      ],
      turns: turns,
      bookmarks: bookmarks.toList(),
      folds: [for (final group in collapsed.values) group.map(_id).toList()],
    );
    return [for (final r in ranges)
      ChatSection(oldest: marks.length - 1 - r.first, newest: marks.length - r.end, count: r.count, group: r.group),
    ];
  }

  // By a message's text: whether it ends on a question, and what it is about.
  static final _asks = <String, bool>{};
  static final _subjects = <String, List<String>>{};
  static final int _read = core.recapRead();

  @visibleForTesting
  static int debugWordPasses = 0, debugQuestionPasses = 0;

  static List<TopicChunk> chunksOf(List<RailMark> marks, {List<ChatSection>? sections}) {
    final groups = sections ?? sectionsOf(marks);
    final chunks = core.recapChunks(marks.reversed.map(_mark).toList(), [
      for (final s in groups)
        (first: marks.length - 1 - s.oldest, end: marks.length - s.newest, count: s.count, group: s.group),
    ]);
    return [for (final c in chunks)
      TopicChunk(section: groups[c.section], said: c.said, lines: c.text, worthSummarizing: c.worth),
    ];
  }

  static Set<String> wordsOf(String text) => core.recapWords(text).toSet();

  static String? recap(String? answer, String transcript) =>
      answer == null ? null : core.recapChecked(answer, transcript);

  static String? brief(String? said) => said == null ? null : core.recapLabel(said);

  /// Each result fills in its own label. A missing answer cannot affect
  /// the subjects, positions or colours of the other sections.
  static List<RailTopic> topicsOf(List<RailMark> marks, List<TopicChunk> chunks, String? Function(TopicChunk) labelOf) => [
    for (final c in chunks)
      if (labelOf(c) case final name?)
        RailTopic(newest: c.section.newest, oldest: c.section.oldest, label: name, group: c.section.group),
  ];

  // ---- Asking the model, off the chat's way --------------------------------------------------------------------------

  final _adapters = <String, _MapAdapter>{};
  Timer? _soon;
  bool _working = false;
  int get _now => clock.now().millisecondsSinceEpoch;

  List<core.ChatMapIdle> get _order => [
    for (final view in _adapters.values)
      (chat: view.panel.chat, active: view.panel.active, waiting: view.panel.waiting.isNotEmpty, background: view.panel.background.isNotEmpty),
  ];

  int versionOf(String chat) {
    final panel = _adapters[chat]?.panel;
    if (panel == null) return 0;
    return core.chatMapVersion(
      version: panel.version, generated: panel.local, synced: panel.desktop,
      local: canGenerate, desktop: SummarySync.instance.hasMap,
    );
  }

  List<RailTopic> topicsFor(String chat, List<RailMark> marks, {List<TopicChunk>? chunks}) {
    if (!on || !_adapters.containsKey(chat)) return const [];
    final recent = chunks ?? chunksOf(marks);
    final names = core.chatMapLabels(_adapters[chat]!.panel, [for (final c in recent) (lines: c.lines, saved: _lookup(c.lines))]);
    var index = 0;
    return topicsOf(marks, recent, (_) => names[index++]);
  }

  void ask(String chat, List<RailMark> marks, {List<TopicChunk>? chunks, AppState? app}) {
    if (!on || chat.isEmpty) return;
    _submit(chat, chunks ?? chunksOf(marks), app, null);
  }

  /// Prepare only whole sections inside the newest twenty messages. Use
  /// the same boundaries as the opened chat, including saved bookmarks.
  /// A refresh here must never replace work requested by the reader.
  void prepare(String chat, List<RailMark> marks, {required bool Function() allowed, bool turns = false, Set<String> bookmarks = const {}, AppState? app}) {
    if (!canGenerate || chat.isEmpty || !allowed()) return;
    final prep = ProfileSession.begin(ProfileTask.mapPrep);
    final sections = sectionsOf(marks, turns: turns, bookmarks: bookmarks,
        collapsed: app == null ? const {} : ChatMapStore.foldsFor(app, chat));
    final window = core.chatMapRecent([for (final s in sections) s.oldest]);
    final recent = chunksOf(marks, sections: [for (final i in window) sections[i]]);
    prep?.end();
    _submit(chat, recent, app, allowed);
  }

  void _submit(String chat, List<TopicChunk> recent, AppState? app, bool Function()? allowed) {
    final choice = core.chatMapSubmit(
      prior: _adapters[chat]?.panel, chat: chat, local: canGenerate, desktop: SummarySync.instance.hasMap, now: _now,
      background: allowed != null, rows: [for (final c in recent) (lines: c.lines, worth: c.worthSummarizing)],
    );
    if (choice == null) return;
    final adapter = _adapters.remove(chat) ?? _MapAdapter();
    adapter.panel = choice.panel;
    adapter.app = app ?? adapter.app;
    adapter.allowed = allowed;
    _adapters[chat] = adapter;
    if (core.chatMapEvict(_order) case final key?) _adapters.remove(key);
    if (app != null) {
      final found = <core.ChatMapLabel>[
        for (final lines in choice.lookup)
          if (ChatMapStore.summary(app, chat, lines) case final answer?) (lines: lines, saved: answer),
      ];
      adapter.panel = core.chatMapRestore(adapter.panel, found);
      for (final row in found) {
        ProfileSession.summaryEvent(SummaryEvent.savedMap);
        SummarySync.instance.publish(SummaryKind.chatMap, row.lines, row.saved);
      }
    }
    if (choice.schedule && core.chatMapNext(_order) != null) _schedule();
  }

  void _schedule() {
    if (_working) return;
    // A busy network must not indefinitely postpone another chat.
    _soon ??= Timer(settle, () {
      _soon = null;
      unawaited(_work());
    });
  }

  Future<void> _work() async {
    if (_working) return;
    _working = true;
    try {
      while (on) {
        final chat = core.chatMapNext(_order);
        if (chat == null) break;
        final adapter = _adapters[chat]!;
        final next = core.chatMapPop(
          panel: adapter.panel, now: _now, permitted: adapter.panel.waiting.isNotEmpty || adapter.allowed?.call() == true,
        );
        adapter.panel = next.panel;
        final request = next.request;
        if (request == null) continue;
        bool wanted() => _adapters[chat] == adapter && core.chatMapWanted(
          panel: adapter.panel, request: request, local: canGenerate,
          desktop: _lookup(request.lines), allowed: !request.background || adapter.allowed?.call() == true,
        );
        if (!wanted()) continue;
        final response = await LocalAi.instance.summarize(request.lines, kind: SummaryKind.chatMap,
            task: request.background ? ProfileTask.prefetch : ProfileTask.map, wanted: wanted);
        if (!wanted()) continue;
        final result = core.chatMapAnswer(panel: adapter.panel, request: request, answer: response, now: _now);
        if (result == null) continue;
        adapter.panel = result.panel;
        if (result.failure) {
          ProfileSession.summaryEvent(SummaryEvent.mapFailure);
          continue;
        }
        SummarySync.instance.publish(SummaryKind.chatMap, request.lines, result.name);
        final app = _adapters[request.chat]?.app;
        if (app != null && result.name != null) ChatMapStore.saveSummary(app, request.chat, request.lines, result.name!);
        notifyListeners();
      }
    } finally {
      _working = false;
    }
  }

  /// Forgets every chat’s summaries, for tests.
  @visibleForTesting
  void debugReset() {
    _soon?.cancel();
    _soon = null;
    _adapters.clear();
    _working = false;
  }
}

class _MapAdapter {
  late core.ChatMapPanel panel;
  AppState? app;
  bool Function()? allowed;
}
