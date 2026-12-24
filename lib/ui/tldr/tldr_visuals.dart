// The dashboard widgets drawn as pictures: handoffs between apps, buried mentions, repeated links, topic tides.
// Part of lib/ui/tldr/tldr_dashboard.dart. What they draw is worked out in lib/tldr/visual_insights.dart.
part of 'tldr_dashboard.dart';

String _hhmm(DateTime at) => '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
Iterable<List<T>> _chunks<T>(List<T> list, int n) sync* {
  for (var i = 0; i < list.length; i += n) {
    yield list.sublist(i, math.min(i + n, list.length));
  }
}

_Mark _messageMark(BuildContext context, Rect rect, DashboardMessage m, String title) =>
    _Mark(rect, title, _line(m.event.line), () => _openEvent(context, m));

String? _address(TldrCard card) => switch (card.opens) {
  InboxChat c when !c.group => ChatLinks.chat(c.network, c.id),
  Conversation c when !c.group && c.people.length == 1 => ChatLinks.text(c.people.single.address),
  _ => null,
};

Widget _handoffs(BuildContext context, List<DashboardMessage> items) =>
    _Pictures([
      items,
      // Who is linked to whom, and what a chat's place is called, are looked up beside the messages.
      for (final card in {for (final m in items) if (m.card.kind == TldrKind.dm) m.card})
        if (_address(card) case final a?) (ChatLinks.instance.personOf(a), MergedChats.placeName(a)),
    ], (context) => _handoffsPages(context, items), 'Link DMs from different apps with Same person as to see handoffs.'.t);

List<_PlotPage> _handoffsPages(BuildContext context, List<DashboardMessage> items) {
  final runs = linkedRuns(items, (card) {
    final a = _address(card);
    return a == null ? null : ChatLinks.instance.personOf(a);
  }, (card) => MergedChats.viaOf(_address(card)!));
  final pages = <_PlotPage>[];
  for (final run in runs) {
    // Collapse consecutive messages on one network into a stop. Keep
    // the last line of each exchange and overlap adjacent pages by one.
    final stops = <DashboardMessage>[];
    for (final m in run.items) {
      if (stops.isEmpty || MergedChats.viaOf(_address(m.card)!) != MergedChats.viaOf(_address(stops.last.card)!)) stops.add(m);
    }
    for (var i = 0; i < stops.length - 1; i += 4) {
      final visible = stops.skip(i).take(5).toList().reversed.toList();
      final labels = visible.map((m) => MergedChats.placeName(_address(m.card)!)).toList();
      final lanes = labels.toSet().toList();
      final n = visible.length;
      final marks = [
        for (final (j, m) in visible.indexed)
          _messageMark(context, _column(j, n, left: .25), m, '${labels[j]} · ${messageWhen(m.event.line.at)}'),
      ];
      pages.add(
        _PlotPage(run.name, marks, (g, selected) {
          double y(int i) => .08 + .73 * (i + .5) / lanes.length;
          double level(int i) => y(lanes.indexOf(labels[i]));
          double x(int i) => marks[i].area.center.dx;
          for (final (i, lane) in lanes.indexed) {
            g.text(lane, .118, y(i), .23, g.color(i), bold: true);
            g.line(.25, y(i), .99, y(i), g.rule);
          }
          for (var i = 1; i < n; i++) {
            g.curve(x(i - 1), level(i - 1), x(i), level(i), g.accent, 2.6);
          }
          for (var i = 0; i < n; i++) {
            final color = g.color(lanes.indexOf(labels[i]));
            if (selected == i) {
              g.focus(x(i), level(i), color);
            } else {
              g.dot(x(i), level(i), 4.5, color);
            }
            g.text(_hhmm(visible[i].event.line.at), x(i), .91, .74 / n, selected == i ? color : g.muted, bold: selected == i);
          }
        }, initial: n - 1),
      );
    }
  }
  return pages;
}

Widget _buriedMentions(BuildContext context, List<DashboardMessage> items) =>
    _Pictures([items], (context) => _buriedMentionsPages(context, items), 'No mentions'.t);

List<_PlotPage> _buriedMentionsPages(BuildContext context, List<DashboardMessage> items) {
  final runs = mentionRuns(items)..sort((a, b) => b.index.compareTo(a.index));
  final deepest = math.max(1, runs.firstOrNull?.index ?? 0);
  final pages = <_PlotPage>[];
  for (final group in _chunks(runs, 5)) {
    final n = group.length;
    final marks = <_Mark>[];
    for (final (i, r) in group.indexed) {
      final m = r.chat[r.index];
      marks.add(_messageMark(context, _column(i, n), m, '${_messages(r.index)} · ${visualTitle(m)} · ${messageWhen(m.event.line.at)}'));
    }
    pages.add(
      _PlotPage('Messages after each mention'.t, marks, (g, s) {
        g.line(0, .2, 1, .2, g.rule);
        for (final (i, r) in group.indexed) {
          final c = i == s ? g.accent : g.muted;
          final x = marks[i].area.center.dx, y = .2 + .55 * r.index / deepest;
          g.text(visualTitle(r.chat[r.index]), x, .09, .93 / n, c, bold: i == s);
          g.dot(x, .2, 2, c);
          final ticks = math.min(r.index, math.max(1, (g.h * (y - .2) / 3).floor()));
          for (var j = 1; j <= ticks; j++) {
            final dy = .2 + (y - .2) * j / ticks;
            g.line(x - .032, dy, x + .032, dy, c.withValues(alpha: .74), 1.8);
          }
          g.text('@ ${r.index}', x, y + .13, .99 / n, c, bold: true, font: 12);
        }
      }),
    );
  }
  return pages;
}

Widget _linkEchoes(BuildContext context, List<DashboardMessage> items) =>
    _Pictures([items], (context) => _linkEchoesPages(context, items), 'No links shared across chats'.t);

List<_PlotPage> _linkEchoesPages(BuildContext context, List<DashboardMessage> items) {
  final pages = <_PlotPage>[];
  for (final group in repeatedLinks(items)) {
    final bySource = <String, DashboardMessage>{for (final m in group.items) visualSource(m): m};
    final rooms = bySource.values.toList()..sort((a, b) => a.event.line.at.compareTo(b.event.line.at));
    for (final list in _chunks(rooms, 5)) {
      const targets = [
        Rect.fromLTWH(0, 0, .34, .45),
        Rect.fromLTWH(.66, 0, .34, .45),
        Rect.fromLTWH(.66, .55, .34, .45),
        Rect.fromLTWH(0, .55, .34, .45),
        Rect.fromLTWH(.34, .65, .32, .35),
      ];
      final marks = [
        for (final (i, m) in list.indexed) _messageMark(context, targets[i], m, '${visualTitle(m)} · ${m.card.where ?? 'Uplink'}'),
      ];
      pages.add(
        _PlotPage(group.name, marks, (g, s) {
          final c = g.accent;
          final r = math.min(g.h * .155, g.w * .12);
          g.dot(.5, .44, r * 1.5, c.withValues(alpha: .08));
          for (final (i, m) in list.indexed) {
            final area = targets[i];
            final p = area.center;
            g.curve(.5, .44, p.dx, p.dy, i == s ? c : g.rule, i == s ? 2.5 : 1.6);
            g.rect(Rect.fromCenter(center: p, width: area.width * .94, height: area.height * .95), g.t.color('app-paper-3'));
            if (i == s) g.rect(Rect.fromCenter(center: p, width: area.width * .94, height: area.height * .95), c.withValues(alpha: .15));
            g.text(visualTitle(m), p.dx, p.dy - (g.h > 115 ? .06 : 0), area.width * .85, i == s ? c : g.ink, bold: true);
            if (g.h > 115) {
              final network = m.card.where;
              final time = _hhmm(m.event.line.at);
              g.text(network == null ? time : '$network · $time', p.dx, p.dy + .06, .29, g.muted);
            }
            if (i == s) g.dot(p.dx - area.width * .42, p.dy - area.height * .39, 3, c);
          }
          g.dot(.5, .44, r, g.t.color('app-paper-2'));
          g.dot(.5, .44, r, c.withValues(alpha: .22));
          g.text('${rooms.length}', .5, .44, .22, c, bold: true, font: 14);
        }),
      );
    }
  }
  return pages;
}

Widget _seatingChart(BuildContext context, List<_LiveRoom> rooms, void Function(BuildContext, _LiveRoom) join) =>
    _Pictures(_drawnOf(rooms), (context) => _seatingChartPages(context, rooms, join), 'No active rooms'.t);

List<_PlotPage> _seatingChartPages(BuildContext context, List<_LiveRoom> rooms, void Function(BuildContext, _LiveRoom) join) {
  final pages = <_PlotPage>[];
  for (final list in _chunks(rooms, 3)) {
    final n = list.length;
    final marks = [
      for (final (i, r) in list.indexed)
        _Mark(
          _column(i, n),
          '${r.title} · ${r.people.length}${r.streaming ? ' · ${'Screen sharing'.t}' : ''}',
          r.people.join(', '),
          () => join(context, r),
          label: 'Join'.t,
        ),
    ];
    pages.add(
      _PlotPage('In voice'.t, marks, (g, s) {
        for (final (i, room) in list.indexed) {
          final x = marks[i].area.center.dx;
          final radius = math.min(48.0, math.min(g.w / n * .34, g.h * .285));
          final c = i == s ? g.accent : g.muted;
          g.dot(x, .425, radius, c.withValues(alpha: i == s ? .14 : .07));
          final count = room.people.length;
          final cap = math.max(2, (radius * 2 * math.pi / 24).floor());
          final seats = math.min(cap, count);
          for (var j = 0; j < seats; j++) {
            final angle = 2 * math.pi * j / seats;
            final a = x + math.sin(angle) * radius / g.w, b = .425 - math.cos(angle) * radius / g.h;
            final person = room.people[j].trim().characters;
            final initial = person.isEmpty ? '?' : person.first.toUpperCase();
            final label = j == seats - 1 && count > seats ? '+${count - seats + 1}' : initial;
            g.dot(a, b, 11, g.t.color('app-paper-2'));
            g.dot(a, b, 10, g.color(j).withValues(alpha: .18));
            g.text(label, a, b, 21 / g.w, g.color(j), bold: true);
          }
          if (room.streaming) {
            g.rect(Rect.fromCenter(center: Offset(x, .42), width: 18 / g.w, height: 12 / g.h), c, 2);
            g.rect(Rect.fromCenter(center: Offset(x, .42), width: 14 / g.w, height: 8 / g.h), g.t.color('app-paper-2'), 1);
            g.line(x - 4 / g.w, .42 + 9 / g.h, x + 4 / g.w, .42 + 9 / g.h, c, 2);
          } else {
            g.text('$count', x, .425, .8 / n, c, bold: true, font: 14);
          }
          g.text(room.title, x, .91, .94 / n, c, bold: i == s);
        }
      }, initial: math.max(0, list.indexWhere((r) => r.streaming))),
    );
  }
  return pages;
}

Widget _replyBranches(BuildContext context, List<DashboardMessage> items) =>
    _Pictures([items], (context) => _replyBranchesPages(context, items), 'No linked replies in these chats'.t);

List<_PlotPage> _replyBranchesPages(BuildContext context, List<DashboardMessage> items) {
  final o = _WidgetStyle.of(context).options;
  final pages = <_PlotPage>[];
  for (final tree in replyTrees(items)) {
    final title = visualTitle(tree.root);
    for (final group in _chunks(tree.branches, 3)) {
      final marks = <_Mark>[];
      for (final (i, run) in group.indexed) {
        final first = run.where(isPing).firstOrNull ?? run.first;
        marks.add(
          _Mark(
            _row(i, group.length),
            '$title · ${_messages(run.length)}',
            _line(first.event.line),
            () => _showMessages(context, title, [...run, tree.root], o),
            label: 'Replies'.t,
          ),
        );
      }
      pages.add(
        _PlotPage(_line(tree.root.event.line), marks, (g, s) {
          for (final (i, run) in group.indexed) {
            final y = marks[i].area.center.dy, c = i == s ? g.accent : g.muted;
            final steps = math.min(9, run.length);
            final end = .22 + .43 * (steps - 1) / 8;
            g.curve(.05, .5, .22, y, c, i == s ? 2.5 : 1.2);
            g.line(.22, y, end, y, c, i == s ? 2.5 : 1.2);
            for (var j = 0; j < steps; j++) {
              g.dot(.22 + .43 * j / 8, y, 3.8, c);
            }
            final who = run.last.event.line.who;
            g.text('${run.any(isPing) ? '@ ' : ''}${run.length} · $who', .84, y, .30, c, bold: i == s);
          }
          g.focus(.05, .5, g.accent);
        }),
      );
    }
  }
  return pages;
}

Widget _contextZoom(BuildContext context, List<DashboardMessage> items) =>
    _Pictures([items], (context) => _contextZoomPages(context, items), 'No mentions'.t);

List<_PlotPage> _contextZoomPages(BuildContext context, List<DashboardMessage> items) {
  final options = _WidgetStyle.of(context).options;
  final pages = <_PlotPage>[];
  for (final runs in _chunks(mentionRuns(items), 3)) {
    final marks = <_Mark>[];
    for (var radius = 0; radius <= 2; radius++) {
      final visible = aroundMentions(runs, radius);
      final title = radius == 0 ? 'Mentions'.t : '± $radius · ${_messages(visible.length)}';
      marks.add(
        _Mark(
          _column(radius, 3, top: .68),
          title,
          _line(runs.first.chat[runs.first.index].event.line),
          () => _showMessages(context, title, visible, options),
        ),
      );
    }
    pages.add(
      _PlotPage('Messages around each mention'.t, marks, (g, s) {
        for (final (i, r) in runs.indexed) {
          final y = .66 * (i + .5) / runs.length;
          final m = r.chat[r.index];
          g.text(visualTitle(m), .12, y, .23, g.muted, bold: true);
          final start = math.max(0, math.min(r.index - 6, r.chat.length - 13));
          final n = math.min(13, r.chat.length);
          for (var j = 0; j < n; j++) {
            final x = .27 + .72 * (n - j - .5) / n, d = (start + j - r.index).abs();
            if (d == 0) {
              g.text('@', x, y, .72 / n, g.accent, bold: true, font: 13);
            } else {
              g.dot(x, y, d <= s ? 4 : 2.7, d <= s ? g.accent : g.rule);
            }
          }
        }
        for (final (i, m) in marks.indexed) {
          g.rect(Rect.fromLTWH(i / 3 + .01, .702, .313, .265), i == s ? g.accent.withValues(alpha: .16) : g.rule);
          g.text(i == 0 ? 'Mentions'.t : '± $i', m.area.center.dx, .834, .305, i == s ? g.accent : g.muted, bold: true);
        }
      }, initial: 1),
    );
  }
  return pages;
}

// Its hours move on with the minute's tick, which makes a new list wherever this is placed (TldrDay.clockSensitive).
Widget _topicTides(BuildContext context, List<DashboardMessage> items, DateTime now) =>
    _Pictures([items], (context) => _topicTidesPages(context, items, now), 'No shared topics in this time range'.t);

List<_PlotPage> _topicTidesPages(BuildContext context, List<DashboardMessage> items, DateTime now) {
  final options = _WidgetStyle.of(context).options;
  final hours = options.hours == 0 ? 24 : options.hours;
  final step = Duration(minutes: hours * 10);
  final start = now.subtract(Duration(hours: hours));
  final pages = <_PlotPage>[];
  for (final tide in topicTides(items, now, hours)) {
    final series = <String, List<int>>{}, labels = <String, String>{};
    for (final (i, bucket) in tide.buckets.indexed) {
      for (final m in bucket) {
        final k = visualSource(m);
        labels[k] = visualTitle(m);
        (series[k] ??= List.filled(24, 0))[i]++;
      }
    }
    final keys = series.keys.toList()..sort((a, b) => series[b]!.reduce((a, b) => a + b).compareTo(series[a]!.reduce((a, b) => a + b)));
    final high = series.values.expand((counts) => counts).reduce(math.max);
    for (final rows in _chunks(keys, 4)) {
      final marks = <_Mark>[];
      var peak = 0, best = 0;
      for (var i = 0; i < 6; i++) {
        final slice = tide.buckets
            .skip(i * 4)
            .take(4)
            .expand((b) => b)
            .where((m) => rows.contains(visualSource(m)))
            .toList()
            .reversed
            .toList();
        final n = slice.map(visualSource).toSet().length;
        if (n > best) {
          best = n;
          peak = i;
        }
        final range = '${_hhmm(start.add(step * i))} – ${_hhmm(start.add(step * (i + 1)))}';
        marks.add(
          _Mark(
            _column(i, 6, left: .22),
            '$range · ${_messages(slice.length)}',
            '$n / ${rows.length} · ${slice.map(visualTitle).toSet().join(', ')}',
            () => _showMessages(context, tide.name, slice, options),
          ),
        );
      }
      if (best == 0) continue;
      pages.add(
        _PlotPage(tide.name, marks, (g, s) {
          g.rect(Rect.fromLTWH(.22 + s * .13, .02, .13, .81), g.accent.withValues(alpha: .10));
          for (final (i, key) in rows.indexed) {
            final y = .82 * (i + 1) / rows.length;
            final values = series[key]!;
            g.text(labels[key]!, .10, y - .25 / rows.length, .19, g.muted, bold: true);
            g.line(.22, y, 1, y, g.rule);
            double x(int j) => .22 + .78 * (j + .5) / 24;
            double height(int j) => y - .65 * values[j] / high / rows.length;
            for (var j = 0; j < 24; j++) {
              final on = j ~/ 4 == s;
              final c = on ? g.accent : g.accent.withValues(alpha: .48);
              g.line(x(j), y, x(j), height(j), c.withValues(alpha: on ? .25 : .1), g.w * .027);
              if (j > 0) g.curve(x(j - 1), height(j - 1), x(j), height(j), c, on ? 2.6 : 1.4);
            }
          }
          for (var i = 0; i < 6; i++) {
            final time = start.add(step * i);
            final label = g.w < 316 && hours >= 6 ? '${time.hour}h' : _hhmm(time);
            if (g.w >= 316 || hours >= 6 || i.isEven) {
              g.text(label, .22 + .13 * i + .065, .925, g.w < 316 && hours == 1 ? .21 : .13, i == s ? g.accent : g.muted, bold: i == s);
            }
          }
        }, initial: peak),
      );
    }
  }
  return pages;
}
