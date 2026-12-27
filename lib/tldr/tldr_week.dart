part of 'tldr.dart';

/// One model request, with its exact source lines and their indices in the
/// conversation. A very long message can span requests but counts only once.
class WeekBatch {
  WeekBatch(this.first, this.last, this.lines, this.input, this.worthSummarizing);
  final int first, last;
  final List<TldrLine> lines;
  final String input;
  String? summary;
  bool attempted = false, desktop = false;

  static const _mediaLabels = {
    'Picture',
    'Sticker',
    'Video',
    'Audio',
    'File',
    'Voice message',
    'Picture message',
    'Attachment',
    '🎤 Voice message',
  };

  final bool worthSummarizing;
  static final maxBytes = TldrDay._limits.bytes;

  static List<WeekBatch> split(List<TldrLine> source) {
    final media = {..._mediaLabels, for (final label in _mediaLabels) label.t};
    final parts = core.recapWeekInputs(
      [for (final l in source) (mine: l.mine, who: l.who, text: l.text)],
      media.toList(),
    );
    return parts.map((part) {
      final lines = source.sublist(part.first, part.last + 1);
      if (part.letters > 0) {
        final l = lines.single;
        lines[0] = (at: l.at, who: l.who, mine: l.mine, text: l.text.substring(part.offset, part.offset + part.letters));
      }
      return WeekBatch(part.first, part.last, lines, part.text, part.worth);
    }).toList();
  }
}

class WeekChat {
  WeekChat(this.card, this.source, this.location) : batches = WeekBatch.split(card.lines);
  final TldrCard card;
  final String source, location;
  final List<WeekBatch> batches;
  // Chunks only overlap for a long single message split across requests.
  // Cache the count so painting other conversations doesn't walk their lines.
  int? _summarized;
  int get summarized => _summarized ??= core.recapCoverage(card.lines.length, [
    for (final batch in batches) (first: batch.first, last: batch.last, ready: batch.summary != null),
  ]);
}

/// An explicit, cancellable snapshot. Never run the week on the day timer,
/// on account startup, or in response to each arriving message.
class TldrWeek extends ChangeNotifier {
  TldrWeek(this.app, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;
  final AppState app;
  final DateTime Function() _clock;
  late DateTime from, until;
  final chats = <WeekChat>[];
  final gaps = <String>{};
  core.RecapScanState _scan = (checked: 0, running: false, collecting: false, stopped: false, unavailable: false);
  int get checked => _scan.checked;
  bool get running => _scan.running;
  bool get collecting => _scan.collecting;
  bool get stopped => _scan.stopped;
  bool get unavailable => _scan.unavailable;

  bool _advance(core.RecapScanEvent event) {
    final next = core.recapScan(_scan, event);
    if (next == null) return false;
    _scan = next;
    return true;
  }

  String current = '', model = '';
  int _generation = 0;
  bool _disposed = false;
  // InboxNetwork reuses each local list until its underlying setting changes.
  final _identities = <InboxNetwork, (String?, int?, Set<String>, Set<String>, Set<String>)>{};
  String _blocked = '';
  core.RecapTally get _coverage => core.recapWeekTally([
    for (final c in chats) (total: c.card.count, summarized: c.summarized),
  ]);
  int get total => _coverage.total;
  int get summarized => _coverage.summarized;
  String _blockList() => Buddies.instance.blocked.map((b) => b.id).join(',');
  (String?, int?, Set<String>, Set<String>, Set<String>) _identity(InboxNetwork n) =>
      (n.account, n is AccountHelper ? n.accessEpoch : null, n.localList('blocked'), n.localList('deleted'), n.localList('archived'));
  core.RecapWeekCheck _check(int run, {bool desktop = false}) => core.recapWeekCheck(
    disposed: _disposed, current: run == _generation, enabled: !_disposed && Summaries.chosen(app), desktop: desktop,
  );
  void _invalidate() {
    if (_disposed) return;
    _watch(false);
    _generation++;
    chats.clear();
    _identities.clear();
    gaps.clear();
    _advance(core.RecapScanEvent.invalidate);
    current = '';
    Qwen.instance.cancelUnwanted();
    notifyListeners();
  }

  void _access() {
    if (core.recapRevokeWeek((
      running: running, shown: chats.isNotEmpty, enabled: Summaries.chosen(app), blocked: _blocked != _blockList(),
      offline: _identities.keys.any((n) => n.state != InboxState.ready),
      changed: _identities.entries.any((e) => _identity(e.key) != e.value),
    ))) {
      _invalidate();
    }
  }

  void _watch(bool on) {
    for (final n in _identities.keys) {
      if (on) {
        n.addListener(_access);
      } else {
        n.removeListener(_access);
      }
    }
    if (on) {
      app.addListener(_access);
      Buddies.instance.addListener(_access);
      Qwen.instance.summaryChanges.addListener(_invalidate);
      SummarySync.instance.addListener(_remote);
    } else {
      app.removeListener(_access);
      Buddies.instance.removeListener(_access);
      Qwen.instance.summaryChanges.removeListener(_invalidate);
      SummarySync.instance.removeListener(_remote);
    }
  }

  void _remote() {
    if (_disposed) return;
    final rows = [
      for (final chat in chats)
        for (final b in chat.batches) (chat, b, SummarySync.instance.lookup(SummaryKind.tldr, b.input)),
    ];
    final plan = core.recapWeekChanges([
      for (final (_, b, text) in rows) (received: text != null, desktop: b.desktop, different: b.summary != text),
    ]);
    for (final i in plan.positions) {
      final (chat, batch, text) = rows[i];
      chat._summarized = null;
      batch.summary = text;
      batch.desktop = text != null;
    }
    if (plan.redraw) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _watch(false);
    Qwen.instance.cancelUnwanted();
    super.dispose();
  }

  void stop() {
    if (!_advance(core.RecapScanEvent.stop)) return;
    _generation++;
    current = '';
    Qwen.instance.cancelUnwanted();
    notifyListeners();
  }

  Future<void> scan({bool refresh = false}) async {
    if (_disposed || !_advance(Summaries.chosen(app) ? core.RecapScanEvent.start : core.RecapScanEvent.disabled)) return;
    final run = ++_generation;
    _watch(false);
    _identities.clear();
    chats.clear();
    gaps.clear();
    until = _clock();
    from = until.subtract(Duration(milliseconds: TldrDay._limits.week));
    current = '';
    model = '';
    notifyListeners();
    if (!running || run != _generation) return;
    bool active() => _check(run).active;
    try {
      if (Qwen.deviceRunsIt) await Qwen.instance.look();
      if (!active()) return;
      for (final n in Inbox.instance.ready) {
        _identities[n] = _identity(n);
      }
      _blocked = _blockList();
      _watch(true);
      final sources = _WeekSources(
        from,
        until,
        active,
        (name) {
          if (active()) {
            current = name;
            _advance(core.RecapScanEvent.checked);
            notifyListeners();
          }
        },
        (chat) {
          if (active()) chats.add(chat);
        },
        (problem) {
          if (active()) gaps.add(problem);
        },
      );
      await sources.read(_identities.keys.toList());
      if (!active()) return;
      final order = core.recapWeekOrder([for (final c in chats) c.card.last.microsecondsSinceEpoch]);
      final sorted = [for (final i in order) chats[i]];
      chats..clear()..addAll(sorted);
      _advance(core.RecapScanEvent.collected);
      current = '';
      if (refresh) Qwen.instance.retrySummaries();
      final available = await LocalAi.instance.status() == 'available';
      if (!active()) return;
      if (!available) _advance(core.RecapScanEvent.offline);
      model = Qwen.instance.usingOllama
          ? 'Qwen 3.5 · 27B · Ollama'
          : Qwen.instance.summaryModel?.label ?? (available ? LocalAi.providerName : 'Desktop summaries'.t);
      notifyListeners();
      final reads = core.recapWeekReads(refresh, available);
      final snapshot = chats.toList();
      final jobs = core.recapWeekJobs([
        for (final chat in snapshot) [for (final batch in chat.batches) batch.worthSummarizing],
      ]);
      for (final job in jobs) {
        final chat = snapshot[job.chat], batch = chat.batches[job.batch];
        if (!active()) return;
        if (!job.ask) {
          chat._summarized = null;
          batch.attempted = true;
          continue;
        }
        current = [
          chat.source,
          chat.location,
          chat.card.title,
          'Messages {first}–{last} of {count}'.tf({'first': batch.first + 1, 'last': batch.last + 1, 'count': chat.card.count}),
        ].join(' · ');
        final sync = SummarySync.instance;
        final digest = SummarySync.key(SummaryKind.tldr, batch.input);
        final remote = reads.desktop ? sync.byKey(SummaryKind.tldr, digest) : null;
        final cache = TldrCache(app, '${chat.card.key}:$digest', digest, week: true);
        final saved = reads.cacheIfMissing && remote == null ? cache.read() : null;
        final source = core.recapWeekAnswer(refresh: refresh, available: available, failed: Qwen.instance.summaryFailure != null,
            remote: remote != null, saved: saved != null, answered: batch.summary != null);
        switch (source) {
          case core.WeekAnswer.prior:
            break;
          case core.WeekAnswer.desktop:
            batch.summary = remote;
            batch.desktop = true;
          case core.WeekAnswer.cached:
            ProfileSession.cacheHit();
            batch.summary = saved;
            batch.desktop = false;
            sync.publish(SummaryKind.tldr, batch.input, saved);
          case core.WeekAnswer.generate:
            batch.desktop = false;
            notifyListeners();
            final answer = await LocalAi.instance.summarize(batch.input, kind: SummaryKind.tldr,
                refresh: refresh, task: ProfileTask.week, wanted: active);
            final completion = _check(run, desktop: batch.desktop);
            if (!completion.active) return;
            if (completion.publish) {
              batch.summary = answer;
              cache.save(answer);
              sync.publish(SummaryKind.tldr, batch.input, answer);
            }
          case core.WeekAnswer.empty:
            batch.summary = null;
            batch.desktop = false;
        }
        chat._summarized = null;
        batch.attempted = true;
        // Cache hits finish synchronously. The next inference or scan end
        // publishes all of them in one update instead of rebuilding per hit.
      }
    } catch (_) {
      if (active()) gaps.add(current.isEmpty ? 'Weekly history'.t : current);
    } finally {
      if (_check(run).finish) {
        _advance(core.RecapScanEvent.finish);
        current = '';
        notifyListeners();
      }
    }
  }
}

class _WeekSources {
  _WeekSources(this.from, this.until, this.active, this.check, this.add, this.gap);
  final DateTime from, until;
  final bool Function() active;
  final void Function(String) check, gap;
  final void Function(WeekChat) add;
  List<core.RecapHistoryGroup> _history(String kind, List<core.RecapHistoryRow> rows) =>
      core.recapHistory(kind: kind, from: from.microsecondsSinceEpoch, until: until.microsecondsSinceEpoch, rows: rows);

  Future<bool> _ready() => SummaryPacer.instance.mayPrepare(ProfileTask.week, active);

  Future<void> read(List<InboxNetwork> networks) async {
    if (!await _ready() || !active()) return;
    _spaces();
    await _texts();
    for (final n in networks) {
      if (!await _ready() || !active()) return;
      try {
        await _network(n);
      } catch (_) {
        gap(n.name);
      }
    }
  }

  void _spaces() {
    final voice = Voice.instance;
    void space(VoiceChannel v, Circle? circle) {
      final me = voice.heldHangout(v)?.me;
      final messages = voice.messagesIn(v);
      final group = _history('space', [
        for (final m in messages) (
          id: m.id, at: m.at * 1000, thread: null, state: '', event: false,
          blocked: Buddies.instance.isBlocked(m.from), deleted: false,
        ),
      ]).firstOrNull;
      if (group == null) return;
      final lines = <TldrLine>[];
      for (final i in group.rows) {
        final m = messages[i];
        final at = DateTime.fromMillisecondsSinceEpoch(m.at);
        final text = core.recapPlain(m.summary);
        if (text.isEmpty) continue;
        lines.add((
          who: m.from == me
              ? 'You'.t
              : m.name.isEmpty
              ? voice.nameOf(m.from)
              : m.name,
          text: text,
          at: at,
          mine: m.from == me,
        ));
      }
      if (lines.isEmpty) return;
      check(v.name);
      add(
        WeekChat(
          TldrCard(
            key: 'space:${v.seed}',
            kind: circle == null ? TldrKind.chat : TldrKind.circle,
            title: v.name,
            lines: lines,
            count: lines.length,
            last: lines.last.at,
            opens: v,
            people: [Person(address: 'space:${v.seed}', name: v.name)],
            circle: circle,
          ),
          'Uplink',
          circle?.name ?? 'Space'.t,
        ),
      );
    }

    final rooms = <(VoiceChannel, Circle?)>[
      for (final c in Circles.instance.all) for (final v in c.channels) (v, c),
      for (final v in voice.channels) (v, null),
    ];
    for (final i in core.recapWeekRooms([
      for (final (v, c) in rooms) (seed: v.seed, resolved: c != null, grouped: v.circle != null, state: RecapAccess.spaceState(v)),
    ])) {
      space(rooms[i].$1, rooms[i].$2);
    }
  }

  Future<void> _texts() async {
    var seen = <int>[];
    var offset = 0;
    while (active()) {
      final ConversationPage page;
      try {
        if (!await _ready() || !active()) return;
        page = await Sms.instance.conversationsPage(limit: TldrDay._limits.page, offset: offset, pinned: offset == 0);
      } catch (_) {
        gap('Phone messages'.t);
        return;
      }
      if (!active()) return;
      final plan = TldrDay._phonePage(page, from, seen, offset, weekly: true);
      seen = plan.seen;
      for (final index in plan.read) {
        if (!active()) return;
        final c = page.items[index];
        check(c.title);
        try {
          var limit = TldrDay._limits.initial;
          List<Message> rows = [];
          while (active()) {
            final more = await Sms.instance.messages(c.id, limit: limit);
            final step = core.recapMore(limit: limit, previous: rows.length, received: more.length,
                oldest: more.lastOrNull?.date.microsecondsSinceEpoch, from: from.microsecondsSinceEpoch);
            if (step.gap) {
              gap(c.title);
              break;
            }
            rows = more;
            if (step.next == null) break;
            limit = step.next!;
          }
          if (!active()) return;
          final ordered = rows.reversed.toList(growable: false);
          final group = _history('text', [
            for (final m in ordered) (
              id: m.key, at: m.date.microsecondsSinceEpoch, thread: null, state: '', event: m.notice != null,
              blocked: !m.outgoing && Buddies.instance.isBlockedAddress(m.address), deleted: false,
            ),
          ]).firstOrNull;
          if (group == null) continue;
          final selected = group.rows.map((i) => ordered[i]).toList(growable: false);
          final lines = [for (final row in TldrDay._phoneLines(c, selected)) row.line];
          if (lines.isEmpty) continue;
          add(
            WeekChat(
              TldrCard(
                key: 'text:${c.id}',
                kind: c.group ? TldrKind.chat : TldrKind.dm,
                title: c.title,
                lines: lines,
                count: lines.length,
                last: lines.last.at,
                opens: c,
                people: c.people,
              ),
              rows.any((m) => m.via == 'net') ? 'Uplink' : 'Phone'.t,
              c.group ? 'Group'.t : 'Direct message'.t,
            ),
          );
        } catch (_) {
          gap(c.title);
        }
      }
      if (plan.gap) gap('Phone messages'.t);
      if (plan.next == null) break;
      offset = plan.next!;
    }
  }

  Future<void> _network(InboxNetwork n) async {
    final ws = workspacesOf(n);
    final chats = {for (final c in n.shownChats) c.id: c};
    final roots = <String, Set<String>>{};
    final helper = n is AccountHelper && n.workspaceMessaging ? n : null;
    final locations = <String, String>{};
    bool allowed(InboxChat c) =>
        RecapAccess.linked(n, c) &&
        (helper?.recapAllowed(c.id) ?? true);
    Future<bool> directory(String? team) async {
      try {
        await for (final c in helper!.recapDirectory(team, active)) {
          chats.putIfAbsent(c.id, () => c);
        }
        return true;
      } catch (_) {
        gap([n.name, ?team, 'Conversation list'.t].join(' · '));
        return false;
      }
    }

    core.RecapTeamPlan teamPlan(bool connected, {bool found = false}) =>
        core.recapTeam(network: helper?.id ?? '', connected: connected, found: found);
    if (teamPlan(true).directory) await directory(null);
    if (ws != null) {
      for (final team in ws.workspaces.toList()) {
        if (!active()) return;
        final plan = teamPlan(team.connected);
        if (plan.gap) {
          gap(team.name);
          continue;
        }
        if (plan.roots) {
          final found = await directory(team.id);
          if (!active()) return;
          try {
            await for (final (id, root) in helper!.recapRoots(team.id, from, active)) {
              (roots[id] ??= <String>{}).add(root);
            }
          } catch (_) {
            gap('${team.name} · ${'Older threads'.t}');
          }
          if (!teamPlan(team.connected, found: found).channels) continue;
        }
        try {
          final channels = await ws.channels(team.id);
          for (final i in core.recapChannels([
            for (final c in channels) (member: c.member, archived: c.archived, named: c.chatId.isNotEmpty),
          ])) {
            final channel = channels[i];
            final id = channel.chatId;
            locations[id] = [team.name, if (channel.thread && channel.parentName.isNotEmpty) '#${channel.parentName}'].join(' / ');
            chats.putIfAbsent(
              id,
              () => InboxChat(
                network: n.id,
                id: id,
                title: channel.thread ? channel.name : '#${channel.name}',
                group: true,
                date: channel.last ?? until,
              ),
            );
          }
        } catch (_) {
          gap('${team.name} · ${'Channels'.t}');
        }
      }
    }

    for (final c in chats.values) {
      if (!await _ready() || !active()) return;
      if (!allowed(c)) continue;
      final workspace = locations[c.id] ?? ws?.workspaceOf(c.id)?.name;
      final place = workspace ?? (c.group ? 'Group'.t : 'Direct message'.t);
      final label = '${n.name} · $place · ${c.title}';
      // A cold chat may wait for its local feed. Recheck access before
      // requesting network history, even when its local read failed.
      List<InboxMessage> held;
      try {
        held = await n.shownOnceHeld(c.id);
      } catch (_) {
        if (!active()) return;
        if (!allowed(c)) continue;
        gap(label);
        held = n.shownMessages(c.id);
      }
      if (!active()) return;
      if (!allowed(c)) continue;
      final fetch = core.recapFetch(network: helper?.id ?? '', chat: c.id, last: c.date.microsecondsSinceEpoch,
          from: from.microsecondsSinceEpoch, until: until.microsecondsSinceEpoch, roots: roots[c.id]?.toList() ?? const [],
          held: [for (final m in held) (
            id: m.id, at: m.date.microsecondsSinceEpoch, thread: m.thread, lastReply: m.lastReply?.microsecondsSinceEpoch,
          )]);
      if (!fetch.ask) continue;
      check(label);
      if (!active()) return;
      var messages = [...held];
      try {
        if (helper != null) {
          await for (final m in helper.recapHistory(c.id, from, fetch.parents.toSet(), active)) {
            messages.add(m);
          }
        } else {
          // Other services expose their own paging through the normal read-only loader.
          await n.load(c.id);
          var cursors = <String>[];
          while (active()) {
            final first = messages.length;
            messages.addAll(n.shownMessages(c.id));
            final window = core.recapWindow(
              from: from.microsecondsSinceEpoch, until: until.microsecondsSinceEpoch, last: c.date.microsecondsSinceEpoch,
              cursors: cursors, first: first,
              rows: [for (final m in messages) (
                id: m.id, at: m.date.microsecondsSinceEpoch, thread: m.thread, state: m.state, event: m.event,
                blocked: false, deleted: false,
              )],
            );
            messages = [for (final i in window.keep) messages[i]];
            if (window.gap) gap(label);
            if (!window.more) break;
            cursors = window.cursors;
            if (!await _ready() || !active()) return;
            await n.load(c.id, older: true);
          }
        }
      } catch (_) {
        gap(label);
      }
      if (!active()) return;
      if (!allowed(c)) continue;
      final deleted = n.localList('deleted_msg_${c.id}');
      final groups = _history('linked', [
        for (final m in messages) (
          id: m.id, at: m.date.microsecondsSinceEpoch, thread: m.thread, state: m.state, event: m.event,
          blocked: !m.mine && m.senderId.isNotEmpty && n.isBlocked(m.senderId),
          deleted: deleted.contains(m.id) || (helper?.messageDeleted(c.id, m.id) ?? false),
        ),
      ]);
      for (final entry in groups) {
        final rows = entry.rows.map((i) => messages[i]).toList(growable: false);
        final lines = [for (final row in TldrDay._linkedLines(c, rows, weekly: true)) row.line];
        if (lines.isEmpty) continue;
        final root = entry.root;
        final title = root == null ? c.title : '${c.title} · ${'Thread'.t}';
        add(
          WeekChat(
            TldrCard(
              key: 'net:${n.id}:${c.id}${root == null ? '' : ':thread:$root'}',
              kind: c.group ? TldrKind.chat : TldrKind.dm,
              title: title,
              where: workspace,
              lines: lines,
              count: lines.length,
              last: lines.last.at,
              opens: c,
              network: n,
              people: [Person(address: '${c.network}:${c.id}', name: c.title, photo: c.avatar)],
              message: helper == null ? null : rows.last,
            ),
            n.name,
            place,
          ),
        );
      }
    }
  }
}
