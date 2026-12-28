// The dashboard opens no chats. Give the core only the messages of this reading, and keep their original
// navigation targets and pictures here, including when a provider has no message IDs.
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' as core;

import 'tldr.dart';
import 'tldr_layout.dart';

typedef DashboardMessage = ({TldrCard card, TldrEvent event});
typedef DashboardTopic = ({String name, int count, List<DashboardMessage> messages});

/// A filtered list can contain part of a card, and a card can cover several spaces. Preserve its original
/// reply and mention references. The plots never need attachment contents.
core.RecapItem recapItem(DashboardMessage item) {
  final (:card, :event) = item;
  final line = event.line;
  return (
    key: card.key, source: card.sourceId, network: card.networkId, kind: card.kind.name,
    title: card.title, last: card.last.microsecondsSinceEpoch,
    mentioned: card.mentioned, hasMention: card.mention != null,
    named: card.mention == line, lastReply: card.replyLines.lastOrNull == line,
    event: (
      id: event.id, at: line.at.microsecondsSinceEpoch, who: line.who, mine: line.mine, text: line.text,
      tagged: event.tagged, bare: false, files: const <core.RecapFile>[],
      reply: event.replyTo, thread: event.thread, room: event.space?.room, space: event.space?.name ?? '',
    ),
  );
}

List<core.RecapItem> recapItems(Iterable<DashboardMessage> items) => [for (final m in items) recapItem(m)];

typedef _Selection = ({int? since, int? until, List<DashboardMessage> items});

/// The reader replaces its list on refresh. Keep one copy of the device's events for that reading, even for
/// old cards that synthesize events from lines. Each plot receives the very same list while its window holds.
class _Timeline {
  _Timeline(List<TldrCard> cards)
      : all = [for (final c in cards) for (final e in c.messages) (card: c, event: e)];

  final List<DashboardMessage> all;
  late final rows = recapItems(all);
  final kept = <TldrOptions, _Selection>{};
}

class DashboardFilter {
  DashboardFilter(this.options, this._now);

  final TldrOptions options;
  final DateTime _now;
  int get _time => _now.microsecondsSinceEpoch;
  late final core.RecapTileOptions _tile = (
    title: options.title, hours: options.hours, density: options.density.name, tone: options.tone.name,
    sources: options.sources.toList(), networks: options.networks.toList(),
    people: options.people, keywords: options.keywords, exclude: options.exclude, media: options.media,
  );
  late final _window = core.recapInsightWindow(_tile, _time);
  late final DateTime? since = switch (_window.since) {
    final at? => DateTime.fromMicrosecondsSinceEpoch(at, isUtc: _now.isUtc),
    null => null,
  };

  static List<String> terms(String raw) => core.recapInsightTerms(raw);

  /// A plain window has no constraints at all. Keep the day's list intact
  /// instead of asking the core to accept every single card in every panel.
  List<TldrCard> cards(List<TldrCard> day) {
    if (_window.plain) return day;
    final indexes = core.windowIndexes([for (final card in day) accepts(card)]);
    return [for (final i in indexes) day[i]];
  }

  final _accepted = Map<TldrCard, bool>.identity();
  bool accepts(TldrCard c) => _accepted[c] ??= core.recapInsightAccepts(
    tile: _tile, now: _time, source: c.sourceId, network: c.networkId, last: c.last.microsecondsSinceEpoch,
  );

  bool matches(TldrEvent event, TldrCard c) =>
      core.recapInsightMatches(tile: _tile, now: _time, row: recapItem((card: c, event: event)));

  static final _timelines = Expando<_Timeline>();

  /// Only indices from this exact list are used. The core sets the last valid instant for each selection.
  List<DashboardMessage> timeline(List<TldrCard> cards) {
    final day = _timelines[cards] ??= _Timeline(cards);
    final key = _window.plain ? const TldrOptions() : options;
    final had = day.kept[key];
    if (had != null && core.recapInsightReuse(since: _window.since, previous: had.since, until: had.until)) {
      return had.items;
    }
    final selected = core.recapTimeline(tile: _tile, now: _time, rows: day.rows);
    final items = [for (final i in selected.rows) day.all[i]];
    day.kept[key] = (since: _window.since, until: selected.until, items: items);
    return items;
  }
}

List<DashboardMessage> needsReply(List<DashboardMessage> messages) =>
    [for (final i in core.recapUnanswered(recapItems(messages))) messages[i]];

/// Counts topic scans here and in topic tides for test/tldr/perf_audit6_tldr2_test.dart.
@visibleForTesting
int debugTopics = 0;

void noteTopicScan() {
  assert(++debugTopics > 0);
}

List<DashboardTopic> dashboardTopics(List<DashboardMessage> messages, {int? limit = 20}) {
  noteTopicScan();
  return [
    for (final group in core.recapInsightTopics(recapItems(messages), limit))
      (name: group.name, count: group.rows.length, messages: [for (final i in group.rows) messages[i]]),
  ];
}

List<int> activityBuckets(List<DashboardMessage> items, DateTime now, int hours) =>
    core.recapInsightBuckets(rows: recapItems(items), now: now.microsecondsSinceEpoch, hours: hours);

List<int> actionIndices(String? response, List<DashboardMessage> items) =>
    core.recapInsightActions(response, [for (final m in items) m.event.line.text]);
