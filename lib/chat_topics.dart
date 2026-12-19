/// The chat map uses the same sections for navigation, excerpts and optional
/// on-device summaries. Section boundaries are available before the model runs
/// and stay put as it answers. Only recent sections go to the model.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

import 'ai/qwen.dart';
import 'app_state.dart';
import 'chat_map_store.dart';
import 'local_ai.dart';
import 'summaries.dart';
import 'ui/chat_rail.dart' show RailMark;

/// Inclusive mark indices, newest first. A section starts on an actual
/// message. Intervening system events occupy space but don't count as speech.
@immutable
class ChatSection {
  const ChatSection({required this.oldest, required this.newest, required this.count});

  final int oldest, newest, count;

  /// Prefer a substantive reply to the opening message. A brief acknowledgement
  /// or a continuation from the same sender is still useful if that's all we have.
  RailMark? reply(List<RailMark> marks) {
    final opening = marks[oldest];
    RailMark? fallback;
    for (var i = oldest - 1; i >= newest; i--) {
      final m = marks[i];
      if (m.quiet || m.text.trim().isEmpty || m.text == opening.text) continue;
      if (m.who != opening.who && m.text.trim().length >= 12) return m;
      if (fallback == null || (fallback.who == opening.who && m.who != opening.who)) fallback = m;
    }
    return fallback;
  }
}

/// The words of a section as read by the model, oldest first.
@immutable
class TopicChunk {
  const TopicChunk({required this.section, required this.said, required this.lines});

  final ChatSection section;
  final List<int> said;
  final String lines;

  // The exact model input also keys LocalAi's cache. Edits, including in the
  // middle of the growing section, must invalidate the old answer.
  String get key => lines;
  int get size => said.length;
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
    Qwen.instance.selection.addListener(() {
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
  static const int pause = 20 * 60 * 1000;

  /// The model only reads whole sections within the newest [reach] messages.
  static const int reach = 400;

  /// Wait for a burst to settle before asking about it.
  static const settle = Duration(milliseconds: 700);

  /// Stands in for the person's choice and the model being here, in tests.
  static bool Function()? debugOn;

  /// There is a model to ask and the person has summaries on.
  static bool get on => debugOn?.call() ?? instance._on;

  bool get _on => Summaries.instance.topicsChosen && Summaries.instance.status == 'available';

  /// All loaded messages, oldest section first. The previous section keeps
  /// any events before the next opening. A new prompt in an assistant chat
  /// starts its own turn, even when the exchange is only two messages long.
  static List<ChatSection> sectionsOf(List<RailMark> marks, {bool turns = false, Set<String> bookmarks = const {}, Map<Object, List<Object>> collapsed = const {}}) {
    final messages = [for (var i = marks.length - 1; i >= 0; i--) if (!marks[i].quiet) i];
    if (messages.isEmpty) return const [];
    RailMark at(int j) => marks[messages[j]];
    final sections = <ChatSection>[];
    var start = 0;
    // A fold covers exactly the messages the reader saw when they closed it.
    // Pin both ends through paging and new replies. An insertion, removal or
    // reordering inside the fold invalidates it instead of hiding new speech.
    final pinned = <int, int>{};
    if (collapsed.isNotEmpty) {
      for (var j = 0; j < messages.length; j++) {
        final ids = collapsed[at(j).identity];
        if (ids == null || ids.isEmpty || j + ids.length > messages.length) continue;
        var k = 0;
        while (k < ids.length && at(j + k).identity == ids[k]) {
          k++;
        }
        if (k == ids.length) pinned[j] = j + k;
      }
    }
    void cut(int end) {
      sections.add(ChatSection(oldest: messages[start], newest: end == messages.length ? 0 : messages[end] + 1, count: end - start));
      start = end;
    }

    int midnight(int ms) {
      final day = DateTime.fromMillisecondsSinceEpoch(ms);
      return DateTime(day.year, day.month, day.day + 1).millisecondsSinceEpoch;
    }

    // Bound word analysis to recent messages and short prefixes. Long histories
    // still get time, question and turn boundaries throughout.
    final words = <int, Set<String>>{};
    Set<String> terms(int j) => words.putIfAbsent(j, () {
      final text = at(j).text;
      return wordsOf(text.length > 256 ? text.substring(0, 256) : text);
    });

    // A new subject needs evidence on both sides. An isolated unfamiliar
    // word, a greeting, or a single off-topic reply doesn't split a section.
    bool changed(int j, bool question) {
      if (j < messages.length - reach) return question;
      if (terms(j).isEmpty) return false;
      final before = <String>{}, repeated = <String>{};
      for (var k = math.max(start, j - 5); k < j; k++) {
        for (final w in terms(k)) {
          if (!before.add(w)) repeated.add(w);
        }
      }
      if (terms(j).any(before.contains)) return false;
      if (question) return true;
      if (repeated.isEmpty) return false;
      final next = <String>{};
      for (var k = j + 1; k < math.min(j + 5, messages.length); k++) {
        if (at(k).at - at(k - 1).at >= pause) break;
        next.addAll(terms(k));
      }
      return terms(j).any(next.contains) && !next.any(repeated.contains);
    }

    var tomorrow = midnight(at(0).at);
    for (var j = 1; j < messages.length; j++) {
      final m = at(j), previous = at(j - 1);
      final gap = m.at - previous.at;
      final day = m.at >= tomorrow;
      if (day) tomorrow = midnight(m.at);
      final size = j - start;
      if (pinned.isNotEmpty) {
        final end = pinned[start];
        if (end != null && j < end) continue;
        if (j == end || pinned.containsKey(j)) {
          cut(j);
          continue;
        }
      }
      if (size >= most || bookmarks.contains(m.id) || (turns ? m.mine : day || gap >= pause)) {
        cut(j);
        continue;
      }
      if (turns || size < fewest) continue;
      final newTurn = m.who != previous.who;
      final question = newTurn && _question.hasMatch(m.text) && !_question.hasMatch(previous.text);
      // Near the size limit prefer a change of speaker, keeping an answer
      // with its question when there's room.
      final turnBreak = size >= most - fewest && newTurn && !_question.hasMatch(previous.text);
      if (gap >= 5 * 60 * 1000 || turnBreak || changed(j, question)) cut(j);
    }
    cut(messages.length);
    return sections;
  }

  static final _question = RegExp(r'[?？؟]\s*$');
  static final _word = RegExp(r"[\p{L}\p{N}']+", unicode: true);
  static final _possessive = RegExp(r"'s$");

  /// Prepare only whole recent sections. Attachments and system events have
  /// a place on the map but are never passed off as words someone wrote.
  static List<TopicChunk> chunksOf(List<RailMark> marks, {List<ChatSection>? sections}) {
    final chunks = <TopicChunk>[];
    var count = 0;
    for (final section in (sections ?? sectionsOf(marks)).reversed) {
      count += section.count;
      if (count > reach) break;
      final said = <int>[];
      final lines = <String>[];
      for (var i = section.oldest; i >= section.newest; i--) {
        final m = marks[i];
        if (m.quiet || !m.summarize || m.text.trim().isEmpty) continue;
        said.add(i);
        lines.add(SummaryKind.line(mine: m.mine, who: m.name, text: m.excerpt));
      }
      if (said.isNotEmpty) chunks.add(TopicChunk(section: section, said: said, lines: lines.join('\n')));
    }
    return chunks.reversed.toList();
  }

  static const _stop = {
    'the', 'and', 'for', 'are', 'but', 'not', 'you', 'your', 'all', 'any', 'can', 'had', 'her', 'was', 'one', 'our',
    'out', 'has', 'his', 'how', 'its', 'let', 'who', 'did', 'yes', 'yeah', 'yep', 'nope', 'too', 'use', 'that',
    'with', 'have', 'this', 'will', 'from', 'they', 'them', 'been', 'were', 'what', 'when', 'where', 'which', 'just',
    'like', 'about', 'into', 'than', 'then', 'there', 'their', 'some', 'would', 'could', 'should', 'also', 'very',
    'really', 'much', 'more', 'most', 'okay', 'lol', 'lmao', 'haha', 'omg', 'got', 'get', 'gets', 'going', 'gonna',
    'want', 'know', 'think', 'thing', 'things', 'still', 'even', 'well', 'here', 'only', 'over', 'back', 'time',
    'today', 'now', 'new', 'say', 'said', 'says', 'tell', 'told', 'make', 'made', 'see', 'look', 'way', 'good',
    'great', 'nice', 'cool', 'sure', 'right', 'thanks', 'thank', 'please', 'hey', 'hello', 'sorry', 'maybe',
    'probably', 'actually', 'chat', 'talk', 'talking', 'discussion', 'discuss', 'discussing', 'topic', 'conversation',
    'someone', 'everyone', 'asks', 'asked', 'mentions', 'mentioned', 'shares', 'shared', 'replies', 'replied',
    'agrees', 'wants', 'doesn', 'don', 'didn', 'isn', 'wasn', 'can\'t', 'don\'t', 'it\'s', 'i\'m', 'that\'s', 'mine',
    'hers',
  };

  /// The words of [text] that say something: lower case, three letters or more, not the commonest, a plural's
  /// trailing s left off.
  static Set<String> wordsOf(String text) {
    final out = <String>{};
    for (final m in _word.allMatches(text.toLowerCase())) {
      var w = m[0]!.replaceAll(_possessive, '').replaceAll("'", '');
      if (w.length < 3 || _stop.contains(w)) continue;
      if (w.length > 3 && w.endsWith('s') && !w.endsWith('ss')) w = w.substring(0, w.length - 1);
      out.add(w);
    }
    return out;
  }

  /// A model's answer as a name: its first line, without "Topic:", quotes or a full stop, one to three words, the first
  /// letter a capital. Null where nothing is left, or it is too long to be a name.
  static String? tidy(String? said) {
    if (said == null) return null;
    var s = said.trim().split('\n').first.trim();
    s = s.replaceAll(RegExp(r'^(topic|heading|title)\s*:\s*', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r'^(the )?(topic|chat|conversation) (is|was) (about )?', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r'''^["'“”‘’*_\s]+|["'“”‘’*_.!?,;:\s]+$'''), '').trim();
    final words = s.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty || words.length > 5) return null;
    s = words.take(3).join(' ');
    if (s.length > 28) return null;
    return s[0].toUpperCase() + s.substring(1);
  }

  /// Leave room for a short second sentence. The card does the final
  /// truncation at its actual width and text scale.
  static const briefMost = 220;
  static String? brief(String? said) {
    if (said == null) return null;
    var s = said.trim().replaceAll(RegExp(r'^(summary|tl;?dr)\s*:\s*', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r'^[“”"*_\s]+|[“”"*_\s]+$'), '').replaceAll(RegExp(r'\s+'), ' ');
    if (s.isEmpty) return null;
    if (s.length > briefMost) {
      final head = s.characters.take(briefMost - 1).toString();
      final cut = head.lastIndexOf(' ');
      s = '${cut > briefMost ~/ 2 ? head.substring(0, cut) : head}…';
    }
    return s[0].toUpperCase() + s.substring(1);
  }

  /// Two names are one topic: the same words that say something, or one's words all among the other's ("Dog" and
  /// "Sam's dog", "Game" and "New game").
  static bool sameTopic(String a, String b) {
    return _sameWords(wordsOf(a), wordsOf(b), a, b);
  }

  static bool _sameWords(Set<String> x, Set<String> y, String a, String b) {
    if (x.isEmpty || y.isEmpty) return a.trim().toLowerCase() == b.trim().toLowerCase();
    return x.containsAll(y) || y.containsAll(x);
  }

  /// Repeated subjects share a colour, never a summary or a jump target.
  /// A single answer is useful even if all other sections are still waiting.
  static List<RailTopic> topicsOf(List<RailMark> marks, List<TopicChunk> chunks, String? Function(TopicChunk) labelOf) {
    final groups = <({String name, Set<String> words})>[];
    final subjects = <String, int>{};
    final topics = <RailTopic>[];
    for (final c in chunks) {
      final name = labelOf(c);
      if (name == null) continue;
      // The model can describe a return to a subject in completely different
      // words. Link sections with the same clearly dominant word in the chat.
      final counts = <String, int>{};
      for (final i in c.said) {
        for (final w in wordsOf(marks[i].excerpt)) {
          counts[w] = (counts[w] ?? 0) + 1;
        }
      }
      String? main;
      var most = 1;
      counts.forEach((word, count) {
        if (count > most) {
          most = count;
          main = word;
        } else if (count == most) {
          main = null;
        }
      });
      final words = wordsOf(name);
      var g = subjects[main] ?? groups.indexWhere((x) => _sameWords(x.words, words, x.name, name));
      if (g < 0) {
        g = groups.length;
        groups.add((name: name, words: words));
      }
      if (main != null) subjects[main!] = g;
      topics.add(RailTopic(newest: c.section.newest, oldest: c.section.oldest, label: name, group: g));
    }
    return topics;
  }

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

  /// Redraw only the chat whose summaries changed.
  int versionOf(String chat) => _chats[chat]?.version ?? 0;

  List<RailTopic> topicsFor(String chat, List<RailMark> marks, {List<TopicChunk>? chunks}) {
    final n = _chats[chat];
    if (!on || n == null) return const [];
    return topicsOf(marks, chunks ?? chunksOf(marks), (c) => n.answers[c.key]);
  }

  /// Summarize the newest sections first, once a burst settles. Keep answers
  /// only for the current window, even in a chat left open for days.
  void ask(String chat, List<RailMark> marks, {List<TopicChunk>? chunks, AppState? app}) {
    if (!on || chat.isEmpty) return;
    final recent = chunks ?? chunksOf(marks);
    final n = _of(chat);
    n.background = const [];
    n.warmKeys = const {};
    n.allowed = null;
    n.keys = {for (final c in recent) c.key};
    n.answers.removeWhere((key, _) => !n.keys.contains(key));
    n.restore(app, chat, recent);
    n.waiting = [
      for (final c in recent.reversed)
        if (c.size >= fewest && !n.answers.containsKey(c.key)) c,
    ];
    if (n.waiting.isEmpty) return;
    _schedule();
  }

  /// Prepare only whole sections inside the newest twenty messages. Use
  /// the same boundaries as the opened chat, including saved bookmarks.
  /// A refresh here must never replace work requested by the reader.
  void prepare(String chat, List<RailMark> marks, {required bool Function() allowed, bool turns = false, Set<String> bookmarks = const {}, AppState? app}) {
    if (!on || chat.isEmpty || !allowed()) return;
    final sections = sectionsOf(marks, turns: turns, bookmarks: bookmarks,
        collapsed: app == null ? const {} : ChatMapStore.foldsFor(app, chat));
    final window = [for (final s in sections) if (s.oldest < Summaries.most) s];
    final recent = chunksOf(marks, sections: window).reversed.where((c) => c.size >= fewest).toList();
    if (recent.isEmpty && !_chats.containsKey(chat)) return;
    final n = _of(chat);
    n.allowed = allowed;
    n.warmKeys = {for (final c in recent) c.key};
    n.answers.removeWhere((key, _) => !n.keys.contains(key) && !n.warmKeys.contains(key));
    n.restore(app, chat, recent);
    n.background = [for (final c in recent) if (!n.answers.containsKey(c.key) && !n.keys.contains(c.key)) c];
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
        if (n.answers.containsKey(c.key)) continue;
        final name = brief(await LocalAi.instance.summarize(c.lines, kind: SummaryKind.chatMap));
        if (!on || _chats[entry.key] != n) continue;
        if (!n.keys.contains(c.key) && (!background || !n.warmKeys.contains(c.key) || n.allowed?.call() != true)) continue;
        n.answers[c.key] = name;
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
  AppState? app;
  void restore(AppState? state, String chat, Iterable<TopicChunk> chunks) {
    if (state == null) return;
    app = state;
    for (final c in chunks) {
      if (c.size < ChatTopics.fewest || answers.containsKey(c.key)) continue;
      final saved = ChatMapStore.summary(state, chat, c.lines);
      if (saved != null) answers[c.key] = saved;
    }
  }

  final Map<String, String?> answers = {};
  Set<String> keys = {};
  Set<String> warmKeys = const {};
  List<TopicChunk> waiting = [];
  List<TopicChunk> background = const [];
  bool Function()? allowed;
  // Zero means the map needs to submit its chunks again.
  int version = 1;
}

/// A topic drawn from [summary], a model's sentence on [text] (a conversation's lines), where the device's model only
/// sums up: the word of the summary the conversation itself says most (not a name), or an earlier topic that has it.
String? topicFromSummary(String summary, String text, {List<String> earlier = const []}) {
  final names = {
    for (final line in text.split('\n'))
      if (line.contains(':')) ...ChatTopics.wordsOf(line.substring(0, line.indexOf(':'))),
  };
  final said = <String, int>{};
  for (final line in text.split('\n')) {
    for (final w in ChatTopics.wordsOf(line.contains(':') ? line.substring(line.indexOf(':') + 1) : line)) {
      said[w] = (said[w] ?? 0) + 1;
    }
  }
  String? best;
  var most = 0;
  for (final w in ChatTopics.wordsOf(summary)) {
    if (names.contains(w)) continue;
    final n = said[w] ?? 0;
    if (n > most) {
      most = n;
      best = w;
    }
  }
  if (best == null) return null;
  final found = best;
  final again = earlier.where((e) => ChatTopics.wordsOf(e).contains(found)).firstOrNull;
  return again ?? found[0].toUpperCase() + found.substring(1);
}
