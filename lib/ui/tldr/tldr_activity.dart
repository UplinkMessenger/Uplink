part of 'tldr_dashboard.dart';

/// Reuse the local summaries engine. Messages are numbered in chronological
/// order, and the only output we use is indices into that exact input.
class _Decisions extends StatefulWidget {
  const _Decisions(this.app, this.items, this.options, this.enabled);
  final AppState app;
  final List<DashboardMessage> items;
  final TldrOptions options;
  final bool enabled;
  @override
  State<_Decisions> createState() => _DecisionsState();
}

class _DecisionsState extends State<_Decisions> {
  String? transcript, digest;
  QwenModel? model;
  bool ollama = false;
  String? result;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_Decisions oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  List<DashboardMessage> get recent => widget.items.take(Summaries.most).toList().reversed.toList();
  void _sync() {
    final next = !widget.enabled || widget.items.isEmpty
        ? null
        : [
            for (final (i, m) in recent.indexed)
              '${i + 1}. ${m.event.space?.name ?? m.card.title} · ${_line(m.event.line)}'
                  .replaceAll(RegExp(r'[\n\r]+'), ' ')
                  .characters
                  .take(240)
                  .toString(),
          ].join('\n');
    final q = Qwen.instance;
    if (next == transcript && model == q.summaryModel && ollama == q.usingOllama) return;
    model = q.summaryModel;
    ollama = q.usingOllama;
    transcript = next;
    digest = next == null ? null : SummarySync.key(SummaryKind.actions, next);
    result = null;
    final token = ++generation;
    if (next != null) unawaited(_extract(next, digest!, token));
  }

  Future<void> _extract(String text, String id, int token) async {
    bool wanted() => mounted && token == generation;
    final local = LocalAi.instance;
    final sync = SummarySync.instance;
    const kind = SummaryKind.actions;
    if (sync.byKey(kind, id) != null || await local.status() != 'available' || !wanted()) return;
    final cache = TldrCache(widget.app, 'decisions:$id', id);
    var picked = cache.read();
    if (picked == null) {
      picked = await local.summarize(text, kind: kind, task: ProfileTask.dashboard, wanted: wanted);
      if (!wanted() || picked == null || sync.byKey(kind, id) != null) return;
      // Only persist and share indices, never free-form output from a model.
      if (!RegExp(r'^(?:NONE|\d+(?:\s*,\s*\d+)*)$').hasMatch(picked)) return;
      cache.save(picked);
    } else {
      ProfileSession.cacheHit();
    }
    sync.publish(kind, text, picked);
    setState(() => result = picked);
  }

  @override
  Widget build(BuildContext context) {
    final messages = recent;
    final remote = digest == null ? null : SummarySync.instance.byKey(SummaryKind.actions, digest!);
    final picks = actionIndices(remote ?? result, messages);
    return _Messages(
      [for (final i in picks.reversed) messages[i]],
      widget.options,
      icon: Lucide.listChecks,
      empty: 'No decisions or action items'.t,
      reminders: true,
    );
  }
}

class _Pulse extends StatefulWidget {
  const _Pulse(this.items, this.now, this.options);
  final List<DashboardMessage> items;
  final DateTime now;
  final TldrOptions options;
  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> {
  int? selected;
  String? source;
  bool byChat = false;
  @override
  void didUpdateWidget(_Pulse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.options != widget.options) {
      selected = null;
      source = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final o = widget.options;
    final ink = o.ink(t);
    final hours = o.hours == 0 ? 24 : o.hours;
    final since = widget.now.subtract(Duration(hours: hours));
    final items = widget.items.where((m) => m.event.line.at.isAfter(since) && !m.event.line.at.isAfter(widget.now)).toList();
    String key(DashboardMessage m) => byChat ? m.card.sourceId : m.card.networkId;
    final names = {
      for (final m in items) key(m): byChat ? m.card.title : m.card.network?.name ?? (m.card.networkId == 'text' ? 'Messages'.t : 'Uplink'),
    };
    final counts = <String, int>{};
    for (final m in items) {
      counts.update(key(m), (n) => n + 1, ifAbsent: () => 1);
    }
    return LayoutBuilder(
      builder: (context, box) {
        final large = _large(box), small = _small(box);
        final active = large && names.containsKey(source) ? source : null;
        final data = active == null ? items : items.where((m) => key(m) == active).toList();
        final buckets = activityBuckets(data, widget.now, hours);
        final rtl = Directionality.of(context) == TextDirection.rtl;
        final step = Duration(minutes: hours * 60 ~/ buckets.length);
        String time(int index) {
          final d = since.add(step * index);
          return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
        }

        final i = selected;
        final label = i == null
            ? '${_messages(data.length)} · ${'{n}h'.tf({'n': hours})}'
            : '${time(i)} – ${time(i + 1)} · ${_messages(buckets[i])}';
        void select(int? i) {
          if (selected != i) setState(() => selected = i);
        }

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        label,
                        style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink),
                      ),
                    ),
                  ),
                  if (large)
                    IconTap(
                      key: const ValueKey('tldr-pulse-group'),
                      icon: Lucide.listFilter,
                      box: 36,
                      size: 16,
                      label: byChat ? 'Networks'.t : 'Conversations'.t,
                      onPressed: () => setState(() {
                        byChat = !byChat;
                        source = null;
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, chart) {
                    void at(Offset local) {
                      final index = (local.dx / chart.maxWidth * buckets.length).floor().clamp(0, buckets.length - 1);
                      select(rtl ? buckets.length - 1 - index : index);
                    }

                    return Semantics(
                      label: label,
                      onIncrease: () => select(math.min((selected ?? -1) + 1, buckets.length - 1)),
                      onDecrease: () => select(math.max((selected ?? buckets.length) - 1, 0)),
                      child: MouseRegion(
                        onHover: (e) => at(e.localPosition),
                        onExit: (_) => select(null),
                        child: GestureDetector(
                          key: const ValueKey('tldr-pulse-chart'),
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (e) => at(e.localPosition),
                          onHorizontalDragUpdate: (e) => at(e.localPosition),
                          child: CustomPaint(painter: _VolumeChart(buckets, ink, rtl, small, i, o.spacing), size: chart.biggest),
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (!small)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (final i in [0, buckets.length ~/ 2, buckets.length])
                        Flexible(
                          child: Text(
                            time(i),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')),
                          ),
                        ),
                    ],
                  ),
                ),
              if (large)
                SizedBox(
                  height: 50,
                  child: ListView(
                    primary: false,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    children: [
                      _SettingButton('All'.t, active == null, () => setState(() => source = null)),
                      for (final e in names.entries)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(start: 6),
                          child: _SettingButton(
                            '${e.value}  ${counts[e.key]}',
                            active == e.key,
                            () => setState(() => source = e.key),
                            key: ValueKey('tldr-pulse-${e.key}'),
                          ),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 6),
            ],
          ),
        );
      },
    );
  }
}

class _VolumeChart extends CustomPainter {
  const _VolumeChart(this.values, this.ink, this.rtl, this.small, this.selected, this.spacing);
  final List<int> values;
  final Color ink;
  final bool rtl, small;
  final int? selected;
  final double spacing;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final step = size.width / values.length;
    final width = step * (1 - spacing / 32);
    final peak = values.fold<int>(1, math.max);
    final line = Path();
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final base = size.height - 3;
    Offset? point;
    for (final (i, v) in values.indexed) {
      final x = (rtl ? values.length - 1 - i : i) * step + step / 2;
      final y = base - (base - 4) * v / peak;
      if (small) {
        if (i == 0) {
          line.moveTo(x, y);
        } else {
          line.lineTo(x, y);
        }
        if (i == selected) point = Offset(x, y);
      } else {
        paint.color = ink.withValues(
          alpha: i == selected
              ? 1
              : v == 0
              ? .16
              : selected == null
              ? .68
              : .32,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTRB(x - width / 2, y, x + width / 2, base + 3), Radius.circular(math.min(5, width / 2))),
          paint,
        );
      }
    }
    if (!small) return;
    canvas.drawPath(
      line,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = ink,
    );
    if (point != null) canvas.drawCircle(point, 3.5, paint..style = PaintingStyle.fill);
  }

  @override
  bool shouldRepaint(_VolumeChart old) =>
      !listEquals(values, old.values) ||
      ink != old.ink ||
      rtl != old.rtl ||
      small != old.small ||
      selected != old.selected ||
      spacing != old.spacing;
}
