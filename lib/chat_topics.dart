/// The topics of a chat, for its map (lib/ui/chat_rail.dart): where a conversation moves from one thing to another,
/// found by the device's own model, so the map can show each stretch as a band with a short name and go to where it
/// begins (asked 2026-12-13: a group talks about a new game, then someone's dog, then being broke, then the game again;
/// the map shows four named stretches, the two about the game as one topic, by name and colour).
///
/// How:
///
///  * The chat is cut into small pieces of four to ten messages ([ChatTopics.chunksOf]), always at a pause of
///    [ChatTopics.pause], and otherwise where a message's own fingerprint says (content-defined, as a backup tool cuts
///    a file): the same messages are cut the same way whether older ones are read in above them or new ones come
///    below, so a piece named once is never asked about again. Only the newest piece is open, still growing.
///  * Each piece is summed up in a line by the device's model, as TL;DR sums up a conversation (LocalAi.summarize:
///    Qwen where it is here, else the phone's or the Mac's own model; 2026-12-14, after one-to-three-word names came
///    out as guesses like "Sun position"). One piece at a time, oldest first, a moment after the chat last changed, off the chat's way: the chat
///    never waits for it.
///  * Pieces in a row with the same topic are one stretch, named by its first piece's summary; a stretch that says
///    mostly what an earlier one said is that topic again, in its colour. Between two stretches the cut is then moved to where the words
///    change ([refine]), as a piece's edges fall where they fall.
///
/// Nothing leaves the device: the model is the device's own, and the names are kept only in memory, a chat's for as
/// long as the app runs. Off unless the person turns it on in Settings › Summaries (Summaries.topicsChosen). Where
/// there is no model, it is still loading, the person turned summaries off, or the chat
/// has fewer than two stretches, the map is as it was.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'ai/qwen.dart';
import 'local_ai.dart';
import 'summaries.dart';
import 'ui/chat_rail.dart' show RailMark;

/// One piece of a chat, as the model is asked about it.
@immutable
class TopicChunk {
  const TopicChunk({required this.key, required this.said, required this.open, required this.lines});

  /// What it is known by: its messages' fingerprints, or for the open piece its first message's.
  final String key;

  /// Its messages, by their place in the chat's marks (newest first), oldest first.
  final List<int> said;

  /// The newest piece, still growing.
  final bool open;

  /// `<name>: <words>` a line, oldest first, as the model reads a conversation.
  final String lines;

  int get size => said.length;
}

/// One stretch of a chat about one thing, as the map draws it.
@immutable
class RailTopic {
  const RailTopic({required this.newest, required this.oldest, required this.label, required this.group});

  /// Where it is in the chat's marks (newest first): from [newest] to [oldest], both in it.
  final int newest, oldest;

  /// Its name, one to three words; the same for every stretch of one topic.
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
  ChatTopics._();
  static final ChatTopics instance = ChatTopics._();

  /// The fewest and most messages in a piece, and the pause a piece always ends at.
  static const int fewest = 4, most = 10;
  static const int pause = 45 * 60 * 1000;

  /// The most messages of a chat looked at for topics, its newest: what the model reads stays bounded however long
  /// the chat (about forty pieces).
  static const int reach = 400;

  /// How long after the chat last changed its pieces are asked about, so a burst of messages asks once.
  static const settle = Duration(milliseconds: 700);

  /// The open piece is asked about again once it has this many more messages than when it was named.
  static const grownBy = 3;

  /// Stands in for the person's choice and the model being here, in tests.
  static bool Function()? debugOn;

  /// There is a model to ask and the person has summaries on.
  static bool get on => debugOn?.call() ?? instance._on;

  /// Where the device's model stands as asked here (LocalAi.status): a computer never asks for summaries' sake, so
  /// the map asks itself, once, and again once Qwen is fetched.
  String _model = 'unknown';
  bool _looking = false, _heard = false;

  bool get _on {
    if (!Summaries.instance.topicsChosen) return false;
    if (Summaries.instance.status == 'available' || _model == 'available') return true;
    _look();
    return false;
  }

  void _look() {
    if (!_heard) {
      _heard = true;
      Qwen.instance.addListener(() {
        if (Qwen.instance.state == QwenState.ready && _model != 'available') {
          _model = 'unknown';
          _look();
        }
      });
    }
    if (_looking || _model != 'unknown') return;
    _looking = true;
    unawaited(LocalAi.instance.status().then((s) {
      _looking = false;
      _model = s;
      if (s == 'available') notifyListeners();
    }, onError: (Object _) {
      _looking = false;
      _model = 'unavailable';
    }));
  }

  // ---- Cutting a chat into pieces ------------------------------------------------------------------------------------

  /// A message's fingerprint (FNV-1a over when, who and what), the same on every run.
  static int fingerprint(RailMark m) {
    var h = 0x811c9dc5;
    void add(int c) {
      h ^= c & 0xff;
      h = (h * 0x01000193) & 0xffffffff;
    }

    for (final c in '${m.at}\u0001${m.who}\u0001${m.text}'.codeUnits) {
      add(c);
      add(c >> 8);
    }
    return h;
  }

  /// The pieces of [marks] (newest first) worth naming, oldest first: what was said (not what happened), the newest
  /// [reach] of it, started at a piece's edge.
  static List<TopicChunk> chunksOf(List<RailMark> marks) {
    final said = <int>[];
    for (var i = marks.length - 1; i >= 0; i--) {
      final m = marks[i];
      if (!m.quiet && m.text.trim().isNotEmpty) said.add(i);
    }
    if (said.isEmpty) return const [];
    final cuts = <(int, int)>[]; // [from, to) in [said]
    var from = 0;
    for (var j = 0; j < said.length; j++) {
      final size = j - from + 1;
      final last = j == said.length - 1;
      if (last) {
        cuts.add((from, j + 1));
        break;
      }
      final gap = marks[said[j + 1]].at - marks[said[j]].at;
      if (gap > pause || size >= most || (size >= fewest && fingerprint(marks[said[j]]) % 4 == 0)) {
        cuts.add((from, j + 1));
        from = j + 1;
      }
    }
    // The newest pieces up to [reach] messages, whole.
    var start = cuts.length;
    var count = 0;
    while (start > 0 && count + (cuts[start - 1].$2 - cuts[start - 1].$1) <= reach) {
      start--;
      count += cuts[start].$2 - cuts[start].$1;
    }
    if (start == cuts.length) start = cuts.length - 1;
    String name(RailMark m) => m.mine ? 'You' : (m.name.trim().isEmpty ? 'Them' : m.name.trim());
    String words(RailMark m) {
      final w = m.text.replaceAll('\n', ' ').trim();
      return w.length > 200 ? '${w.substring(0, 200)}…' : w;
    }

    return [
      for (var k = start; k < cuts.length; k++)
        () {
          final part = said.sublist(cuts[k].$1, cuts[k].$2);
          final open = k == cuts.length - 1;
          return TopicChunk(
            key: open ? 'open:${fingerprint(marks[part.first]).toRadixString(36)}' : [for (final i in part) fingerprint(marks[i]).toRadixString(36)].join('.'),
            said: part,
            open: open,
            lines: [for (final i in part) '${name(marks[i])}: ${words(marks[i])}'].join('\n'),
          );
        }(),
    ];
  }

  // ---- Names ---------------------------------------------------------------------------------------------------------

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
    for (final m in RegExp(r"[\p{L}\p{N}']+", unicode: true).allMatches(text.toLowerCase())) {
      var w = m[0]!.replaceAll(RegExp(r"'s$"), '').replaceAll("'", '');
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

  /// A model's summary as the map shows it: its first sentence, without "Summary:" or quotes, at most [briefMost]
  /// characters, cut at a word with an ellipsis. Null where nothing is left.
  static const briefMost = 90;
  static String? brief(String? said) {
    if (said == null) return null;
    var s = said.trim().split('\n').first.trim();
    s = s.replaceAll(RegExp(r'^(summary|tl;?dr)\s*:\s*', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r'''^["'“”‘’*_\s]+|["'“”‘’*_\s]+$'''), '').trim();
    final stop = RegExp(r'[.!?](\s|$)').firstMatch(s);
    if (stop != null && stop.start > 20) s = s.substring(0, stop.start + 1);
    if (s.isEmpty) return null;
    if (s.length > briefMost) {
      final cut = s.lastIndexOf(' ', briefMost - 1);
      s = '${s.substring(0, cut > 40 ? cut : briefMost - 1).trimRight()}…';
    }
    return s[0].toUpperCase() + s.substring(1);
  }

  /// Two names are one topic: the same words that say something, or one's words all among the other's ("Dog" and
  /// "Sam's dog", "Game" and "New game").
  static bool sameTopic(String a, String b) {
    final x = wordsOf(a), y = wordsOf(b);
    if (x.isEmpty || y.isEmpty) return a.trim().toLowerCase() == b.trim().toLowerCase();
    return x.containsAll(y) || y.containsAll(x);
  }

  // ---- From named pieces to stretches -------------------------------------------------------------------------------

  /// The stretches of [marks] (newest first), oldest first, from its [chunks] and the names [labelOf] has for them
  /// (null where none yet): pieces in a row of one topic as one stretch, a return to an earlier topic as that topic.
  /// Empty where there are fewer than two stretches: one stretch is the whole chat, and nothing to find one's way by.
  static List<RailTopic> topicsOf(List<RailMark> marks, List<TopicChunk> chunks, String? Function(TopicChunk) labelOf) {
    final groups = <String>[]; // each topic's name, as first given
    final bags = <Map<String, int>>[]; // and what its pieces said
    final runs = <({List<int> said, int group, String label})>[];
    var broken = true;
    for (final c in chunks) {
      final name = labelOf(c);
      if (name == null) {
        broken = true;
        continue;
      }
      // What the piece says, each word as often as it says it.
      final says = <String, int>{};
      for (final i in c.said) {
        for (final w in wordsOf(marks[i].text)) {
          says[w] = (says[w] ?? 0) + 1;
        }
      }
      var g = groups.indexWhere((x) => sameTopic(x, name));
      // A small model doesn't always name a topic the same way twice ("New game", then "Boss rush"): a piece that says
      // mostly what an earlier topic said is that topic.
      if (g < 0) g = _likest(says, bags);
      if (g < 0) {
        groups.add(name);
        bags.add({});
        g = groups.length - 1;
      }
      says.forEach((w, n) => bags[g][w] = (bags[g][w] ?? 0) + n);
      if (!broken && runs.isNotEmpty && runs.last.group == g) {
        runs.last.said.addAll(c.said);
      } else {
        runs.add((said: [...c.said], group: g, label: name));
      }
      broken = false;
    }
    if (runs.length < 2) return const [];
    // The cut between two stretches in a row moved to where the words change.
    for (var k = 0; k + 1 < runs.length; k++) {
      final a = runs[k], b = runs[k + 1];
      // (Not across a gap of pieces with no name: they are not next to each other.)
      if (_adjacent(chunks, a.said.last, b.said.first)) {
        final moved = refine([for (final i in a.said) marks[i].text], [for (final i in b.said) marks[i].text], names: (groups[a.group], groups[b.group]));
        if (moved != 0) {
          final all = [...a.said, ...b.said];
          final at = a.said.length + moved;
          runs[k] = (said: all.sublist(0, at), group: a.group, label: a.label);
          runs[k + 1] = (said: all.sublist(at), group: b.group, label: b.label);
        }
      }
    }
    final out = <RailTopic>[];
    for (var k = 0; k < runs.length; k++) {
      final r = runs[k];
      final oldest = r.said.first, newest = r.said.last;
      // Up to the next stretch's first message where they are next to each other, so the bands meet over what
      // happened between them (a join, a pin).
      final next = k + 1 < runs.length ? runs[k + 1] : null;
      final upTo = next != null && _adjacent(chunks, newest, next.said.first) ? next.said.first + 1 : newest;
      out.add(RailTopic(newest: upTo, oldest: oldest, label: r.label, group: r.group));
    }
    return out;
  }

  /// The topic a piece is about by its words, where its model named it anew: the piece's main word (said at least
  /// twice, more than any other) among the three a topic's pieces said most ([bags]); -1 where there is no such word
  /// or topic.
  static int _likest(Map<String, int> says, List<Map<String, int>> bags) {
    final ranked = says.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    if (ranked.isEmpty || ranked.first.value < 2 || (ranked.length > 1 && ranked[1].value == ranked.first.value)) return -1;
    final main = ranked.first.key;
    var best = -1, place = 3;
    for (var g = 0; g < bags.length; g++) {
      final top = bags[g].entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      final at = top.take(3).toList().indexWhere((x) => x.key == main);
      if (at >= 0 && at < place) {
        place = at;
        best = g;
      }
    }
    return best;
  }

  /// Whether the messages [older] and [newer] (places in the marks) are in pieces next to each other.
  static bool _adjacent(List<TopicChunk> chunks, int older, int newer) {
    for (var k = 0; k + 1 < chunks.length; k++) {
      if (chunks[k].said.last == older) return chunks[k + 1].said.first == newer;
    }
    return false;
  }

  /// How many messages the cut between stretch [a] and stretch [b] (each's words, oldest first, [a] the older) is moved
  /// to fall where the words change: under 0 into [a] (its last messages are [b]'s topic), over 0 into [b]. Looked
  /// for within [reachIn] messages either side, each side keeping two at least; each message goes with the side whose
  /// other words (and name) it shares more of; where it is no clearer, the cut stays.
  static int refine(List<String> a, List<String> b, {(String, String)? names, int reachIn = 6}) {
    final lo = math.max(2, a.length - reachIn) - a.length; // most into a (negative)
    final hi = math.min(b.length - 2, reachIn); // most into b
    if (lo >= 0 && hi <= 0) return 0;
    final all = [...a, ...b];
    final words = [for (final t in all) wordsOf(t)];
    final from = a.length + lo, to = a.length + hi; // the window [from, to)
    // How many messages from [s] to [e] say each word; its name counts as one more.
    Map<String, int> counts(int s, int e, String? name) {
      final out = <String, int>{};
      for (var i = s; i < e; i++) {
        for (final w in words[i]) {
          out[w] = (out[w] ?? 0) + 1;
        }
      }
      for (final w in name == null ? const <String>{} : wordsOf(name)) {
        out[w] = (out[w] ?? 0) + 1;
      }
      return out;
    }

    // The cut in the window where the messages before it lean most to [a] and those after to [b]; where none is
    // clearer, [now].
    int bestCut(int Function(int i) lean, int now) {
      int score(int c) {
        var n = 0;
        for (var i = from; i < to; i++) {
          n += i < c ? lean(i) : -lean(i);
        }
        return n;
      }

      var best = now, most = score(now);
      for (var c = from; c <= to; c++) {
        final s = score(c);
        if (s > most) {
          most = s;
          best = c;
        }
      }
      return best;
    }

    int leanBy(Map<String, int> inA, Map<String, int> inB, int i, {int ownA = 0, int ownB = 0}) {
      var n = 0;
      for (final w in words[i]) {
        if ((inA[w] ?? 0) - ownA > 0) n++;
        if ((inB[w] ?? 0) - ownB > 0) n--;
      }
      return n; // over 0: a's
    }

    // First by each side's words away from the cut, which a piece's wrong edge can't have reached; then again by each
    // side's words as the cut now has them, each message against the others, until it stays.
    final coreA = counts(0, from, names?.$1), coreB = counts(to, all.length, names?.$2);
    var cut = bestCut((i) => leanBy(coreA, coreB, i), a.length);
    for (var k = 0; k < 3; k++) {
      final inA = counts(0, cut, names?.$1), inB = counts(cut, all.length, names?.$2);
      final next = bestCut((i) => leanBy(inA, inB, i, ownA: i < cut ? 1 : 0, ownB: i < cut ? 0 : 1), cut);
      if (next == cut) break;
      cut = next;
    }
    return cut - a.length;
  }

  // ---- Asking the model, off the chat's way --------------------------------------------------------------------------

  /// Each chat's names, the chat last asked about last; a few dozen chats are kept.
  final LinkedHashMap<String, _Named> _chats = LinkedHashMap();
  static const _keptChats = 40;

  Timer? _soon;
  bool _working = false;

  _Named _of(String chat) {
    final had = _chats.remove(chat);
    final n = had ?? _Named();
    _chats[chat] = n;
    while (_chats.length > _keptChats) {
      _chats.remove(_chats.keys.first);
    }
    return n;
  }

  /// How many names [chat] has been given: the map draws its stretches again when this changes.
  int versionOf(String chat) => _chats[chat]?.version ?? 0;

  /// [chunk]'s name in [chat], if it has one: a closed piece's own, or the open piece's (or the closed piece it grew
  /// into, where it was named at its full size).
  String? labelOf(String chat, TopicChunk chunk) {
    final n = _chats[chat];
    if (n == null) return null;
    if (chunk.open) return n.open[chunk.key]?.label;
    if (n.closed.containsKey(chunk.key)) return n.closed[chunk.key];
    final o = n.open['open:${chunk.key.split('.').first}'];
    return o != null && o.size == chunk.size ? o.label : null;
  }

  /// The stretches of [chat] as [marks] (newest first) has it, from the names it has; empty where it is off or there
  /// are fewer than two.
  List<RailTopic> topicsFor(String chat, List<RailMark> marks) {
    if (!on || chat.isEmpty || !_chats.containsKey(chat)) return const [];
    return topicsOf(marks, chunksOf(marks), (c) => labelOf(chat, c));
  }

  /// Names [chat]'s pieces that have none yet, a moment from now, one at a time: called whenever its messages change.
  void ask(String chat, List<RailMark> marks) {
    if (!on || chat.isEmpty) return;
    final chunks = chunksOf(marks);
    final n = _of(chat);
    n.chunks = chunks;
    n.waiting = [
      for (final c in chunks)
        if (_due(n, c)) c,
    ];
    if (n.waiting.isEmpty) return;
    _soon?.cancel();
    _soon = Timer(settle, () => unawaited(_work()));
  }

  bool _due(_Named n, TopicChunk c) {
    if (c.size < fewest) return false;
    if (c.open) {
      final had = n.open[c.key];
      return had == null || c.size >= had.size + grownBy;
    }
    if (n.closed.containsKey(c.key)) return false;
    final o = n.open['open:${c.key.split('.').first}'];
    return o == null || o.size != c.size;
  }

  Future<void> _work() async {
    if (_working) return;
    _working = true;
    try {
      while (on) {
        // The chat asked about last first.
        final entry = _chats.entries.toList().reversed.where((e) => e.value.waiting.isNotEmpty).firstOrNull;
        if (entry == null) break;
        final n = entry.value;
        final c = n.waiting.removeAt(0);
        if (!_due(n, c)) continue;
        // Summed up in a line as TL;DR sums up a conversation (LocalAi.summarize; Matt, 2026-12-14: "the chat map
        // summaries are very cursed and not accurate ... instead make small summaries of the blocks like we do on the
        // tl;dr page"): a model asked for a name in one to three words guessed ("DM test", "Sun position").
        final name = brief(await LocalAi.instance.summarize(c.lines));
        if (c.open) {
          n.open[c.key] = (label: name, size: c.size);
        } else {
          n.closed[c.key] = name;
        }
        n.version++;
        notifyListeners();
      }
    } finally {
      _working = false;
    }
  }

  /// Forgets every chat's names, for tests.
  @visibleForTesting
  void debugReset() {
    _soon?.cancel();
    _model = 'unknown';
    _looking = false;
    _chats.clear();
    _working = false;
  }
}

class _Named {
  final Map<String, String?> closed = {};
  final Map<String, ({String? label, int size})> open = {};
  List<TopicChunk> chunks = const [];
  List<TopicChunk> waiting = [];
  int version = 0;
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
