part of 'tldr_dashboard.dart';

/// The launcher receives only small display records and opaque destinations.
/// Destinations are rebuilt against current dashboard permissions on every tap.
/// No conversation seeds, login tokens, transcripts or files go into intents.
class HomeWidgets with WidgetsBindingObserver {
  HomeWidgets(this.app) {
    WidgetsBinding.instance.addObserver(this);
    _identity.addListener(_accountChanged);
    HiddenChats.instance.addListener(_visibilityChanged);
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
    final sheet = await _launcher(day, kinds);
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
      final boot = core.tileBoot(
        installed: _installed.isNotEmpty, locked: AppLock.instance.locked, previews: _previews, active: _day != null,
      );
      if (!boot.load) {
        if (boot.clear) clear();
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

  void _visibilityChanged() {
    // Revoke in-flight snapshots as well as the copy held by the launcher.
    if (_day == null) return;
    clear();
    if (!_locked) unawaited(refresh());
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
      Duration(milliseconds: core.panelHomeDelay(immediate)),
      () {
        _timer = null;
        _dirty = true;
        unawaited(_pump());
      },
    );
  }

  core.HomeAccess get _access => (
    owner: FollowedTopics.owner,
    generation: _generation,
    locked: AppLock.instance.locked,
    previews: _previews && !_disposed && _owner == FollowedTopics.owner,
  );

  Future<void> _send(String? data, [core.HomeAccess? access]) => _writes = _writes.then((_) async {
    if (access != null && !core.homeCurrent(access, _access)) return;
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
        final access = _access;
        if (!core.tileReady(day.reading, core.homeCurrent(access, _access))) continue;
        final sheet = await _launcher(day, _installed);
        if (day != _day || !core.homeCurrent(access, _access)) continue;
        final data = jsonEncode(sheet.data);
        if (data == _last) continue;
        _last = data;
        await _send(
          jsonEncode({
            ...sheet.data,
            'generatedAt': DateTime.now().millisecondsSinceEpoch,
          }),
          access,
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
    HiddenChats.instance.removeListener(_visibilityChanged);
    app.removeListener(_preferencesChanged);
    unawaited(_placements.cancel());
    clear();
  }

  Future<void> open(String id, BuildContext? Function() current) async {
    // Cold start: allow the local inbox to hydrate, but never wait for a
    // network request or take a user to an unrelated chat at the same index.
    final opening = core.tileWait(id);
    final pause = Duration(milliseconds: opening.delay);
    for (var i = 0; i < opening.tries && !_disposed; i++) {
      if (current() == null) {
        await Future<void>.delayed(pause);
        continue;
      }
      if (opening.dashboard) break;
      final day = _day;
      final access = _access;
      if (day != null && core.tileReady(day.reading, core.homeCurrent(access, _access))) {
        final sheet = await _launcher(day, _installed);
        final context = current();
        if (context == null ||
            !context.mounted ||
            _day != day ||
            !core.homeCurrent(access, _access)) {
          return;
        }
        final action = sheet.actions[id];
        if (action != null) {
          action(context);
          return;
        }
      }
      await Future<void>.delayed(pause);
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

/// Supply device data and tap handlers. Rust generates the public rows and the
/// opaque tokens. The token-to-action table never leaves the running app.
Future<({Map<String, Object> data, Map<String, ValueChanged<BuildContext>> actions})> _launcher(
  TldrDay day, Set<String> kinds,
) async {
  final owner = FollowedTopics.owner;
  final fetch = core.tileFetch(kinds.toList(), owner != null);
  final layout = TldrLayout.decode(day.app.choice(TldrLayout.preference, ''));
  final actions = <String, ValueChanged<BuildContext>>{
    'dashboard': _dashboard,
    'messages': (context) => AppShell.maybeOf(context)?.home(),
    'compose': (context) => AppShell.maybeOf(context)?.compose(),
  };
  final handlers = <String, ValueChanged<BuildContext>>{};
  void tap(List<Object?> key, ValueChanged<BuildContext> handler) => handlers[jsonEncode(key)] = handler;
  TldrOptions options(TldrWidget widget) => _tileSlot(layout, widget)?.options ?? const TldrOptions();
  List<DashboardMessage> messages(TldrWidget widget) => DashboardFilter(options(widget), day.now).timeline(day.cards);
  List<DashboardMessage> selected(TldrWidget widget, {TldrKind? unread, String? network}) {
    final rows = messages(widget);
    final indexes = core.tileMessages(
      rows: [for (final m in rows) (kind: m.card.kind.name, missed: m.card.missed, network: m.card.networkId)],
      unread: unread?.name, network: network,
    );
    return [for (final i in indexes) rows[i]];
  }

  void show(BuildContext context, String name, Iterable<DashboardMessage> items) {
    if (items.isEmpty) {
      _dashboard(context);
    } else {
      _showMessages(context, name, items.toList(), const TldrOptions());
    }
  }

  final cards = day.cards;
  final all = day.conversations.toList();
  final sync = PortableSync.instance;
  final spaces = <core.RecapSpace>[];
  final drafts = <core.RecapDraft>[];
  final seen = <String>{};
  final visited = <String>{};
  for (final card in all) {
    tap(['chat', card.sourceId], (context) => openTldrCard(context, card));
    final conversations = <String, VoiceChannel?>{};
    if (card.opens case final VoiceChannel target) {
      for (final space in _draftSpaces(card, target)) {
        conversations['space:${space.chatRoom}:'] = space;
        if (!space.hangout || !seen.add(space.room)) continue;
        spaces.add((room: space.room, name: space.name, source: card.sourceId,
            unread: Voice.instance.unreadIn(space), place: card.circle?.name ?? 'Space'.t));
        tap(['space', space.room], (context) => AppShell.maybeOf(context)?.openSpace(space));
      }
    }
    if (!fetch.drafts) continue;
    if (card.opens case final Conversation thread) {
      if (thread.draft case final text?) {
        drafts.add((source: card.sourceId, space: null, text: text, chat: null, id: null));
      }
      if (thread.groupId case final id?) {
        conversations[Typing.groupChat(id)] = null;
      } else if (core.tileDirect(false, thread.people.length)) {
        conversations[Typing.friendChat(thread.people.single.address)] = null;
      }
    }
    if (!sync.enabled(PortableTopic.drafts)) continue;
    for (final entry in conversations.entries) {
      if (!visited.add(entry.key)) continue;
      final space = entry.value;
      for (final copy in sync.draftsFor(entry.key)) {
        drafts.add((source: card.sourceId, space: space?.name, text: copy.text, chat: entry.key, id: copy.id));
        tap(['draft', entry.key, copy.id], (context) {
          if (!sync.draftsFor(entry.key).contains(copy)) return;
          if (space == null) {
            openTldrCard(context, card, write: copy.text);
          } else {
            ComposerHandoff.put('space:${space.seed}', copy.text);
            AppShell.maybeOf(context)?.openSpace(space);
          }
        });
      }
    }
  }
  for (final kind in TldrKind.values) {
    tap(['unread', kind.name], (context) => show(context, 'Unread'.t,
        selected(TldrWidget.unread, unread: kind)));
  }
  final rooms = <core.RecapRoom>[];
  if (fetch.lounge) {
    for (final room in _liveRooms(day, includeEmpty: true)) {
      rooms.add((id: room.id, name: room.title, people: room.people.toList()));
      tap(['voice', room.id], room.join);
    }
  }
  final later = <core.RecapLater>[];
  if (fetch.next) {
    final scheduled = Scheduled.instance.all;
    final shown = core.tileSchedule([for (final m in scheduled) (stuck: m.stuck, included: day.includes(m))]);
    for (final i in shown) {
      final m = scheduled[i];
      later.add((id: m.id, who: m.who, text: m.text, at: m.when.millisecondsSinceEpoch));
      tap(['schedule', m.id], (context) => showScheduledMessage(context, m));
    }
  }
  final networks = <core.RecapNetwork>[];
  if (fetch.networks) {
    final available = Inbox.instance.networks.toList();
    final choices = core.tileNetworks(
      [for (final n in available) (id: n.id, enabled: n.enabled, soon: n.soon)],
      [for (final c in all) c.networkId],
    );
    final ready = {for (final i in choices.ready) available[i].id: available[i]};
    for (final id in choices.ids) {
      final network = ready[id];
      final name = network?.name ?? (id == 'uplink' ? 'Uplink' : 'Texts');
      networks.add((id: id, name: name));
      tap(['network', id], (context) {
        if (network != null) {
          ConversationsScreen.wantTab.value = inboxTab(network);
        } else {
          show(context, name, selected(TldrWidget.recent, network: id));
        }
      });
    }
  }

  void event(DashboardMessage item) {
    tap(['event', _chatOf(item), item.event.id, item.event.line.at.millisecondsSinceEpoch], (context) => _openEvent(context, item));
  }
  for (final c in cards) {
    for (final e in c.messages) {
      event((card: c, event: e));
    }
  }
  final reminders = <core.RecapReminder>[];
  if (fetch.followups) {
    for (final entry in _followUpMessages(day, messages(TldrWidget.followUps), options(TldrWidget.followUps))) {
      final item = entry.m;
      event(item);
      reminders.add((chat: _chatOf(item), message: item.event.id!, at: entry.at.millisecondsSinceEpoch));
    }
  }
  final changes = <core.RecapChanged>[];
  if (fetch.changes) {
    final store = FollowedTopics(day.app);
    final followed = store.all;
    final topics = [for (final i in core.panelChanges([for (final t in followed) t.change != null])) followed[i]];
    final allowed = <(String, String, String), String>{};
    for (final item in messages(TldrWidget.planChanges)) {
      final id = item.event.id;
      if (id == null) continue;
      if (item.event.space case final space?) {
        allowed[('space', space.chatRoom, id)] = _chatOf(item);
      } else if (item.card.opens case final InboxChat c) {
        allowed[(c.network, c.id, id)] = _chatOf(item);
      } else if (item.card.opens case final Conversation c) {
        allowed[('text', '${c.id}', id)] = _chatOf(item);
      }
    }
    String? source(TopicRef ref) => allowed[(ref.provider, ref.chat, ref.message)];
    final live = await store.resolveAll([for (final topic in topics) for (final ref in topic.refs) if (source(ref) != null) ref]);
    for (final topic in topics) {
      final resolved = {for (final ref in topic.refs) ref.version: live[ref.id]?.ref};
      final before = resolved[topic.change!.earlier], after = resolved[topic.change!.later];
      if (!core.tileVersions(
        active: store.active, before: before?.version, after: after?.version,
        earlier: topic.change!.earlier, later: topic.change!.later,
      )) {
        continue;
      }
      if (before == null || after == null) continue;
      changes.add((topic: topic.name, version: after.version, firstChat: source(before)!, firstId: before.message,
          lastChat: source(after)!, lastId: after.message));
      tap(['change', after.version], (context) {
        if (store.active && store.named(topic.name)?.change == topic.change) {
          openFollowedTopics(context, store: store, name: topic.name);
        }
      });
    }
  }
  final calls = <core.RecapCall>[];
  if (fetch.rewind) {
    final kept = CallRecorder.instance.kept;
    final rows = core.panelRecordings([
      for (final r in kept) r.mixedFrom == null && TopicSource.transcriptReader(r) != null ? r.at.microsecondsSinceEpoch : null,
    ]);
    for (final i in rows) {
      final r = kept[i];
      final transcript = await CallScribe.instance.readSaved(r);
      final resolve = TopicSource.transcriptReader(r);
      if (transcript == null || resolve == null || !CallRecorder.instance.kept.contains(r)) continue;
      final lines = _tileRows(transcript.lines, (l) => resolve(l) != null);
      if (lines.isEmpty) continue;
      final marker = r.markers.firstOrNull;
      calls.add((id: r.id, name: r.space, at: r.at.millisecondsSinceEpoch, seconds: r.seconds,
          mark: marker == null ? null : (marker * 1000).round(),
          lines: [for (final l in lines) (start: l.start.inMilliseconds, end: l.end.inMilliseconds, who: l.who, text: l.text)]));
      for (final line in lines) {
        tap(['call', r.id, line.start.inMilliseconds], (context) {
          if (_tileCanPlay(owner, r)) {
            showRecordingPlayback(context, r, start: line.start);
          }
        });
      }
      break;
    }
  }
  if (!core.tilePublish(
    sameOwner: owner == FollowedTopics.owner, locked: AppLock.instance.locked, previews: day.app.flag('notif_preview'),
  )) {
    return (data: <String, Object>{}, actions: <String, ValueChanged<BuildContext>>{});
  }
  final now = day.now;
  final quiet = core.tileQuiet([for (final c in all) cards.contains(c)]);
  final sheet = core.recapSheet((
    owner: owner, now: now.millisecondsSinceEpoch, offset: now.timeZoneOffset.inMilliseconds, layout: layout.encode(),
    kinds: kinds.toList(), cards: [for (final c in cards) c.inCore(summary: day.cachedSummary(c))],
    quiet: [for (final i in quiet) all[i].inCore()], drafts: drafts, spaces: spaces, rooms: rooms,
    later: later, reminders: reminders, changes: changes, calls: calls, networks: networks,
    scheduled: 'Scheduled message'.t, thread: 'Open thread'.t,
  ));
  for (final entry in (jsonDecode(sheet.actions) as Map<String, dynamic>).entries) {
    if (handlers[jsonEncode(entry.value)] case final handler?) actions[entry.key] = handler;
  }
  return (data: (jsonDecode(sheet.data) as Map).cast<String, Object>(), actions: actions);
}
