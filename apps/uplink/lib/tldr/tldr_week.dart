part of 'tldr.dart';

/// One model request, with its exact source lines and their indices in the
/// conversation. A very long message can span requests but counts only once.
class WeekBatch {
  WeekBatch(this.first, this.last, this.lines, this.input);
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

  static bool _isMediaPlaceholder(String text) {
    if (_mediaLabels.contains(text)) return true;
    for (final label in _mediaLabels) {
      if (label.t == text) return true;
    }
    return false;
  }

  /// Whether at least one line carries real words beyond reactions, emoji or
  /// attachment-only placeholders so summarizing does not waste an AI turn.
  bool get worthSummarizing => lines.any((l) {
    final text = l.text.trim();
    if (text.isEmpty || _isMediaPlaceholder(text)) return false;
    return SummaryKind.hasContent(SummaryKind.line(mine: l.mine, who: l.who, text: text));
  });

  static const maxBytes = 1400; // Room for the prompt and response in 2048 tokens.
  static List<WeekBatch> split(List<TldrLine> source) {
    if (useNativeCompute && (source.length >= 16 || source.any((l) => l.text.length > maxBytes))) {
      final made = splitNative(source);
      if (made != null) return made;
    }
    return splitDart(source);
  }

  @visibleForTesting
  static List<WeekBatch>? splitNative(List<TldrLine> source) {
    if (source.length > 65536) return null;
    final names = <String?, (String, int)>{};
    final labels = <(String, int)>[];
    for (final l in source) {
      // Empty names and the literal name You differ from one's own label.
      final key = l.mine ? null : l.who;
      labels.add(names.putIfAbsent(key, () {
        final who = String.fromCharCodes(l.who.runes.take(80));
        final prefix = SummaryKind.line(mine: l.mine, who: who, text: '');
        return (prefix, utf8.encode(prefix).length);
      }));
    }
    return nativeRecap<List<WeekBatch>>([for (final l in source) l.text], [for (final p in labels) maxBytes - p.$2], (data, parts) {
      final batches = <WeekBatch>[];
      var lines = <TldrLine>[], input = <String>[];
      var used = 0, first = 0, last = 0, at = 0, k = 0;
      void flush() {
        if (lines.isEmpty) return;
        batches.add(WeekBatch(first, last, lines, input.join('\n')));
        lines = [];
        input = [];
        used = 0;
      }

      for (var i = 0; i < source.length; i++) {
        final l = source[i];
        var offset = 0;
        do {
          if (k >= parts.length) return null;
          final raw = parts[k++], length = parts[k++], bytes = parts[k++] + labels[i].$2;
          if (length > raw || offset + raw > l.text.length || raw == 0 && l.text.isNotEmpty || bytes > maxBytes) return null;
          final split = raw != l.text.length;
          if (split || lines.length >= Summaries.most || used + bytes > maxBytes) flush();
          if (lines.isEmpty) first = i;
          last = i;
          lines.add(split ? (at: l.at, who: l.who, mine: l.mine, text: l.text.substring(offset, offset + raw)) : l);
          input.add(labels[i].$1 + String.fromCharCodes(data, at, at + length));
          used += bytes + 1;
          at += raw;
          offset += raw;
          if (split) flush();
        } while (offset < l.text.length);
      }
      flush();
      return k == parts.length ? batches : null;
    });
  }

  @visibleForTesting
  static List<WeekBatch> splitDart(List<TldrLine> source) {
    final result = <WeekBatch>[];
    var lines = <TldrLine>[], input = <String>[];
    var used = 0, first = 0, last = 0;
    void flush() {
      if (lines.isEmpty) return;
      result.add(WeekBatch(first, last, lines, input.join('\n')));
      lines = [];
      input = [];
      used = 0;
    }

    for (var i = 0; i < source.length; i++) {
      final l = source[i];
      final who = String.fromCharCodes(l.who.runes.take(80));
      String label(String words) => SummaryKind.line(mine: l.mine, who: who, text: words);
      final space = maxBytes - utf8.encode(label('')).length;
      final pieces = <String>[];
      if (utf8.encode(l.text).length <= space) {
        pieces.add(l.text);
      } else {
        final part = StringBuffer();
        var bytes = 0;
        for (final rune in l.text.runes) {
          final n = rune < 128
              ? 1
              : rune < 2048
              ? 2
              : rune < 65536
              ? 3
              : 4;
          if (bytes + n > space) {
            pieces.add(part.toString());
            part.clear();
            bytes = 0;
          }
          part.writeCharCode(rune);
          bytes += n;
        }
        if (part.isNotEmpty) pieces.add(part.toString());
      }
      for (final text in pieces) {
        final line = label(text);
        final bytes = utf8.encode(line).length;
        if (lines.length >= Summaries.most || used + bytes > maxBytes || pieces.length > 1) flush();
        if (lines.isEmpty) first = i;
        last = i;
        lines.add((at: l.at, who: l.who, mine: l.mine, text: text));
        input.add(line);
        used += bytes + 1;
        if (pieces.length > 1) flush();
      }
    }
    flush();
    return result;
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
  int get summarized => _summarized ??= _count();
  int _count() {
    var missing = 0, last = -1;
    for (final batch in batches) {
      if (batch.summary != null) continue;
      missing += batch.last - batch.first + (batch.first == last ? 0 : 1);
      last = batch.last;
    }
    return card.lines.length - missing;
  }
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
  int checked = 0;
  bool running = false, collecting = false, stopped = false, unavailable = false;
  String current = '', model = '';
  int _generation = 0;
  bool _disposed = false;
  // InboxNetwork reuses each local list until its underlying setting changes.
  final _identities = <InboxNetwork, (String?, int?, Set<String>, Set<String>, Set<String>)>{};
  String _blocked = '';
  int get total => chats.fold(0, (n, c) => n + c.card.count);
  int get summarized => chats.fold(0, (n, c) => n + c.summarized);
  String _blockList() => Buddies.instance.blocked.map((b) => b.id).join(',');
  (String?, int?, Set<String>, Set<String>, Set<String>) _identity(InboxNetwork n) =>
      (n.account, n is AccountHelper ? n.accessEpoch : null, n.localList('blocked'), n.localList('deleted'), n.localList('archived'));
  bool _active(int run) => !_disposed && run == _generation && Summaries.chosen(app);
  void _invalidate() {
    if (_disposed) return;
    _watch(false);
    _generation++;
    chats.clear();
    _identities.clear();
    gaps.clear();
    running = collecting = false;
    stopped = true;
    current = '';
    Qwen.instance.cancelUnwanted();
    notifyListeners();
  }

  void _access() {
    if (!Summaries.chosen(app) ||
        _blocked != _blockList() ||
        _identities.entries.any((e) => e.key.state != InboxState.ready || _identity(e.key) != e.value)) {
      if (running || chats.isNotEmpty) _invalidate();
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
    var changed = false;
    for (final c in chats) {
      for (final b in c.batches) {
        final text = SummarySync.instance.lookup(SummaryKind.tldr, b.input);
        if (text != null || b.desktop) {
          changed |= b.summary != text;
          c._summarized = null;
          b.summary = text;
          b.desktop = text != null;
        }
      }
    }
    if (changed) notifyListeners();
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
    if (!running) return;
    _generation++;
    stopped = true;
    running = collecting = false;
    current = '';
    Qwen.instance.cancelUnwanted();
    notifyListeners();
  }

  Future<void> scan({bool refresh = false}) async {
    if (running || _disposed) return;
    final run = ++_generation;
    _watch(false);
    _identities.clear();
    chats.clear();
    gaps.clear();
    checked = 0;
    until = _clock();
    from = until.subtract(const Duration(days: 7));
    stopped = unavailable = false;
    current = '';
    model = '';
    if (!Summaries.chosen(app)) {
      unavailable = true;
      notifyListeners();
      return;
    }
    running = collecting = true;
    notifyListeners();
    bool active() => _active(run);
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
            checked++;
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
      chats.sort((a, b) => b.card.last.compareTo(a.card.last));
      collecting = false;
      current = '';
      if (refresh) Qwen.instance.retrySummaries();
      final available = await LocalAi.instance.status() == 'available';
      if (!active()) return;
      unavailable = !available;
      model = Qwen.instance.usingOllama
          ? 'Qwen 3.5 · 27B · Ollama'
          : Qwen.instance.summaryModel?.label ?? (available ? LocalAi.providerName : 'Desktop summaries'.t);
      notifyListeners();
      for (final chat in chats.toList()) {
        for (final batch in chat.batches) {
          if (!active()) return;
          if (!batch.worthSummarizing) {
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
          if (!refresh || !available) {
            batch.summary = SummarySync.instance.lookup(SummaryKind.tldr, batch.input);
            batch.desktop = batch.summary != null;
          }
          final digest = SummarySync.key(SummaryKind.tldr, batch.input);
          final cache = TldrCache(app, '${chat.card.key}:$digest', digest, week: true);
          if (batch.summary == null && !refresh) {
            batch.summary = cache.read();
            if (batch.summary != null) {
              ProfileSession.cacheHit();
              SummarySync.instance.publish(SummaryKind.tldr, batch.input, batch.summary);
            }
          }
          if (batch.summary == null && available && Qwen.instance.summaryFailure == null) {
            notifyListeners();
            final answer = await LocalAi.instance.summarize(batch.input, kind: SummaryKind.tldr,
                refresh: refresh, task: ProfileTask.week, wanted: active);
            if (!active()) return;
            if (!batch.desktop) {
              batch.summary = answer;
              cache.save(answer);
              SummarySync.instance.publish(SummaryKind.tldr, batch.input, answer);
            }
          }
          chat._summarized = null;
          batch.attempted = true;
          // Cache hits finish synchronously. The next inference or scan end
          // publishes all of them in one update instead of rebuilding per hit.
        }
      }
    } catch (_) {
      if (active()) gaps.add(current.isEmpty ? 'Weekly history'.t : current);
    } finally {
      if (!_disposed && run == _generation) {
        running = collecting = false;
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
  bool _inside(DateTime at) => !at.isBefore(from) && !at.isAfter(until);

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
    final seen = <String>{};
    void space(VoiceChannel v, Circle? circle) {
      if (!v.hangout || !seen.add(v.seed) || voice.archived(v)) return;
      final me = voice.heldHangout(v)?.me;
      final lines = <TldrLine>[];
      for (final m in voice.messagesIn(v)) {
        final at = DateTime.fromMillisecondsSinceEpoch(m.at);
        if (!_inside(at) || Buddies.instance.isBlocked(m.from)) continue;
        final text = TldrDay._line(MessageFormat.plain(m.summary));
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
      lines.sort((a, b) => a.at.compareTo(b.at));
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

    for (final c in Circles.instance.all) {
      for (final v in c.channels) {
        space(v, c);
      }
    }
    for (final v in voice.channels) {
      if (v.circle == null) space(v, null);
    }
  }

  Future<void> _texts() async {
    final seen = <int>{};
    var offset = 0;
    while (active()) {
      final ConversationPage page;
      try {
        if (!await _ready() || !active()) return;
        page = await Sms.instance.conversationsPage(limit: 80, offset: offset, pinned: offset == 0);
      } catch (_) {
        gap('Phone messages'.t);
        return;
      }
      for (final c in page.items) {
        if (!active()) return;
        if (!seen.add(c.id) ||
            c.archived ||
            c.blocked ||
            c.date.isBefore(from) ||
            (c.people.length == 1 && Buddies.instance.isBlockedAddress(c.people.single.address))) {
          continue;
        }
        check(c.title);
        try {
          var limit = 160;
          List<Message> rows = [];
          while (active()) {
            final more = await Sms.instance.messages(c.id, limit: limit);
            if (more.isEmpty || (rows.isNotEmpty && rows.length >= more.length)) {
              gap(c.title);
              break;
            }
            rows = more;
            if (rows.length < limit || rows.last.date.isBefore(from)) break;
            limit *= 2;
          }
          if (!active()) return;
          final ids = <String>{};
          final lines = <TldrLine>[
            for (final m in rows.reversed)
              if (_inside(m.date) && m.notice == null && ids.add(m.key) && (m.outgoing || !Buddies.instance.isBlockedAddress(m.address)))
                if (TldrDay._words(m) case final words when words.isNotEmpty)
                  (at: m.date, who: m.outgoing ? 'You'.t : TldrDay._nameIn(m.address, c.people), mine: m.outgoing, text: words),
          ];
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
      final next = page.next;
      if (next == null || page.floor?.isBefore(from) == true) break;
      if (next <= offset) {
        gap('Phone messages'.t);
        break;
      }
      offset = next;
    }
  }

  Future<void> _network(InboxNetwork n) async {
    final ws = workspacesOf(n);
    final chats = {for (final c in n.shownChats) c.id: c};
    final roots = <String, Set<String>>{};
    final helper = n is AccountHelper && n.workspaceMessaging ? n : null;
    final locations = <String, String>{};
    bool allowed(InboxChat c) =>
        !c.service &&
        scamOf(c) == null &&
        !n.isBlocked(c.id) &&
        !n.heldIds.contains(c.id) &&
        !n.localList('deleted').contains(c.id) &&
        !n.localList('archived').contains(c.id) &&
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

    if (helper?.id == 'discord') await directory(null);
    if (ws != null) {
      for (final team in ws.workspaces.toList()) {
        if (!active()) return;
        if (!team.connected) {
          gap(team.name);
          continue;
        }
        if (helper?.id == 'slack') {
          final found = await directory(team.id);
          if (!active()) return;
          try {
            await for (final (id, root) in helper!.recapRoots(team.id, from, active)) {
              (roots[id] ??= <String>{}).add(root);
            }
          } catch (_) {
            gap('${team.name} · ${'Older threads'.t}');
          }
          if (found) continue;
        }
        try {
          final channels = await ws.channels(team.id);
          for (final channel in channels) {
            if (!channel.member || channel.archived || channel.chatId.isEmpty) continue;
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
      final held = n.shownMessages(c.id);
      // Discord's directory knows the last message date in private chats.
      // Slack's channel date says nothing about replies to older threads.
      if (helper?.id == 'discord' &&
          !c.id.startsWith('guild:') &&
          c.date.millisecondsSinceEpoch > 0 &&
          c.date.isBefore(from) &&
          !held.any((m) => _inside(m.date))) {
        continue;
      }
      check(label);
      final messages = <String, InboxMessage>{};
      void take(InboxMessage m) {
        if (_inside(m.date) && !m.event && m.state != 'failed' && m.state != 'sending') messages[m.id] = m;
      }

      for (final m in held) {
        take(m);
      }
      try {
        if (helper != null) {
          final parents = roots[c.id] ?? <String>{};
          if (n.id == 'slack') {
            for (final m in held) {
              if (m.thread != null && _inside(m.date)) parents.add(m.thread!);
              if (m.lastReply != null && !m.lastReply!.isBefore(from)) parents.add(m.id);
            }
          }
          await for (final m in helper.recapHistory(c.id, from, parents, active)) {
            take(m);
          }
        } else {
          // Other services expose their own paging through the normal read-only loader.
          await n.load(c.id);
          final seen = <String>{};
          while (active()) {
            final rows = n.shownMessages(c.id);
            for (final m in rows) {
              take(m);
            }
            if (rows.isEmpty || rows.first.date.isBefore(from) || !seen.add(rows.first.id)) break;
            if (!await _ready() || !active()) return;
            await n.load(c.id, older: true);
          }
          if (messages.isEmpty && _inside(c.date)) gap(label);
        }
      } catch (_) {
        gap(label);
      }
      if (!active()) return;
      if (!allowed(c)) continue;
      final deleted = n.localList('deleted_msg_${c.id}');
      final groups = <String?, List<InboxMessage>>{};
      for (final m in messages.values) {
        if (!m.mine && m.senderId.isNotEmpty && n.isBlocked(m.senderId)) continue;
        if (deleted.contains(m.id) || (helper?.messageDeleted(c.id, m.id) ?? false)) continue;
        (groups[m.thread] ??= []).add(m);
      }
      for (final entry in groups.entries) {
        final rows = entry.value
          ..sort((a, b) {
            final byTime = a.date.compareTo(b.date);
            return byTime == 0 ? a.id.compareTo(b.id) : byTime;
          });
        final lines = <TldrLine>[
          for (final m in rows)
            if (TldrDay._netWords(m) case final text when text.isNotEmpty)
              (
                at: m.date,
                mine: m.mine,
                who: m.mine
                    ? 'You'.t
                    : m.sender.isNotEmpty
                    ? m.sender
                    : c.group
                    ? m.senderId
                    : c.title,
                text: text,
              ),
        ];
        if (lines.isEmpty) continue;
        final root = entry.key;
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
