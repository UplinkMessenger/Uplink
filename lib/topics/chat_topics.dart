/// The chat map uses the same sections for navigation, excerpts and optional
/// on-device summaries. Section boundaries are available before the model runs
/// and stay put as it answers. Only recent sections go to the model.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

import '../ai/qwen.dart';
import '../ai/summary_sync.dart';
import '../app_state.dart';
import '../compute/native_compute.dart' show nativeTopicSections, useNativeCompute;
import '../ai/local_ai.dart';
import '../perf/profile.dart';
import '../ai/summaries.dart';
import '../ui/chat/chat_rail.dart' show RailMark;
import 'chat_map_store.dart';

/// Inclusive mark indices, newest first. A section starts on an actual
/// message. Intervening system events occupy space but don't count as speech.
@immutable
class ChatSection {
  const ChatSection({required this.oldest, required this.newest, required this.count, required this.group});

  final int oldest, newest, count;

  /// Assigned from the messages, before any summaries are available.
  final int group;

  // Prefer the actual subject and the most recent update to "hey" / "thanks".
  // A short answer such as "No" or "5:30" still matters.
  static final _smallTalk = RegExp(r'^(?:hi|hey|hello|thanks|thank you|lol+|lmao|(?:ha){2,})[\s!.]*$', caseSensitive: false);
  static final _ack = RegExp(r'^(?:ok(?:ay)?|got it|great|nice|cool|perfect|sounds good)[\s!.]*$', caseSensitive: false);
  static final _content = RegExp(r'[\p{L}\p{N}]', unicode: true);
  static final _update = RegExp(r'\p{N}|\b(?:actually|instead|correction|change of plan|cancelled|canceled|rescheduled)\b', caseSensitive: false, unicode: true);
  static final _condition = RegExp(r'\b(?:until|unless|only if)\s+', caseSensitive: false);

  static bool _substantive(String text) => _content.hasMatch(text) && !_smallTalk.hasMatch(text);

  /// Verbatim alternatives for a fold, including short exchanges, older
  /// history and chats with no model. Don't quote someone we filtered out.
  ({RailMark? first, RailMark? last}) excerpts(List<RailMark> marks) {
    RailMark? fallback, first, last, ack, answer;
    var asked = false;
    for (var i = oldest; i >= newest; i--) {
      final m = marks[i];
      if (m.quiet || !m.summarize) continue;
      fallback ??= m;
      final text = m.text.trim();
      if (!_substantive(text)) continue;
      if (_ack.hasMatch(text)) {
        if (first != null) ack = m;
      } else if (first == null) {
        first = m;
        asked = SummaryKind.endsWithQuestion(text);
      } else if (m.text != first.text || m.who != first.who) {
        last = m;
        // Keep a direct answer over closing pleasantries. Later corrections
        // and new questions take precedence, even from the original author.
        if (SummaryKind.endsWithQuestion(text)) {
          asked = true;
          answer = m;
        } else if (asked || _update.hasMatch(text) || _condition.hasMatch(text)) {
          answer = m;
          asked = false;
        }
      }
    }
    return (first: first ?? fallback, last: answer ?? last ?? ack);
  }

  /// Prefer a substantive reply to the opening message. A brief acknowledgement
  /// or a continuation from the same sender is still useful if that's all we have.
  RailMark? reply(List<RailMark> marks) {
    final opening = marks[oldest];
    RailMark? fallback;
    for (var i = oldest - 1; i >= newest; i--) {
      final m = marks[i];
      if (m.quiet || !m.summarize || m.text.trim().isEmpty || m.text == opening.text) continue;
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

  // A long answer can merit a recap even when there are only two turns.
  bool get worthSummarizing => size >= ChatTopics.fewest || (size >= 2 && lines.length >= 300);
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
    final messages = [for (var i = marks.length - 1; i >= 0; i--) if (!marks[i].quiet) i];
    if (messages.isEmpty) return const [];
    // Before a chat is gone through and never during, which would let go of what is about to be asked for. The words of
    // five chats' newest are kept ([reach]), and this one's questions with those of others.
    if (_terms.length > 5 * reach) _terms.clear();
    if (_questions.length > 8000 + messages.length) _questions.clear();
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
    int midnight(int ms) {
      final day = DateTime.fromMillisecondsSinceEpoch(ms);
      return DateTime(day.year, day.month, day.day + 1).millisecondsSinceEpoch;
    }

    if (useNativeCompute && !debugDartSections) {
      final result = _nativeSections(marks, messages, turns, bookmarks, pinned, midnight);
      if (result != null) {
        assert(() {
          debugNativeSections++;
          return true;
        }());
        return result;
      }
    }

    // The browser, platforms without native grouping and incompatible builds.
    // Bound word analysis to recent messages and short prefixes. Long histories
    // still get time, question and turn boundaries throughout.
    final words = <int, Set<String>>{};
    Set<String> terms(int j) => words.putIfAbsent(j, () => at(j).summarize ? _termsOf(at(j).text) : const {});

    // Number every section up front, including ones that will never get a
    // model answer. Only link recurring subjects supported by the source.
    final subjects = <String, int>{};
    var nextGroup = 0;
    void cut(int end) {
      String? subject;
      if (start >= messages.length - reach) {
        final counts = <String, int>{};
        var highest = 0;
        for (var j = start; j < end; j++) {
          for (final word in terms(j)) {
            final n = counts[word] = (counts[word] ?? 0) + 1;
            if (n > highest) highest = n;
          }
        }
        if (highest >= 2 || (highest == 1 && end == start + 1)) {
          // For a tie, require the entire set to recur.
          subject = (counts.keys.where((w) => counts[w] == highest).toList()..sort()).join(' ');
        }
      }
      final group = subject == null ? nextGroup++ : subjects.putIfAbsent(subject, () => nextGroup++);
      sections.add(ChatSection(oldest: messages[start], newest: end == messages.length ? 0 : messages[end] + 1, count: end - start, group: group));
      start = end;
    }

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
      final asked = previous.summarize && _asks(previous.text);
      final asks = m.summarize && _asks(m.text);
      final question = newTurn && asks && !asked;
      // Near the size limit prefer a change of speaker, keeping an answer
      // with its question when there's room.
      final turnBreak = size >= most - fewest && newTurn && !asked;
      // Don't strand a question at the end of a section when its answer
      // takes a few minutes. Hard boundaries above still take precedence.
      if (newTurn && asked && !asks) continue;
      if (gap >= 5 * 60 * 1000 || turnBreak || changed(j, question)) cut(j);
    }
    cut(messages.length);
    return sections;
  }

  @visibleForTesting
  static bool debugDartSections = false;
  @visibleForTesting
  static int debugNativeSections = 0;

  // The local day, visible message identity and Unicode word rules are shared
  // with Dart. Rust receives one integer per spoken message, plus IDs for
  // recent words. Quiet events re-enter the ranges via the original indices.
  static List<ChatSection>? _nativeSections(
    List<RailMark> marks,
    List<int> messages,
    bool turns,
    Set<String> bookmarks,
    Map<int, int> pinned,
    int Function(int) midnight,
  ) {
    // Mirror the flag bits and history window in native/uplink_compute/src/topics.rs.
    const mine = 1, newSpeaker = 2, question = 4, day = 8, bookmark = 16, longPause = 32, shortPause = 64;
    final n = messages.length;
    // The first term comparison can look back five rows beyond the window.
    final recent = <Set<String>>[];
    var length = 5 + n;
    for (var j = math.max(0, n - reach - 5); j < n; j++) {
      final m = marks[messages[j]];
      final words = m.summarize ? _termsOf(m.text) : const <String>{};
      recent.add(words);
      length += 1 + words.length;
    }
    final result = nativeTopicSections(n, length, (packet) {
      packet[0] = n;
      packet[1] = fewest;
      packet[2] = most;
      packet[3] = reach;
      packet[4] = turns ? 1 : 0;
      var previous = marks[messages.first];
      var tomorrow = midnight(previous.at);
      for (var j = 0; j < n; j++) {
        final m = marks[messages[j]];
        var flags = pinned.isEmpty ? 0 : (pinned[j] ?? 0) << 7;
        if (bookmarks.isNotEmpty && bookmarks.contains(m.id)) flags |= bookmark;
        if (turns) {
          if (m.mine) flags |= mine;
        } else {
          if (m.who != previous.who) flags |= newSpeaker;
          if (m.summarize && _nativeQuestion(m.text)) flags |= question;
          if (m.at >= tomorrow) {
            flags |= day;
            tomorrow = midnight(m.at);
          }
        }
        final gap = m.at - previous.at;
        if (gap >= pause) flags |= longPause;
        if (gap >= 5 * 60 * 1000) flags |= shortPause;
        packet[j + 5] = flags;
        previous = m;
      }

      // Give equal words equal IDs for this call. The group key in Rust is
      // the entire set of most frequent words, independent of their order.
      var pos = 5 + n;
      final ids = <String, int>{};
      for (final words in recent) {
        packet[pos++] = words.length;
        for (final word in words) {
          packet[pos++] = ids[word] ??= ids.length;
        }
      }
      assert(pos == length);
    });
    if (result == null) return null;
    final sections = <ChatSection>[];
    var start = 0;
    for (var i = 0; i < result.length; i += 2) {
      final end = result[i];
      sections.add(ChatSection(oldest: messages[start], newest: end == n ? 0 : messages[end] + 1, count: end - start, group: result[i + 1]));
      start = end;
    }
    return sections;
  }

  // A trailing question mark may be followed by punctuation or emoji. Stop
  // on the first ASCII letter or digit. Defer Unicode categories to the very
  // same cached predicate used for the rest of the app's summaries.
  static bool _nativeQuestion(String text) {
    final limit = math.max(0, text.length - 16);
    for (var i = text.length - 1; i >= limit; i--) {
      final c = text.codeUnitAt(i);
      if (c == 0x3f || c == 0xff1f || c == 0x61f) return true;
      if (c > 127) {
        // Avoid a Unicode regex and a retained cache key for a short line
        // containing no question mark anywhere (e.g. a CJK sentence).
        if (text.length <= 256 && !text.contains('?') && !text.contains('？') && !text.contains('؟')) return false;
        return _asks(text);
      }
      if ((c >= 48 && c <= 57) || ((c | 32) >= 97 && (c | 32) <= 122)) return false;
    }
    // Long punctuation tails also benefit from the shared answer cache.
    return limit != 0 && _asks(text);
  }

  // What [sectionsOf] has found in messages, by what they say. It goes through the whole chat at each message that
  // comes or is edited, and all the others say what they said.
  static final _terms = <String, Set<String>>{};
  static final _questions = <String, bool>{};

  /// The words of a message's first 256 letters, for [sectionsOf]: to look at, never to change.
  static Set<String> _termsOf(String text) => _terms[text] ??= () {
    debugWordPasses++;
    return wordsOf(text.length > 256 ? text.substring(0, 256) : text);
  }();

  /// Whether a message ends on a question, for [sectionsOf].
  static bool _asks(String text) => _questions[text] ??= () {
    debugQuestionPasses++;
    return SummaryKind.endsWithQuestion(text);
  }();

  /// How many messages' words [sectionsOf] has gone through, and how many it has looked for a question at the end of,
  /// for a test to count.
  @visibleForTesting
  static int debugWordPasses = 0, debugQuestionPasses = 0;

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
      for (var i = section.oldest; i >= section.newest; i--) {
        final m = marks[i];
        if (m.quiet || !m.summarize || m.text.trim().isEmpty) continue;
        said.add(i);
      }
      if (said.isEmpty) continue;
      // Share a bounded budget between messages. The UI excerpt used to
      // cut off corrections at the end of long messages after 200 characters.
      final limit = math.min(900, 3200 ~/ said.length);
      final lines = <String>[];
      for (final i in said) {
        final m = marks[i];
        final name = m.name.length > 48 ? m.name.characters.take(48).toString() : m.name;
        final text = m.text.trim();
        final body = text.length <= limit || text.characters.skip(limit).isEmpty ? text
            : '${text.characters.take(limit ~/ 2)} … ${text.characters.takeLast(limit ~/ 2)}';
        lines.add(SummaryKind.line(mine: m.mine, who: name, text: body));
      }
      chunks.add(TopicChunk(section: section, said: said, lines: lines.join('\n')));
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
      var w = m[0]!.replaceAll(_possessive, '');
      if (w.length < 3 || _stop.contains(w)) continue;
      w = w.replaceAll("'", '');
      if (w.length < 3) continue;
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
  static final _detail = RegExp(
    r'\p{N}+(?:[.:,/-]\p{N}+)*(?:\s*[ap]\.?m\b)?|'
    r'\b(?:today|tonight|tomorrow|yesterday|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b',
    unicode: true, caseSensitive: false,
  );
  static Iterable<String> _details(String text) => _detail.allMatches(text).map((m) => m[0]!.toLowerCase().replaceAll(' ', '').replaceAll('.m', 'm'));
  static final _sentenceEnd = RegExp(r'[.!?。！？](?:\s+|$)');
  static final _preamble = RegExp(
    r"^(?:as an ai\b|i (?:cannot|can't) (?:summarize|provide)|the conversation is in \w+[.]|"
    r"(?:the )?(?:chat|conversation) (?:covers|discusses) various topics\b)",
    caseSensitive: false,
  );
  static final _asker = RegExp(r'^(.{1,48}?) ask(?:s|ed)?\b', caseSensitive: false);

  /// Apply the same checks to all three local backends, including the
  /// system summarizer that cannot take custom instructions. Reject new
  /// numbers as a whole (e.g. 5:30 cannot be assembled from 5 and 30).
  static String? recap(String? answer, String transcript) {
    if (answer == null) return null;
    var text = answer.trim();
    if (_preamble.hasMatch(text) || !ChatSection._content.hasMatch(text)) return null;
    // Don't pass model prose off as a direct quotation from a participant.
    final lines = transcript.split('\n');
    final colon = text.indexOf(': ');
    if (colon > 0 && colon <= 48 && lines.any((line) => line.startsWith(text.substring(0, colon + 2)))) return null;
    // Small models sometimes continue with several minor details or
    // start replaying the chat. Prefer two complete sentences to a cutoff.
    if (text.length > 150) {
      final second = _sentenceEnd.allMatches(text).skip(1).firstOrNull;
      if (second != null) text = text.substring(0, second.end).trimRight();
    }
    final bodies = lines.map(SummaryKind.bodyOf).toList();
    if (_detail.hasMatch(text)) {
      final stated = bodies.expand(_details).toSet();
      if (_details(text).any((d) => !stated.contains(d))) return null;
    }
    // Omitting a final condition can turn a hold into permission. If no
    // part of the condition survived, show the original exchange instead.
    final last = bodies.reversed.where((s) => ChatSection._substantive(s) && !ChatSection._ack.hasMatch(s)).firstOrNull;
    final condition = last == null ? null : ChatSection._condition.firstMatch(last);
    if (condition != null) {
      final clause = last!.substring(condition.end);
      final terms = {...wordsOf(clause), ..._details(clause)};
      final kept = {...wordsOf(text), ..._details(text)};
      if (terms.isNotEmpty && !terms.any(kept.contains)) return null;
    }
    // A small model can swap the asker and addressee. When it explicitly
    // attributes the final question, check that name against the speaker.
    final asker = _asker.firstMatch(text)?[1];
    if (asker != null) {
      final question = SummaryKind.openQuestion(transcript);
      if (question != null) {
        final speaker = question.split(': ').first.toLowerCase();
        if (speaker != asker.toLowerCase() && !speaker.startsWith('${asker.toLowerCase()} ')) return null;
      }
    }
    return brief(text);
  }

  static String? brief(String? said) {
    if (said == null) return null;
    var s = said.trim().replaceFirst(RegExp(r'^(?:(?:summary|tl;?dr)\s*:\s*|the latest (?:news|update) is that\s+)', caseSensitive: false), '');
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
    _terms.clear();
    _questions.clear();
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
