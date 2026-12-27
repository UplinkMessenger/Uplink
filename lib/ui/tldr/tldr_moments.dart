part of 'tldr_dashboard.dart';

/// A saved topic can span accounts, and either end of a confirmed change
/// might have been edited since. Resolve exact versions before drawing it.
class _PlanChanges extends StatefulWidget {
  const _PlanChanges(this.day, this.items);
  final TldrDay day;
  final List<DashboardMessage> items;
  @override
  State<_PlanChanges> createState() => _PlanChangesState();
}

class _PlanChangesState extends State<_PlanChanges> {
  final accounts = FollowedTopics.accounts;
  Object? input;
  Future<Map<String, TopicSource?>>? read;
  final _callChanges = Listenable.merge([CallRecorder.instance, CallScribe.instance, Buddies.instance]);
  bool _usesCalls = false;

  @override
  void initState() {
    super.initState();
    _callChanges.addListener(_callChanged);
  }

  // Removing a recording, forgetting its transcript or blocking a person
  // can invalidate a saved correction without changing the chat timeline.
  void _callChanged() {
    if (_usesCalls) setState(() => input = null);
  }

  @override
  void dispose() {
    _callChanges.removeListener(_callChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppState.of(context);
    return ListenableBuilder(
      listenable: accounts,
      builder: (context, _) {
        final empty = 'No confirmed changes in followed topics'.t;
        final store = FollowedTopics(widget.day.app);
        final followed = store.all;
        final indexes = core.tileChanges(
          scoped: widget.day.scope != null, items: widget.items.isNotEmpty,
          changed: [for (final topic in followed) topic.change != null],
        );
        final topics = [for (final i in indexes) followed[i]];
        if (topics.isEmpty) {
          _usesCalls = false;
          input = read = null;
          return _Plots(const [], empty);
        }
        final slot = _WidgetStyle.of(context);
        final key = (FollowedTopics.owner, store.snapshot, widget.day.cards, slot.options);
        if (key != input) {
          input = key;
          // Only resolve references already in the visible slice. A saved
          // recording may supply a correction in a visible space.
          final allowed = <(String, String, String)>{
            for (final m in widget.items)
              if (m.event.id case final id?)
                if (m.event.space case final space?)
                  ('space', space.chatRoom, id)
                else if (m.card.opens case final InboxChat chat)
                  (chat.network, chat.id, id)
                else if (m.card.opens case final Conversation chat)
                  ('text', '${chat.id}', id),
          };
          final spaces = widget.items.map((m) => m.event.space?.seed).whereType<String>().toSet();
          final refs = [for (final topic in topics) ...topic.refs];
          final plan = core.panelReferencePlan(
            allowed: [for (final a in allowed) (provider: a.$1, chat: a.$2, message: a.$3, at: 0)],
            references: [for (final r in refs) (provider: r.provider, chat: r.chat, message: r.message, at: r.at)],
            spaces: spaces.toList(), supported: CallRecorder.supported,
            recordings: [if (CallRecorder.supported) for (final r in CallRecorder.instance.kept) (id: r.id, room: r.seed)],
            now: widget.day.now.millisecondsSinceEpoch, hours: slot.options.hours,
          );
          _usesCalls = plan.listen;
          read = store.resolveAll([for (final i in plan.selected) refs[i]]);
        }
        return FutureBuilder<Map<String, TopicSource?>>(
          future: read,
          builder: (context, result) {
            // FutureBuilder retains its last value during a replacement read.
            if (result.connectionState != ConnectionState.done || !store.active || !result.hasData) return _Plots(const [], empty);
            final sources = result.data!;
            final pages = <_PlotPage>[];
            for (final topic in topics) {
              final matches = [for (final ref in topic.refs) sources[ref.id]];
              final plan = core.tileChange(
                versions: [for (final ref in topic.refs) ref.version],
                sources: [
                  for (final s in matches)
                    s == null ? null : (
                      version: s.ref.version, provider: s.ref.provider, chat: s.ref.chat, at: s.ref.at, draft: s.canDraft,
                    ),
                ],
                earlier: topic.change!.earlier, later: topic.change!.later,
              );
              if (plan == null) continue;
              final before = matches[plan.before]!, after = matches[plan.after]!;
              final recipients = [for (final i in plan.recipients) matches[i]!];
              for (final rows in _chunks(recipients, 3)) {
                final marks = [
                  for (final (i, r) in rows.indexed)
                    _Mark(
                      _row(i, rows.length, left: .48),
                      r.destination,
                      '${plan.fallback ? 'Earlier'.t : 'Earlier DM'.t} · ${messageWhen(DateTime.fromMillisecondsSinceEpoch(r.ref.at))}',
                      () {
                        if (store.active && store.named(topic.name)?.change == topic.change) {
                          openFollowedTopics(context, store: store, name: topic.name);
                        }
                      },
                      label: 'Review'.t,
                    ),
                ];
                pages.add(
                  _PlotPage(topic.name, marks, (g, s) {
                    for (final (i, r) in rows.indexed) {
                      final y = marks[i].area.center.dy;
                      g.curve(.37, .23, .59, y, i == s ? g.accent : g.rule, i == s ? 2.5 : 1.5);
                      g.dot(.59, y, 4, i == s ? g.accent : g.muted);
                      g.text(r.title, .8, y, .37, i == s ? g.accent : g.muted, bold: i == s);
                    }
                    g.line(.21, .39, .21, .58, g.color(1), 2);
                    g.line(.19, .54, .21, .58, g.color(1), 2);
                    g.line(.23, .54, .21, .58, g.color(1), 2);
                    for (final (i, source) in [before, after].indexed) {
                      final y = i == 0 ? .23 : .77, c = i == 0 ? g.muted : g.color(1);
                      g.rect(Rect.fromLTWH(0, y - .17, .42, .34), g.t.color('app-paper-3'));
                      g.text(i == 0 ? 'Earlier'.t : 'Confirmed'.t, .21, y - .07, .40, c, bold: true);
                      g.text(source.title, .21, y + .07, .40, g.ink);
                    }
                  }),
                );
              }
            }
            return _Plots(pages, empty);
          },
        );
      },
    );
  }
}

bool _tileCanPlay(String? owner, Recording recording) => core.tilePlayback(
  owner: FollowedTopics.owner == owner, available: CallRecorder.instance.kept.contains(recording),
  reader: TopicSource.transcriptReader(recording) != null,
);

class _CallRewind extends StatefulWidget {
  const _CallRewind(this.day, this.items);
  final TldrDay day;
  final List<DashboardMessage> items;
  @override
  State<_CallRewind> createState() => _CallRewindState();
}

class _CallRewindState extends State<_CallRewind> {
  final recorder = CallRecorder.instance, scribe = CallScribe.instance, buddies = Buddies.instance;
  final accounts = FollowedTopics.accounts;
  String? owner = FollowedTopics.owner;

  /// What was said in each recording, but what is no one's to read; nothing where no words are kept of it.
  final transcripts = <Recording, Future<List<SaidLine>>>{};
  Object? input;
  Future<List<({Recording recording, List<SaidLine> lines})>>? read;

  // What the calls were read by. Those listened to tell of much else (a call going on, how far one is written out, a
  // friend come online), and a call read again leaves nothing in view until it has been, and then its first page.
  List<Recording>? _kept;
  List<String> _blocked = _blockedNow();
  Map<String, double> _working = {...CallScribe.instance.working};
  static List<String> _blockedNow() => [for (final b in Buddies.instance.blocked) b.id];

  @override
  void initState() {
    super.initState();
    recorder.addListener(_recorded);
    scribe.addListener(_written);
    buddies.addListener(_friendsChanged);
    accounts.addListener(_accountChanged);
  }

  void _recorded() {
    if (_kept != null && !listEquals(recorder.kept, _kept)) _invalidate();
  }

  void _friendsChanged() {
    final now = _blockedNow();
    if (listEquals(now, _blocked)) return;
    _blocked = now;
    _invalidate();
  }

  void _written() {
    final had = _working, now = _working = {...scribe.working};
    // Only how far one has come. Where it is all as it was, words were forgotten ([CallScribe.forget]).
    if (core.tileProgressOnly(had.length, [
      for (final id in now.keys) (known: had.containsKey(id), changed: now[id] != had[id]),
    ])) {
      return;
    }
    _invalidate();
  }

  void _accountChanged() {
    final next = FollowedTopics.owner;
    if (next == owner) return;
    owner = next;
    _invalidate();
  }

  void _invalidate() {
    if (!mounted) return;
    setState(() {
      input = null;
      transcripts.clear();
    });
  }

  @override
  void dispose() {
    recorder.removeListener(_recorded);
    scribe.removeListener(_written);
    buddies.removeListener(_friendsChanged);
    accounts.removeListener(_accountChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final empty = 'No saved transcripts with shared files'.t;
    final current = owner;
    if (!CallRecorder.supported) return _Plots(const [], 'Call rewind needs a device that supports call recording.'.t);
    if (!core.tileRewind(current != null, widget.day.scope?.network != null)) return _Plots(const [], empty);
    final files = [
      for (final m in widget.items) (room: m.event.space?.seed, files: m.event.assets.isNotEmpty, time: m.event.line.at.microsecondsSinceEpoch),
    ];
    List<DashboardMessage> during(Recording r) => [
      for (final i in core.panelDuring(files: files, room: r.seed, start: r.at.microsecondsSinceEpoch, seconds: r.seconds)) widget.items[i],
    ];
    final key = (widget.day.cards, _WidgetStyle.of(context).options, current);
    if (input != key) {
      input = key;
      final recordings = recorder.kept;
      _kept = recordings;
      final indexes = core.tileRecordings([
        for (final r in recordings)
          (mixed: r.mixedFrom != null, files: during(r).isNotEmpty, reader: TopicSource.transcriptReader(r) != null),
      ]);
      final kept = {for (final i in indexes) recordings[i]};
      transcripts.removeWhere((r, _) => !kept.contains(r));
      Future<List<SaidLine>> said(Recording r) async {
        final saved = await scribe.readSaved(r);
        if (saved == null) return const [];
        return _tileRows(saved.lines, TopicSource.quotable);
      }
      read = Future.wait([
        for (final r in kept) transcripts.putIfAbsent(r, () => said(r)).then((lines) => (recording: r, lines: lines)),
      ]);
    }
    return FutureBuilder(
      future: read,
      builder: (context, result) {
        // Whether a call may be read is asked each time it is drawn, and again as it is played: its file is here, its
        // space is one's own to see, and no one is blocked.
        final open = [
          if (result.connectionState == ConnectionState.done)
            for (final saved in result.data ?? const <({Recording recording, List<SaidLine> lines})>[])
              if (core.tilePlayback(
                owner: FollowedTopics.owner == current, available: saved.lines.isNotEmpty,
                reader: TopicSource.transcriptReader(saved.recording) != null,
              )) saved,
        ];
        return _Pictures([widget.items, current, for (final saved in open) ...[saved.recording, saved.lines]], (context) {
          final pages = <_PlotPage>[];
          for (final (recording: r, :lines) in open) {
            for (final group in _chunks(during(r), 4)) {
              final list = group.reversed.toList();
              final marks = <_Mark>[];
              final offsets = list.map((m) => m.event.line.at.difference(r.at)).toList();
              final speakers = <List<core.TileSpeaker>>[];
              for (final (i, m) in list.indexed) {
                final offset = offsets[i], line = speakingAt(lines, offset);
                speakers.add(core.tileSpeakers(line?.who, [
                  for (final l in lines) (who: l.who, start: l.start.inMicroseconds, end: l.end.inMicroseconds),
                ]));
                final asset = m.event.assets.first;
                final additional = m.event.assets.length - 1;
                marks.add(
                  _Mark(
                    _column(i, list.length, top: .65),
                    '${Transcript.clock(offset)} · ${asset.label.isEmpty ? asset.kind : asset.label}${additional > 0 ? ' +$additional' : ''}',
                    line == null ? 'No speech at this point'.t : '${line.who}: ${line.text}',
                    () {
                      if (_tileCanPlay(current, r)) {
                        showRecordingPlayback(context, r, start: offset);
                      }
                    },
                    action: Lucide.play,
                    label: 'Play'.t,
                  ),
                );
              }
              pages.add(
                _PlotPage('${r.space} · ${messageWhen(r.at)}', marks, (g, s) {
                  final at = offsets[s];
                  final active = speakingAt(lines, at);
                  final voices = speakers[s];
                  double x(Duration d) => .23 + .75 * (d.inMilliseconds / (1000 * r.seconds)).clamp(0.0, 1.0);
                  for (final (i, speaker) in voices.indexed) {
                    final y = .55 * (i + .5) / voices.length;
                    g.text(speaker.name, .10, y, .20, g.muted);
                    g.line(.23, y, .98, y, g.rule);
                    for (final j in speaker.lines) {
                      final l = lines[j];
                      g.rect(
                        Rect.fromLTWH(x(l.start), y - .04, math.max(1 / g.w, x(l.end) - x(l.start)), .08),
                        g.color(i).withValues(alpha: l == active ? 1 : .48),
                        3,
                      );
                    }
                  }
                  for (final (i, m) in list.indexed) {
                    final area = marks[i].area, px = x(offsets[i]);
                    final asset = m.event.assets.first;
                    g.dot(px, .61, i == s ? 4 : 2, g.accent);
                    g.line(px, .61, area.center.dx, .73, i == s ? g.accent : g.rule);
                    g.rect(Rect.fromLTWH(area.left + .01, .73, area.width - .02, .21), i == s ? g.accent.withValues(alpha: .17) : g.rule);
                    g.text(asset.label.isEmpty ? asset.kind : asset.label, area.center.dx, .835, area.width - .04, i == s ? g.accent : g.ink);
                  }
                  g.line(x(at), .01, x(at), .61, g.accent, 2);
                }),
              );
            }
          }
          return pages;
        }, empty);
      },
    );
  }
}
