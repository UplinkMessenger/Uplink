/// The input is the dashboard's filtered, newest-first timeline. Do not
/// expand it by opening chats, resolving URLs or guessing who a sender is.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../voice/scribe.dart' show SaidLine;
import 'tldr.dart';
import 'tldr_insights.dart';

String visualRoom(DashboardMessage m) => m.event.space?.room ?? m.card.key;
String visualSource(DashboardMessage m) => m.event.space?.room ?? m.card.sourceId;
String visualTitle(DashboardMessage m) => m.event.space?.name ?? m.card.title;
bool isPing(DashboardMessage m) => !m.event.line.mine && (m.event.tagged || m.card.mention == m.event.line);

typedef MentionRun = ({List<DashboardMessage> chat, int index});

/// A card can cover several spaces. Context must stop at the space boundary.
/// The index in a newest-first list is also the depth of a buried mention.
List<MentionRun> mentionRuns(List<DashboardMessage> items) {
  final rooms = <String, List<DashboardMessage>>{};
  final result = <MentionRun>[];
  for (final m in items) {
    final chat = rooms.putIfAbsent(visualRoom(m), () => []);
    if (isPing(m)) result.add((chat: chat, index: chat.length));
    chat.add(m);
  }
  return result;
}

List<DashboardMessage> aroundMentions(Iterable<MentionRun> runs, int radius) {
  final seen = <DashboardMessage>{};
  for (final r in runs) {
    seen.addAll(r.chat.getRange(math.max(0, r.index - radius), math.min(r.chat.length, r.index + radius + 1)));
  }
  return seen.toList()..sort((a, b) => b.event.line.at.compareTo(a.event.line.at));
}

typedef MessageGroup = ({String name, List<DashboardMessage> items});

List<MessageGroup> linkedRuns(List<DashboardMessage> items, String? Function(TldrCard) person, String Function(TldrCard) network) {
  final runs = <String, List<DashboardMessage>>{};
  final ids = <TldrCard, String?>{};
  for (final m in items) {
    if (m.card.kind != TldrKind.dm) continue;
    final id = ids.putIfAbsent(m.card, () => person(m.card));
    if (id != null) (runs[id] ??= []).add(m);
  }
  return [
    for (final run in runs.values)
      if (run.map((m) => network(m.card)).toSet().length > 1) (name: run.first.card.title, items: run),
  ];
}

// Match the entire URL, including case, query and fragment. Drop only
// unmatched closing delimiters and sentence punctuation from plain text.
final _http = RegExp(r'''https?://[^\s<>"\x00-\x1f]+''', caseSensitive: false);
final _end = RegExp(r'[.,;!]+$');

/// How many times messages were gone through for their links, for a test to count (test/tldr/perf_audit6_tldr2_test.dart).
@visibleForTesting
int debugLinks = 0;

List<MessageGroup> repeatedLinks(List<DashboardMessage> items) {
  assert(++debugLinks > 0);
  final groups = <String, List<DashboardMessage>>{};
  for (final m in items) {
    final seen = <String>{};
    for (final match in _http.allMatches(m.event.line.text)) {
      var url = match[0]!.replaceFirst(_end, '');
      if (url.endsWith(')') && ')'.allMatches(url).length > '('.allMatches(url).length) url = url.substring(0, url.length - 1);
      final uri = Uri.tryParse(url);
      if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty || !seen.add(url)) continue;
      (groups[url] ??= []).add(m);
    }
  }
  return [
    for (final e in groups.entries)
      if (e.value.any((m) => visualSource(m) != visualSource(e.value.first))) (name: e.key, items: e.value),
  ];
}

typedef ReplyTree = ({DashboardMessage root, List<List<DashboardMessage>> branches});

/// A quoted parent wins over the thread root. The parent must be visible
/// in the same source and no newer than its child. Traverse iteratively so
/// a long chain or cyclic provider data cannot overflow the stack.
List<ReplyTree> replyTrees(List<DashboardMessage> items) {
  final byId = <(String, String), DashboardMessage>{
    for (final m in items)
      if (m.event.id case final id? when id.isNotEmpty) (visualSource(m), id): m,
  };
  final children = <DashboardMessage, List<DashboardMessage>>{};
  final attached = <DashboardMessage>{};
  for (final child in items) {
    for (final id in [child.event.replyTo, child.event.thread]) {
      if (id == null) continue;
      final parent = byId[(visualSource(child), id)];
      if (parent == null || parent == child || parent.event.line.at.isAfter(child.event.line.at)) continue;
      (children[parent] ??= []).add(child);
      attached.add(child);
      break;
    }
  }
  final trees = <ReplyTree>[];
  for (final root in children.keys.where((m) => !attached.contains(m))) {
    final branches = <List<DashboardMessage>>[];
    for (final child in children[root]!) {
      final stack = [child], run = <DashboardMessage>[];
      while (stack.isNotEmpty) {
        final current = stack.removeLast();
        run.add(current);
        stack.addAll(children[current] ?? const []);
      }
      run.sort((a, b) => b.event.line.at.compareTo(a.event.line.at));
      branches.add(run);
    }
    branches.sort((a, b) => _priority(a, b));
    trees.add((root: root, branches: branches));
  }
  trees.sort((a, b) => _priority(a.branches.first, b.branches.first));
  return trees;
}

int _priority(List<DashboardMessage> a, List<DashboardMessage> b) {
  final aPing = a.any(isPing), bPing = b.any(isPing);
  if (aPing != bPing) return aPing ? -1 : 1;
  return b.first.event.line.at.compareTo(a.first.event.line.at);
}

typedef Tide = ({String name, List<List<DashboardMessage>> buckets});
List<Tide> topicTides(List<DashboardMessage> items, DateTime now, int hours) {
  final span = Duration(hours: hours);
  final start = now.subtract(span);
  final recent = items.where((m) => m.event.line.at.isAfter(start) && !m.event.line.at.isAfter(now)).toList();
  final tides = <Tide>[];
  for (final topic in dashboardTopics(recent, limit: null)) {
    if (!topic.messages.any((m) => visualSource(m) != visualSource(topic.messages.first))) continue;
    final buckets = List.generate(24, (_) => <DashboardMessage>[]);
    for (final m in topic.messages) {
      final offset = now.difference(m.event.line.at).inMicroseconds;
      buckets[23 - offset * 24 ~/ span.inMicroseconds].add(m);
    }
    tides.add((name: topic.name, buckets: buckets));
    if (tides.length == 20) break;
  }
  return tides;
}

/// A silent interval must not be attributed to the previous speaker.
SaidLine? speakingAt(Iterable<SaidLine> lines, Duration at) => lines.where((line) => line.start <= at && at < line.end).firstOrNull;
