/// The input is the dashboard's filtered, newest-first timeline. Only the
/// original events carry navigation targets, attachments and local handles.
library;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' as core;

import '../voice/scribe.dart' show SaidLine;
import 'tldr.dart';
import 'tldr_insights.dart';

String visualRoom(DashboardMessage m) => m.event.space?.room ?? m.card.key;
String visualSource(DashboardMessage m) => m.event.space?.room ?? m.card.sourceId;
String visualTitle(DashboardMessage m) => m.event.space?.name ?? m.card.title;
bool isPing(DashboardMessage m) => core.recapPing(recapItem(m));

List<DashboardMessage> _messages(List<DashboardMessage> items, List<int> rows) => [for (final i in rows) items[i]];

typedef MentionRun = ({List<DashboardMessage> chat, int index});

/// Mentions from one room share their chat, even when the caller reorders the runs.
List<MentionRun> mentionRuns(List<DashboardMessage> items) {
  final mentions = core.recapMentions(recapItems(items));
  final chats = [for (final rows in mentions.chats) _messages(items, rows)];
  return [for (final run in mentions.runs) (chat: chats[run.chat], index: run.position)];
}

List<DashboardMessage> aroundMentions(Iterable<MentionRun> runs, int radius) {
  final chats = Map<List<DashboardMessage>, int>.identity();
  final positions = [for (final r in runs) (chat: chats.putIfAbsent(r.chat, () => chats.length), position: r.index)];
  final rows = core.recapAround(
    chats: [for (final chat in chats.keys) recapItems(chat)],
    runs: positions,
    radius: radius,
  );
  return _messages([for (final chat in chats.keys) ...chat], rows);
}

typedef MessageGroup = ({String name, List<DashboardMessage> items});

List<MessageGroup> _groups(List<DashboardMessage> items, List<core.RecapInsightTopic> groups) =>
    [for (final g in groups) (name: g.name, items: _messages(items, g.rows))];

List<MessageGroup> linkedRuns(List<DashboardMessage> items, String? Function(TldrCard) person, String Function(TldrCard) network) {
  final contacts = <TldrCard, core.RecapContact?>{};
  core.RecapContact? contact(TldrCard card) {
    // The address book callbacks require a direct conversation with a known address.
    final id = card.kind == TldrKind.dm ? person(card) : null;
    return id == null ? null : (person: id, network: network(card));
  }
  return _groups(items, core.recapAcross(recapItems(items), [
    for (final m in items) contacts.putIfAbsent(m.card, () => contact(m.card)),
  ]));
}

@visibleForTesting
int debugLinks = 0;

List<MessageGroup> repeatedLinks(List<DashboardMessage> items) {
  assert(++debugLinks > 0);
  return _groups(items, core.recapLinks(recapItems(items)));
}

typedef ReplyTree = ({DashboardMessage root, List<List<DashboardMessage>> branches});

List<ReplyTree> replyTrees(List<DashboardMessage> items) => [
  for (final tree in core.recapTrees(recapItems(items)))
    (root: items[tree.root], branches: [for (final rows in tree.branches) _messages(items, rows)]),
];

typedef Tide = ({String name, List<List<DashboardMessage>> buckets});

List<Tide> topicTides(List<DashboardMessage> items, DateTime now, int hours) {
  noteTopicScan();
  final tides = core.recapTides(rows: recapItems(items), now: now.microsecondsSinceEpoch, hours: hours);
  return [for (final t in tides) (name: t.name, buckets: [for (final rows in t.buckets) _messages(items, rows)])];
}

SaidLine? speakingAt(Iterable<SaidLine> lines, Duration at) {
  final saved = lines is List<SaidLine> ? lines : lines.toList();
  final index = core.recapSpeaker([
    for (final l in saved) (start: l.start.inMicroseconds, end: l.end.inMicroseconds),
  ], at.inMicroseconds);
  return index == null ? null : saved[index];
}
