part of 'tldr_dashboard.dart';

/// The launcher receives only small display records and opaque destinations.
/// Destinations are rebuilt against current dashboard permissions on every tap.
/// No conversation seeds, login tokens, transcripts or files go into intents.
class HomeWidgets with WidgetsBindingObserver {
  HomeWidgets(this.app) {
    WidgetsBinding.instance.addObserver(this);
    _identity.addListener(_accountChanged);
    app.addListener(_preferencesChanged);
    _placements = Sms.instance.widgetsChanged.stream.listen(
      (_) => unawaited(refresh()),
    );
  }

  @visibleForTesting
  static Future<Map<String, Object>> snapshot(
    TldrDay day,
    Set<String> kinds, {
    Map<String, ValueChanged<BuildContext>>? actions,
  }) async {
    final sheet = _WidgetSheet(day, kinds);
    await sheet.collect();
    actions?.addAll(sheet.actions);
    return sheet.data;
  }

  static const _channel = MethodChannel('ghost_messaging/sms');
  final AppState app;
  final _identity = FollowedTopics.accounts;
  final _other = Listenable.merge([
    Scheduled.instance,
    PortableSync.instance,
    Snoozed.instance,
    Voice.instance,
    CallRecorder.instance,
    CallScribe.instance,
    Inbox.instance.switches,
  ]);
  late final StreamSubscription<void> _placements;
  late bool _previews = app.flag('notif_preview');
  bool _locked = AppLock.instance.locked;
  String? _owner = FollowedTopics.owner;
  TldrDay? _day;
  Set<String> _installed = {};
  Timer? _timer;
  bool _dirty = false, _running = false, _disposed = false;
  int _generation = 0;
  String? _last;
  Future<void> _writes = Future.value();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && _day != null) {
      _schedule(immediate: true);
    }
  }

  Future<void> refresh() async {
    if (_disposed) return;
    final generation = ++_generation;
    try {
      final installed = await _channel.invokeListMethod<String>(
        'homeWidgetKinds',
      );
      if (_disposed || generation != _generation) return;
      _installed = installed?.toSet() ?? {};
      _last = null;
      if (_installed.isEmpty || AppLock.instance.locked || !_previews) {
        if (_day != null || _installed.isNotEmpty) clear();
        return;
      }
      if (_day == null) {
        final day = TldrDay(app: app, cacheOnly: true);
        _day = day;
        day.addListener(_schedule);
        _other.addListener(_schedule);
        app.addListener(_schedule);
        day.start();
      }
      _schedule(immediate: true);
    } on PlatformException {
      // A launcher must never block the phone UI.
    } on MissingPluginException {
      // A host without the Android launcher plugin.
    }
  }

  void _preferencesChanged() {
    final previews = app.flag('notif_preview');
    if (previews == _previews) return;
    _previews = previews;
    if (previews) {
      unawaited(refresh());
    } else {
      clear();
    }
  }

  void _accountChanged() {
    final next = FollowedTopics.owner;
    final locked = AppLock.instance.locked;
    if (_owner == next && _locked == locked) return;
    _owner = next;
    _locked = locked;
    clear();
    if (!locked) unawaited(refresh());
  }

  void _schedule({bool immediate = false}) {
    if (_disposed || _day == null) return;
    if (immediate) {
      _timer?.cancel();
      _timer = null;
    }
    _timer ??= Timer(
      immediate ? Duration.zero : const Duration(milliseconds: 650),
      () {
        _timer = null;
        _dirty = true;
        unawaited(_pump());
      },
    );
  }

  Future<void> _send(String? data) => _writes = _writes.then((_) async {
    try {
      await _channel.invokeMethod<void>('homeWidgetData', data);
    } on PlatformException {
      _last = null;
    } on MissingPluginException {
      _last = null;
    }
  });

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (_dirty && !_disposed && _day != null) {
        _dirty = false;
        final day = _day!;
        final generation = _generation;
        if (day.reading || AppLock.instance.locked || !_previews) continue;
        final sheet = _WidgetSheet(day, _installed);
        await sheet.collect();
        if (_disposed ||
            generation != _generation ||
            day != _day ||
            _owner != FollowedTopics.owner ||
            AppLock.instance.locked) {
          continue;
        }
        final data = jsonEncode(sheet.data);
        if (data == _last) continue;
        _last = data;
        await _send(
          jsonEncode({
            ...sheet.data,
            'generatedAt': DateTime.now().millisecondsSinceEpoch,
          }),
        );
      }
    } catch (error) {
      // No chat content in diagnostics. A failed read must not retain revoked data.
      debugPrint('Home widget refresh failed (${error.runtimeType})');
      _last = null;
      await _send(null);
    } finally {
      _running = false;
    }
  }

  void clear() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    _dirty = false;
    if (_day != null) {
      _day!.removeListener(_schedule);
      _other.removeListener(_schedule);
      app.removeListener(_schedule);
      _day!.dispose();
      _day = null;
    }
    _last = null;
    unawaited(_send(null));
  }

  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _identity.removeListener(_accountChanged);
    app.removeListener(_preferencesChanged);
    unawaited(_placements.cancel());
    clear();
  }

  Future<void> open(String id, BuildContext? Function() current) async {
    // Cold start: allow the local inbox to hydrate, but never wait for a
    // network request or take a user to an unrelated chat at the same index.
    for (var i = 0; i < 20 && !_disposed; i++) {
      if (current() == null) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        continue;
      }
      if (id == 'dashboard') break;
      final day = _day;
      if (day != null && !day.reading && !AppLock.instance.locked) {
        final sheet = _WidgetSheet(day, _installed);
        await sheet.collect();
        final context = current();
        if (context == null ||
            !context.mounted ||
            _day != day ||
            _owner != FollowedTopics.owner ||
            AppLock.instance.locked) {
          return;
        }
        final action = sheet.actions[id];
        if (action != null) {
          action(context);
          return;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    final context = current();
    if (context != null && context.mounted && !AppLock.instance.locked) {
      _dashboard(context);
    }
  }
}

void _dashboard(BuildContext context) => AppShell.maybeOf(context)?.show(
  const TldrDashboard(key: ValueKey('tldr-dashboard'), standalone: true),
  showing: 'tldr',
);

String _shortWidgetText(String text, [int max = 160]) => String.fromCharCodes(
  text.trim().runes.take(max),
).replaceAll(RegExp(r'\s+'), ' ');

class _WidgetSheet {
  _WidgetSheet(this.day, this.kinds);
  final TldrDay day;
  final Set<String> kinds;
  final data = <String, Object>{};
  final actions = <String, ValueChanged<BuildContext>>{};
  final owner = FollowedTopics.owner;
  late final layout = TldrLayout.decode(
    day.app.choice(TldrLayout.preference, ''),
    fallback: TldrLayout.daily,
  );
  TldrOptions options(TldrWidget widget) =>
      layout.slots.where((s) => s.id == widget).firstOrNull?.options ??
      const TldrOptions();
  DashboardFilter filter(TldrWidget widget) =>
      DashboardFilter(options(widget), day.now);
  List<DashboardMessage> messages(TldrWidget widget) =>
      filter(widget).timeline(day.cards);

  String destination(Object key, ValueChanged<BuildContext> callback) {
    final token = sha256
        .convert(utf8.encode(jsonEncode([owner, key])))
        .toString();
    actions[token] = callback;
    return token;
  }

  Map<String, Object> row(
    String name,
    String text,
    String tap, {
    String network = '',
    String? photo,
    DateTime? at,
    int count = 0,
  }) => {
    'name': _shortWidgetText(name, 64),
    'text': _shortWidgetText(text),
    'tap': tap,
    if (network.isNotEmpty) 'network': _shortWidgetText(network, 48),
    // Only Android contacts are opened by ContentResolver. A remote avatar
    // or attachment URI from a bridge must not grant filesystem access.
    if (photo != null && photo.startsWith('content://com.android.contacts/'))
      'photo': _shortWidgetText(photo, 256),
    if (at != null) 'at': at.millisecondsSinceEpoch,
    if (count > 0) 'count': count,
  };

  Map<String, Object> chat(
    TldrCard card, {
    String? text,
    String? tap,
    DateTime? at,
  }) {
    final source = card.opens;
    return {
      ...row(
        card.title,
        text ??
            card.lines.lastOrNull?.text ??
            (source is InboxChat ? source.snippet : ''),
        tap ??
            destination([
              'chat',
              card.sourceId,
            ], (context) => openTldrCard(context, card)),
        network: card.networkId,
        at: at ?? card.last,
        count: card.unread,
        photo: source is Conversation && card.people.length == 1
            ? card.people.first.photo
            : null,
      ),
      if (source is Conversation) 'thread': source.id,
      'kind': card.kind.name,
    };
  }

  Map<String, Object> event(DashboardMessage m, {DateTime? at}) => {
    ...chat(
      m.card,
      text: m.event.line.text,
      at: at ?? m.event.line.at,
      tap: destination([
        'event',
        _chatOf(m),
        m.event.id,
        m.event.line.at.millisecondsSinceEpoch,
      ], (context) => _openEvent(context, m)),
    ),
    'name': _shortWidgetText(visualTitle(m), 64),
    'who': _shortWidgetText(m.event.line.who, 40),
  };

  Future<void> collect() async {
    actions['dashboard'] = _dashboard;
    actions['messages'] = (context) => AppShell.maybeOf(context)?.home();
    actions['compose'] = (context) => AppShell.maybeOf(context)?.compose();
    final all = day.conversations.toList()
      ..sort((a, b) => b.last.compareTo(a.last));
    final unread = all.where((c) => c.missed).toList();
    final recent = all.where((c) => c.last.millisecondsSinceEpoch > 0);
    if (kinds.contains('unread')) {
      data['localUnread'] = [
        for (final c in all)
          if (c.opens case final Conversation thread)
            {
              'thread': thread.id,
              'name': c.kind.name,
              'count': c.missed ? 1 : 0,
            },
      ];
      data['unread'] = [
        for (final k in [TldrKind.dm, TldrKind.chat, TldrKind.circle])
          row(
            k.name,
            '',
            destination(['unread', k.name], (context) {
              final items = messages(
                TldrWidget.unread,
              ).where((m) => m.card.kind == k && m.card.missed).toList();
              if (items.isEmpty) {
                _dashboard(context);
                return;
              }
              _showMessages(context, 'Unread'.t, items, const TldrOptions());
            }),
            count: unread.where((c) => c.kind == k).length,
          ),
      ];
    }
    if (kinds.contains('chats')) {
      data['chats'] = recent.take(12).map(chat).toList();
    }
    if (kinds.contains('people')) {
      final favorites = filter(TldrWidget.favorites);
      final pinned = all
          .where(favorites.accepts)
          .where(
            (c) =>
                favorites.options.sources.isNotEmpty ||
                switch (c.opens) {
                  final Conversation t => t.pinned,
                  final InboxChat t => c.network?.isPinned(t) ?? t.pinned,
                  _ => false,
                },
          );
      data['people'] = (pinned.isEmpty ? recent : pinned)
          .take(5)
          .map(chat)
          .toList();
    }
    if (kinds.contains('brief')) {
      final cards = day.cards
          .where(filter(TldrWidget.brief).accepts)
          .where((c) => c.missed && c.lines.isNotEmpty)
          .toList();
      data['brief'] = [
        for (final c in cards.take(3))
          {
            ...chat(c, text: day.cachedSummary(c) ?? c.lines.last.text),
            'count': c.count,
          },
      ];
    }
    if (kinds.contains('replies')) {
      data['replies'] = needsReply(
        messages(TldrWidget.needsReply),
      ).take(12).map(event).toList();
    }
    if (kinds.contains('mentions')) {
      data['mentions'] = [
        for (final run in mentionRuns(
          messages(TldrWidget.buriedMentions),
        ).take(8))
          {...event(run.chat[run.index]), 'depth': run.index},
      ];
    }
    if (kinds.contains('drafts')) {
      data['drafts'] = _drafts(all).take(10).toList();
    }
    if (kinds.contains('lounge')) {
      final rooms = _liveRooms(day, includeEmpty: true).toList()
        ..sort((a, b) => b.people.length.compareTo(a.people.length));
      data['lounge'] = [
        for (final room in rooms.take(64))
          {
            ...row(
              room.title,
              '',
              destination(['voice', room.id], room.join),
              count: room.people.length,
            ),
            'members': room.people
                .take(3)
                .map((p) => _shortWidgetText(p, 32))
                .toList(),
          },
      ];
    }
    if (kinds.contains('space') || kinds.contains('map')) _spaces(all);
    if (kinds.contains('followups')) {
      final followups = _followUpMessages(
        day,
        messages(TldrWidget.followUps),
        options(TldrWidget.followUps),
      );
      data['followups'] = [
        for (final entry in followups.take(8)) event(entry.m, at: entry.at),
      ];
    }
    if (kinds.contains('next')) {
      final now = day.now;
      final plans = <Map<String, Object>>[];
      final seen = <(String, DateTime)>{};
      for (final m in messages(TldrWidget.upcoming)) {
        final line = m.event.line;
        final at = chatPlanTime(line.text, line.at);
        if (at != null && at.isAfter(now) && seen.add((_chatOf(m), at))) {
          plans.add(event(m, at: at));
        }
      }
      for (final m in Scheduled.instance.all) {
        if (m.stuck || !m.when.isAfter(now) || !day.includes(m)) continue;
        plans.add(
          row(
            m.who.isEmpty ? 'Scheduled message'.t : m.who,
            m.text,
            destination([
              'schedule',
              m.id,
            ], (context) => showScheduledMessage(context, m)),
            at: m.when,
          ),
        );
      }
      plans.sort((a, b) => (a['at'] as int).compareTo(b['at'] as int));
      data['next'] = plans.take(6).toList();
    }
    if (kinds.contains('networks')) {
      final networks = {
        for (final n in Inbox.instance.networks)
          if (n.enabled && !n.soon) n.id: n,
      };
      data['networks'] = [
        for (final id in {
          'uplink',
          ...networks.keys,
          if (all.any((c) => c.networkId == 'text')) 'text',
        })
          row(
            networks[id]?.name ?? (id == 'uplink' ? 'Uplink' : 'Texts'),
            '',
            destination(['network', id], (context) {
              final network = networks[id];
              if (network != null) {
                ConversationsScreen.wantTab.value = inboxTab(network);
              } else {
                final items = messages(
                  TldrWidget.recent,
                ).where((m) => m.card.networkId == id).toList();
                if (items.isEmpty) {
                  _dashboard(context);
                  return;
                }
                _showMessages(
                  context,
                  id == 'uplink' ? 'Uplink' : 'Texts',
                  items,
                  const TldrOptions(),
                );
              }
            }),
            network: id,
            count: unread.where((c) => c.networkId == id).length,
          ),
      ];
    }
    if (kinds.contains('changes')) data['changes'] = await _changes();
    if (kinds.contains('rewind')) data['rewind'] = await _rewind();
  }

  Iterable<Map<String, Object>> _drafts(List<TldrCard> cards) sync* {
    final sync = PortableSync.instance;
    final visited = <String>{};
    for (final card in cards.where(filter(TldrWidget.drafts).accepts)) {
      final thread = card.opens is Conversation
          ? card.opens as Conversation
          : null;
      final saved = thread?.draft;
      if (saved != null && saved.trim().isNotEmpty) {
        yield chat(card, text: saved);
      }
      if (!sync.enabled(PortableTopic.drafts)) continue;
      final conversations = <String, VoiceChannel?>{};
      if (thread != null) {
        if (thread.groupId case final id?) {
          conversations[Typing.groupChat(id)] = null;
        } else if (thread.people.length == 1) {
          conversations[Typing.friendChat(thread.people.single.address)] = null;
        }
      }
      if (card.opens case final VoiceChannel target) {
        for (final space in card.circle?.channels ?? [target]) {
          if (Voice.instance.archived(space) ||
              Snoozed.instance.hides(Snoozed.space(space.room)) ||
              space.blend && Circles.instance.blends.outOf(space.seed)) {
            continue;
          }
          conversations['space:${space.chatRoom}:'] = space;
        }
      }
      for (final entry in conversations.entries) {
        if (!visited.add(entry.key)) continue;
        for (final copy in sync.draftsFor(entry.key)) {
          if (copy.text == saved) continue;
          final space = entry.value;
          final tap = destination(['draft', entry.key, copy.id], (context) {
            if (!sync.draftsFor(entry.key).contains(copy)) return;
            if (space != null) {
              ComposerHandoff.put('space:${space.seed}', copy.text);
              AppShell.maybeOf(context)?.openSpace(space);
            } else {
              openTldrCard(context, card, write: copy.text);
            }
          });
          yield {
            ...chat(card, text: copy.text, tap: tap),
            if (space != null) 'name': _shortWidgetText(space.name, 64),
          };
        }
      }
    }
  }

  void _spaces(List<TldrCard> all) {
    final rows = <Map<String, Object>>[];
    final map = <Map<String, Object>>[];
    final seen = <String>{};
    for (final c in all) {
      if (c.opens case final VoiceChannel target) {
        for (final space in c.circle?.channels ?? [target]) {
          if (!space.hangout ||
              Voice.instance.archived(space) ||
              Snoozed.instance.hides(Snoozed.space(space.room)) ||
              space.blend && Circles.instance.blends.outOf(space.seed) ||
              !seen.add(space.room)) {
            continue;
          }
          final lines = c.events
              .where(
                (e) =>
                    e.space?.room == space.room ||
                    e.space == null && target.room == space.room,
              )
              .map((e) => e.line)
              .toList();
          final targetId = destination([
            'space',
            space.room,
          ], (context) => AppShell.maybeOf(context)?.openSpace(space));
          final record = {
            ...row(
              space.name,
              c.circle?.name ?? 'Space'.t,
              targetId,
              count: Voice.instance.unreadIn(space),
              at: lines.lastOrNull?.at,
            ),
            'lines': [
              for (final l in lines.reversed.take(2))
                {
                  'name': _shortWidgetText(l.who, 32),
                  'text': _shortWidgetText(l.text, 88),
                },
            ],
          };
          rows.add(record);
          if (kinds.contains('map') && lines.isNotEmpty) {
            map.add({
              ...record,
              ..._plot(lines, c.circle == null ? day.cachedSummary(c) : null),
            });
          }
        }
      } else if (kinds.contains('map') && c.lines.isNotEmpty) {
        map.add({...chat(c), ..._plot(c.lines, day.cachedSummary(c))});
      }
    }
    rows.sort(
      (a, b) => ((b['at'] as int?) ?? 0).compareTo((a['at'] as int?) ?? 0),
    );
    if (kinds.contains('space')) data['space'] = rows.take(64).toList();
    if (kinds.contains('map')) data['map'] = map.take(48).toList();
  }

  Map<String, Object> _plot(List<TldrLine> lines, String? summary) {
    final slice = lines.reversed.take(32).toList().reversed;
    return {
      'summary': _shortWidgetText(summary ?? lines.last.text),
      'from': slice.first.at.millisecondsSinceEpoch,
      'bars': [
        for (final line in slice)
          [
            line.text.length.clamp(1, 160),
            line.mine ? 0 : 1 + line.who.hashCode.abs() % 3,
          ],
      ],
    };
  }

  Future<List<Map<String, Object>>> _changes() async {
    final store = FollowedTopics(day.app);
    final topics = store.all.where((t) => t.change != null).take(12).toList();
    if (!store.active || topics.isEmpty) return [];
    final allowed = <(String, String, String)>{};
    for (final m in messages(TldrWidget.planChanges)) {
      final id = m.event.id;
      if (id == null) continue;
      if (m.event.space case final s?) {
        allowed.add(('space', s.chatRoom, id));
      } else if (m.card.opens case final InboxChat c) {
        allowed.add((c.network, c.id, id));
      } else if (m.card.opens case final Conversation c) {
        allowed.add(('text', '${c.id}', id));
      }
    }
    final sources = await store.resolveAll([
      for (final t in topics)
        for (final r in t.refs)
          if (allowed.contains((r.provider, r.chat, r.message))) r,
    ]);
    final result = <Map<String, Object>>[];
    for (final topic in topics) {
      final valid = {
        for (final ref in topic.refs) ref.version: ?sources[ref.id],
      };
      final before = valid[topic.change!.earlier],
          after = valid[topic.change!.later];
      if (before == null || after == null || !store.active) continue;
      final tap = destination(['change', after.ref.version], (context) {
        if (store.active && store.named(topic.name)?.change == topic.change) {
          openFollowedTopics(context, store: store, name: topic.name);
        }
      });
      result.add({
        ...row(
          topic.name,
          after.words,
          tap,
          at: DateTime.fromMillisecondsSinceEpoch(after.ref.at),
        ),
        'before': _shortWidgetText(before.words),
        'who': _shortWidgetText(after.author, 32),
      });
    }
    return result;
  }

  Future<List<Map<String, Object>>> _rewind() async {
    // Playback of an existing transcript does not require recording support.
    if (owner == null) return [];
    final kept =
        CallRecorder.instance.kept
            .where(
              (r) =>
                  r.mixedFrom == null &&
                  TopicSource.transcriptReader(r) != null,
            )
            .toList()
          ..sort((a, b) => b.at.compareTo(a.at));
    for (final r in kept.take(6)) {
      final transcript = await CallScribe.instance.readSaved(r);
      final resolve = TopicSource.transcriptReader(r);
      if (transcript == null ||
          resolve == null ||
          !CallRecorder.instance.kept.contains(r)) {
        continue;
      }
      final lines = transcript.lines.where((l) => resolve(l) != null).toList();
      if (lines.isEmpty) continue;
      final marker = r.markers.firstOrNull;
      final line = marker == null
          ? lines.last
          : speakingAt(
                  lines,
                  Duration(milliseconds: (marker * 1000).round()),
                ) ??
                lines.last;
      final tap = destination(['call', r.id, line.start.inMilliseconds], (
        context,
      ) {
        if (FollowedTopics.owner == owner &&
            CallRecorder.instance.kept.contains(r) &&
            TopicSource.transcriptReader(r) != null) {
          showRecordingPlayback(context, r, start: line.start);
        }
      });
      return [
        {
          ...row(r.space, line.text, tap, at: r.at),
          'who': _shortWidgetText(line.who, 32),
          'offset': line.start.inSeconds,
          'seconds': r.seconds,
          'levels': [
            for (var i = 0; i < 40; i++)
              lines
                  .where(
                    (l) =>
                        l.end.inMilliseconds > i * r.seconds * 25 &&
                        l.start.inMilliseconds < (i + 1) * r.seconds * 25,
                  )
                  .length,
          ],
        },
      ];
    }
    return [];
  }
}
