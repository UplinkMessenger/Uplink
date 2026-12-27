/// The chat map uses the same sections for navigation, excerpts and optional
/// on-device summaries. Section boundaries are available before the model runs
/// and stay put as it answers. Only recent sections go to the model.
library;

import 'dart:async';
import 'dart:collection';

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
      _chats.clear();
      notifyListeners();
    });
  }
  static final ChatTopics instance = ChatTopics._();

  /// Short exchanges already fit in the preview. Keep longer ones within
  /// the input budget of one on-device summary.
  static const int fewest = 4, most = 18;
  static const briefMost = 220;
  static const int pause = 20 * 60 * 1000;

  /// The model only reads whole sections within the newest [reach] messages.
  static const int reach = 400;

  /// Wait for a burst to settle before asking about it.
  static const settle = Duration(milliseconds: 700);

  /// Stands in for the person's choice and the model being here, in tests.
  static bool Function()? debugOn;

  /// Desktop answers can be displayed even on a phone with no model.
  static bool get on => debugOn?.call() ?? instance._on;

  static bool get canGenerate => debugOn?.call() ?? (Summaries.instance.topicsChosen && Summaries.instance.status == 'available');
  bool get _on => canGenerate || (Summaries.instance.topicsChosen && SummarySync.instance.hasMap);

  void _syncChanged() {
    final sync = SummarySync.instance;
    for (final n in _chats.values) {
      if (sync.sending) {
        for (final e in n.answers.entries) {
          if (n.keys.contains(e.key) || n.allowed?.call() == true) sync.publish(SummaryKind.chatMap, e.key, e.value);
        }
      }
      if (n.keys.isNotEmpty) n.version++;
    }
    notifyListeners();
  }

  static String? _desktopAnswer(TopicChunk chunk) {
    final answer = SummarySync.instance.lookup(SummaryKind.chatMap, chunk.lines);
    return answer == null ? null : recap(answer, chunk.lines);
  }

  /// All loaded messages, oldest section first. The previous section keeps
  /// any events before the next opening. A new prompt in an assistant chat
  /// starts its own turn, even when the exchange is only two messages long.
  static List<ChatSection> sectionsOf(List<RailMark> marks, {bool turns = false, Set<String> bookmarks = const {}, Map<Object, List<Object>> collapsed = const {}}) {
    final ranges = core.recapRanges(
      marks: marks.reversed.map(_mark).toList(),
      turns: turns,
      bookmarks: bookmarks.toList(),
      folds: [for (final group in collapsed.values) group.map(_id).toList()],
    );
    return [for (final r in ranges)
      ChatSection(oldest: marks.length - 1 - r.first, newest: marks.length - r.end, count: r.count, group: r.group),
    ];
  }

  @visibleForTesting
  static int debugWordPasses = 0, debugQuestionPasses = 0;

  static List<TopicChunk> chunksOf(List<RailMark> marks, {List<ChatSection>? sections}) {
    final groups = sections ?? sectionsOf(marks);
    final chunks = core.recapChunks(marks.reversed.map(_mark).toList(), [
      for (final s in groups)
        (first: marks.length - 1 - s.oldest, end: marks.length - s.newest, count: s.count, group: s.group),
    ]);
    List<int> said(ChatSection s) => [
      for (var i = s.oldest; i >= s.newest; i--)
        if (!marks[i].quiet && marks[i].summarize && marks[i].text.trim().isNotEmpty) i,
    ];
    return [for (final c in chunks)
      TopicChunk(section: groups[c.section], said: said(groups[c.section]), lines: c.text, worthSummarizing: c.worth),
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

  /// Recent chats in order of last access.
  final LinkedHashMap<String, _Named> _chats = LinkedHashMap();
  // Room for the recent chats and reply threads prepared at startup, plus
  // the reader's own history. Evict idle background entries first.
  static const _keptChats = 96;

  Timer? _soon;
  bool _working = false;

  _Named _of(String chat) {
    final had = _chats.remove(chat);
    final n = had ?? _Named();
    _chats[chat] = n;
    if (_chats.length > _keptChats) {
      final idle = _chats.entries.where((e) => e.key != chat && e.value.keys.isEmpty && e.value.background.isEmpty);
      _chats.remove(idle.firstOrNull?.key ?? _chats.keys.first);
    }
    return n;
  }

  // A phone can start with synced summaries before a local model becomes
  // available, or resume local work when desktop summaries are disabled.
  (bool, bool) get _sources => (canGenerate, SummarySync.instance.hasMap);

  /// A change of sources asks the rail to resubmit its visible sections.
  int versionOf(String chat) {
    final n = _chats[chat];
    return n == null || (n.sources != null && n.sources != _sources) ? 0 : n.version;
  }

  List<RailTopic> topicsFor(String chat, List<RailMark> marks, {List<TopicChunk>? chunks}) {
    final n = _chats[chat];
    if (!on || n == null) return const [];
    return topicsOf(marks, chunks ?? chunksOf(marks), (c) => _desktopAnswer(c) ?? n.answers[c.key]);
  }

  /// Summarize the newest sections first, once a burst settles. Keep answers
  /// only for the current window, even in a chat left open for days.
  void ask(String chat, List<RailMark> marks, {List<TopicChunk>? chunks, AppState? app}) {
    if (!on || chat.isEmpty) return;
    final recent = chunks ?? chunksOf(marks);
    final n = _of(chat);
    n.sources = _sources;
    n.background = const [];
    n.warmKeys = const {};
    n.allowed = null;
    n.keys = {for (final c in recent) c.key};
    n.prune();
    n.restore(app, chat, recent);
    n.waiting = [
      for (final c in recent.reversed)
        if (canGenerate && c.worthSummarizing && n.needsAnswer(c.key) && _desktopAnswer(c) == null) c,
    ];
    if (n.waiting.isEmpty) return;
    _schedule();
  }

  /// Prepare only whole sections inside the newest twenty messages. Use
  /// the same boundaries as the opened chat, including saved bookmarks.
  /// A refresh here must never replace work requested by the reader.
  void prepare(String chat, List<RailMark> marks, {required bool Function() allowed, bool turns = false, Set<String> bookmarks = const {}, AppState? app}) {
    if (!canGenerate || chat.isEmpty || !allowed()) return;
    final prep = ProfileSession.begin(ProfileTask.mapPrep);
    final sections = sectionsOf(marks, turns: turns, bookmarks: bookmarks,
        collapsed: app == null ? const {} : ChatMapStore.foldsFor(app, chat));
    final window = [for (final s in sections) if (s.oldest < Summaries.most) s];
    final recent = chunksOf(marks, sections: window).reversed.where((c) => c.worthSummarizing).toList();
    prep?.end();
    if (recent.isEmpty && !_chats.containsKey(chat)) return;
    final n = _of(chat);
    n.allowed = allowed;
    n.warmKeys = {for (final c in recent) c.key};
    n.prune();
    n.restore(app, chat, recent);
    n.background = [for (final c in recent) if (n.needsAnswer(c.key) && !n.keys.contains(c.key)) c];
    if (n.background.isNotEmpty) _schedule();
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
        // Prioritize the most recently opened chat. Background jobs are
        // submitted in order of recency, with a channel before its replies.
        final newest = _chats.entries.toList().reversed;
        final entry = newest.where((e) => e.value.waiting.isNotEmpty).firstOrNull ??
            _chats.entries.where((e) => e.value.background.isNotEmpty).firstOrNull;
        if (entry == null) break;
        final n = entry.value;
        final background = n.waiting.isEmpty;
        final c = (background ? n.background : n.waiting).removeAt(0);
        if (background && n.allowed?.call() != true) {
          n.background = const [];
          continue;
        }
        if (!canGenerate || !n.needsAnswer(c.key) || _desktopAnswer(c) != null) continue;
        bool wanted() => canGenerate && _chats[entry.key] == n && _desktopAnswer(c) == null &&
            (n.keys.contains(c.key) || (background && n.warmKeys.contains(c.key) && n.allowed?.call() == true));
        final response = await LocalAi.instance.summarize(c.lines, kind: SummaryKind.chatMap,
            task: background ? ProfileTask.prefetch : ProfileTask.map, wanted: wanted);
        if (!wanted()) continue;
        if (response == null) {
          ProfileSession.summaryEvent(SummaryEvent.mapFailure);
          n.retryAfter[c.key] = clock.now().add(const Duration(minutes: 1));
          continue;
        }
        n.retryAfter.remove(c.key);
        // Keep intentional quality rejections in memory. A temporary provider
        // failure can be retried when this section next appears after cooldown.
        final name = recap(response, c.lines);
        n.answers[c.key] = name;
        SummarySync.instance.publish(SummaryKind.chatMap, c.lines, name);
        final app = n.app;
        if (app != null && name != null) ChatMapStore.saveSummary(app, entry.key, c.lines, name);
        n.version++;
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
    _chats.clear();
    _working = false;
  }
}

class _Named {
  (bool, bool)? sources;
  AppState? app;
  void restore(AppState? state, String chat, Iterable<TopicChunk> chunks) {
    if (state == null) return;
    app = state;
    for (final c in chunks) {
      if (!c.worthSummarizing || answers.containsKey(c.key)) continue;
      final saved = ChatMapStore.summary(state, chat, c.lines);
      if (saved != null) {
        ProfileSession.summaryEvent(SummaryEvent.savedMap);
        answers[c.key] = saved;
        SummarySync.instance.publish(SummaryKind.chatMap, c.lines, saved);
      }
    }
  }

  final Map<String, String?> answers = {};

  final retryAfter = <String, DateTime>{};

  bool needsAnswer(String key) {
    if (answers.containsKey(key)) return false;
    final after = retryAfter[key];
    return after == null || !clock.now().isBefore(after);
  }

  void prune() {
    bool unused(String key, Object? _) => !keys.contains(key) && !warmKeys.contains(key);
    answers.removeWhere(unused);
    retryAfter.removeWhere(unused);
  }

  Set<String> keys = {};
  Set<String> warmKeys = const {};
  List<TopicChunk> waiting = [];
  List<TopicChunk> background = const [];
  bool Function()? allowed;
  // Zero means the map needs to submit its chunks again.
  int version = 1;
}
