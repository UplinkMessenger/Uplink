// What a dashboard widget shows of the day: its filter, the questions still waiting for a reply, topics and activity.
// Works on the messages lib/tldr/tldr.dart has already read, and opens no chat of its own.
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'tldr.dart';
import 'tldr_layout.dart';

typedef DashboardMessage = ({TldrCard card, TldrEvent event});
typedef DashboardTopic = ({String name, int count, List<DashboardMessage> messages});

/// A widget can narrow the day's allowed sources, never expand them.
class DashboardFilter {
  DashboardFilter(this.options, DateTime now)
    : since = options.hours > 0 ? now.subtract(Duration(hours: options.hours)) : null,
      _people = terms(options.people),
      _keywords = terms(options.keywords),
      _exclude = terms(options.exclude);

  final TldrOptions options;
  final DateTime? since;
  final List<String> _people, _keywords, _exclude;

  static List<String> terms(String raw) =>
      raw.toLowerCase().split(RegExp(r'[,،、，]')).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

  bool accepts(TldrCard c) =>
      (options.sources.isEmpty || options.sources.contains(c.sourceId)) &&
      (options.networks.isEmpty || options.networks.contains(c.networkId)) &&
      (since == null || !c.last.isBefore(since!));

  bool matches(TldrEvent event, TldrCard c) {
    final line = event.line;
    if (since != null && line.at.isBefore(since!)) return false;
    if (_people.isEmpty && _keywords.isEmpty && _exclude.isEmpty) return true;
    final who = line.who.toLowerCase();
    final body = line.text.toLowerCase();
    final full = '$who $body ${c.title.toLowerCase()} ${event.space?.name.toLowerCase() ?? ''}';
    return (_people.isEmpty || _people.any(who.contains)) &&
        (_keywords.isEmpty || _keywords.any(body.contains)) &&
        !_exclude.any(full.contains);
  }

  // The reader replaces its list on refresh. All widgets on that dashboard
  // share one timeline instead of re-sorting messages on each keystroke.
  static final _timelines = Expando<List<DashboardMessage>>();

  // What each widget's options left of it. A window of hours moves with the clock, so what was made for one stands
  // until the window has gone past the first message or card in it (until).
  static final _filtered = Expando<Map<TldrOptions, ({DateTime? since, DateTime? until, List<DashboardMessage> items})>>();

  /// The messages of [cards] this lets through, the newest first. The list is shared: no one changes it.
  List<DashboardMessage> timeline(List<TldrCard> cards) {
    final all = _timelines[cards] ??= _ordered(cards);
    if (since == null && options.sources.isEmpty && options.networks.isEmpty && _people.isEmpty && _keywords.isEmpty && _exclude.isEmpty) {
      return all;
    }
    final kept = _filtered[cards] ??= {}, had = kept[options], from = since;
    if (had != null && (from == null || !from.isBefore(had.since!) && (had.until == null || !had.until!.isBefore(from)))) return had.items;
    final accepted = Map<TldrCard, bool>.identity();
    final items = [
      for (final m in all)
        if ((accepted[m.card] ??= accepts(m.card)) && matches(m.event, m.card)) m,
    ];
    DateTime? until;
    if (from != null) {
      for (final m in items) {
        for (final at in [m.event.line.at, m.card.last]) {
          if (until == null || at.isBefore(until)) until = at;
        }
      }
    }
    kept[options] = (since: from, until: until, items: items);
    return items;
  }

  List<DashboardMessage> messages(Iterable<TldrCard> cards) => timeline(cards.toList());

  static List<DashboardMessage> _ordered(Iterable<TldrCard> cards) => [
    for (final c in cards)
      for (final e in c.messages) (card: c, event: e),
  ]..sort((a, b) => b.event.line.at.compareTo(a.event.line.at));
}

/// A reply in one circle space cannot resolve a question from another.
List<DashboardMessage> needsReply(List<DashboardMessage> messages) {
  final answered = <String>{};
  final results = <DashboardMessage>[];
  for (final item in messages) {
    final (:card, :event) = item;
    final room = event.space?.room ?? card.key;
    if (answered.contains(room)) continue;
    if (event.line.mine) {
      answered.add(room);
      continue;
    }
    final direct = card.kind == TldrKind.dm;
    final ping =
        event.tagged || card.mention == event.line || card.mentioned && card.mention == null && event.line == card.replyLines.lastOrNull;
    if (ping || direct && RegExp(r'[?？؟]').hasMatch(event.line.text)) {
      results.add(item);
      answered.add(room);
    }
  }
  return results;
}

final _links = RegExp(r'https?://\S+');
final _word = RegExp(r'#[\p{L}\p{N}_-]+|[\p{L}][\p{L}\p{N}_-]{3,}', unicode: true);
const _stop = {
  'have',
  'your',
  'that',
  'this',
  'there',
  'will',
  'would',
  'with',
  'from',
  'could',
  'should',
  'just',
  'what',
  'when',
  'where',
  'which',
  'they',
  'then',
  'than',
  'into',
  'about',
  'them',
  'https',
  'http',
  'some',
  'been',
  'please',
  'also',
  'today',
  'here',
  'like',
  'going',
  'does',
  'were',
  'know',
  'thanks',
  'need',
  'want',
};

/// How many times messages were gone through for their topics, for a test to count (test/tldr/perf_audit6_tldr2_test.dart).
@visibleForTesting
int debugTopics = 0;

List<DashboardTopic> dashboardTopics(List<DashboardMessage> messages, {int? limit = 20}) {
  assert(++debugTopics > 0);
  final groups = <String, List<DashboardMessage>>{};
  for (final item in messages) {
    final seen = <String>{};
    final text = item.event.line.text.replaceAll(_links, '');
    for (final match in _word.allMatches(text)) {
      final word = match[0]!.toLowerCase();
      if (!_stop.contains(word) && seen.add(word)) (groups[word] ??= []).add(item);
    }
  }
  final topics = [
    for (final e in groups.entries)
      if (e.value.length > 1 || e.key.startsWith('#')) (name: e.key, count: e.value.length, messages: e.value),
  ];
  topics.sort((a, b) {
    final count = b.count.compareTo(a.count);
    if (count != 0) return count;
    if (a.name.startsWith('#') != b.name.startsWith('#')) return a.name.startsWith('#') ? -1 : 1;
    return a.name.compareTo(b.name);
  });
  return limit == null ? topics : topics.take(limit).toList();
}

List<int> activityBuckets(List<DashboardMessage> items, DateTime now, int hours) {
  final count = hours == 1 ? 12 : hours;
  final buckets = List.filled(count, 0);
  final step = Duration(hours: hours).inMilliseconds ~/ count;
  for (final m in items) {
    final ago = now.difference(m.event.line.at).inMilliseconds;
    if (ago >= 0 && ago < count * step) buckets[count - 1 - ago ~/ step]++;
  }
  return buckets;
}

/// Only display original messages. A model can select a line but cannot
/// substitute text, add a new task or choose a navigation destination.
List<int> actionIndices(String? response, List<DashboardMessage> items) {
  final raw = response?.trim() ?? '';
  if (raw.toUpperCase() == 'NONE') return [];
  if (RegExp(r'^\d+(?:\s*,\s*\d+)*$').hasMatch(raw)) {
    return raw.split(',').map((s) => (int.tryParse(s.trim()) ?? 0) - 1).where((i) => i >= 0 && i < items.length).toSet().toList()..sort();
  }
  final commitment = RegExp(
    r"\b(decided|agreed|approved|confirmed|assigned|action item|to-do|todo|deadline|we will|i will)\b|\b(i|we)['’]ll\b",
    caseSensitive: false,
  );
  return [
    for (final (i, item) in items.indexed)
      if (commitment.hasMatch(item.event.line.text) && !RegExp(r'[?？؟]').hasMatch(item.event.line.text)) i,
  ];
}
