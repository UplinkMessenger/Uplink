part of 'tldr_dashboard.dart';

String _chatOf(DashboardMessage m) => m.event.space == null ? m.card.sourceId : Snoozed.space(m.event.space!.room);

void _openEvent(BuildContext context, DashboardMessage m, {String? draft}) {
  final c = m.card;
  final id = m.event.id;
  final shell = AppShell.maybeOf(context);
  if (c.opens case final InboxChat chat when c.network != null) {
    if (c.message != null) {
      openInboxChat(context, c.network!, chat, message: id, root: id == null ? c.message?.thread : m.event.thread, response: draft);
      return;
    }
    final page = InboxChatScreen(network: c.network!, chatId: chat.id, fallback: chat, showMessage: id, draft: draft);
    if (shell != null) {
      shell.show(page, showing: c.sourceId);
    } else {
      push<void>(context, (_) => page);
    }
    return;
  }
  if (id != null) Snoozed.instance.showOnOpen(_chatOf(m), id);
  if (m.event.space case final space?) {
    if (draft != null) ComposerHandoff.put('space:${space.seed}', draft);
    shell?.openSpace(space);
  } else {
    openTldrCard(context, c, write: draft);
  }
}

typedef _LiveRoom = ({String id, String title, List<String> people, bool streaming, ValueChanged<BuildContext> join});

/// All that is drawn of [rooms].
List<Object?> _drawnOf(List<_LiveRoom> rooms) => [
  for (final r in rooms) ...[r.id, r.title, r.streaming, r.people.length, ...r.people],
];

Iterable<({AccountHelper helper, String id, String name})> _voiceServers(TldrDay day) sync* {
  if (day.scope?.isCircle == true) return;
  for (final helper in Inbox.instance.ready.whereType<AccountHelper>()) {
    if (!helper.hasVoiceChannels) continue;
    for (final ws in helper.workspaces) {
      if (ws.mutedNow || !helper.synced(ws.id) || day.scope != null && day.scope!.key != ws.key) continue;
      yield (helper: helper, id: ws.id, name: ws.name);
    }
  }
}

Iterable<_LiveRoom> _liveRooms(TldrDay day, {bool includeEmpty = false}) sync* {
  final voice = Voice.instance;
  final seen = <String>{};
  _LiveRoom? uplink(VoiceChannel channel, String title, ValueChanged<BuildContext> open) {
    if (!channel.hasVoice ||
        voice.archived(channel) ||
        channel.blend && Circles.instance.blends.outOf(channel.seed) ||
        Snoozed.instance.hides(Snoozed.space(channel.room)) ||
        !day.shown((id: channel.room, name: channel.name, dm: false)) ||
        !seen.add(channel.room)) {
      return null;
    }
    final here = voice.session?.channel.room == channel.room;
    final ids = (here ? ['me', ...voice.session!.members.keys] : voice.inChannel(channel))
        .where((id) => !Buddies.instance.isBlocked(id))
        .toList();
    if (ids.isEmpty && !includeEmpty) return null;
    return (
      id: Snoozed.space(channel.room),
      title: title,
      people: [for (final id in ids) id == 'me' || id == voice.me ? 'You'.t : voice.nameOf(id)],
      streaming: ids.any((id) => voice.pictureOf(channel, id).screen),
      join: open,
    );
  }

  if (day.scope == null || day.scope!.isCircle) {
    for (final circle in Circles.instance.all) {
      if (day.scope != null && circle.seed != day.scope!.id) continue;
      for (final space in circle.spaces) {
        final channel = circle.channelOf(space);
        final room = uplink(
          channel,
          '${circle.name} · ${channel.name}',
          (ctx) => pressCircleSpace(ctx, CircleSpaceView(space: space, channel: channel), wide: true),
        );
        if (room != null) yield room;
      }
    }
    if (day.scope == null) {
      for (final channel in voice.channels.where((c) => c.circle == null)) {
        final room = uplink(channel, channel.name, (ctx) => AppShell.maybeOf(ctx)?.openSpace(channel));
        if (room != null) yield room;
      }
    }
  }
  for (final (:helper, :id, :name) in _voiceServers(day)) {
    for (final channel in helper.voiceChannels(id)) {
      if (!channel.canConnect || !day.shown((id: channel.id, name: channel.name, dm: false))) continue;
      final people = channel.people.where((p) => !helper.isBlocked(p.id)).toList();
      if (people.isEmpty && !includeEmpty) continue;
      yield (
        id: 'inbox:${helper.id}:$id:${channel.id}',
        title: '$name · ${channel.name}',
        people: people.map((p) => p.name).toList(),
        streaming: people.any((p) => p.streaming),
        join: (ctx) => joinDiscordVoice(ctx, helper, id, channel),
      );
    }
  }
}

class _Live extends StatefulWidget {
  const _Live(this.day, this.editing);
  final TldrDay day;
  final bool editing;
  @override
  State<_Live> createState() => _LiveState();
}

class _LiveState extends State<_Live> {
  final requested = <String>{};
  final updates = Listenable.merge([Voice.instance, Inbox.instance.changes, Circles.instance, Buddies.instance, Snoozed.instance]);
  static final _quiet = Listenable.merge(const []);

  /// The rooms as they last were. Every message of every space and network tells of itself above, and the rooms are
  /// drawn again only where one, or who is in it, is another.
  List<_LiveRoom> _rooms = const [];

  /// Joins [room] as it is now, though nothing drawn of it has changed since.
  void _join(BuildContext context, _LiveRoom room) => (_rooms.where((r) => r.id == room.id).firstOrNull ?? room).join(context);

  @override
  Widget build(BuildContext context) {
    final slot = _WidgetStyle.of(context);
    final o = slot.options;
    // Nothing is listened to under an open conversation: it is all looked at again as the dashboard is uncovered.
    final shown = TickerMode.valuesOf(context).enabled, active = shown && !widget.editing;
    return Watched(
      listenable: shown ? updates : _quiet,
      of: () {
        // AccountHelper sends changes after the first read, including joins and leaves.
        if (active) {
          for (final server in _voiceServers(widget.day)) {
            if (requested.add('${server.helper.id}:${server.id}')) unawaited(server.helper.readVoiceChannels(server.id));
          }
        }
        _rooms = _liveRooms(widget.day).where((r) => o.sources.isEmpty || o.sources.contains(r.id)).toList();
        return _drawnOf(_rooms);
      },
      builder: (context) {
        final rooms = _rooms;
        if (slot.id == TldrWidget.seatingChart) return _seatingChart(context, rooms, _join);
        final total = rooms.fold<int>(0, (n, r) => n + r.people.length);
        Widget list(bool large, {BuildContext? drawer}) => ListView.builder(
          primary: false,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          itemCount: rooms.length,
          itemBuilder: (ctx, i) {
            final r = rooms[i];
            void join() {
              if (drawer != null) Navigator.of(drawer).pop();
              if (context.mounted) _join(context, r);
            }

            return _Entry(
              options: o,
              title: r.title,
              detail: large ? r.people.join(', ') : '${r.people.length}',
              lines: 2,
              leading: AppIcon(r.streaming ? Lucide.video : Lucide.mic, size: 18, wash: false, color: o.ink(context.tokens)),
              trailing: large
                  ? _SettingButton('Join'.t, false, join)
                  : IconTap(icon: Lucide.arrowRight, box: 36, size: 17, label: 'Join'.t, onPressed: join),
              onTap: join,
            );
          },
        );
        return _Panel(
          id: TldrWidget.live,
          child: rooms.isEmpty
              ? _Quiet(icon: Lucide.mic, words: 'No active rooms'.t)
              : LayoutBuilder(
                  builder: (context, box) => _small(box)
                      ? _Total(
                          total,
                          'In voice'.t,
                          o,
                          () => showMembersDrawer(
                            context,
                            title: slot.title,
                            mayAdd: false,
                            list: (drawer) => list(true, drawer: drawer),
                          ),
                        )
                      : list(_large(box)),
                ),
        );
      },
    );
  }
}

class _FollowUps extends StatelessWidget {
  const _FollowUps(this.items, this.options, this.day);
  final TldrDay day;
  final List<DashboardMessage> items;
  final TldrOptions options;
  @override
  Widget build(BuildContext context) {
    final z = Snoozed.instance;
    void add() => _showMessages(context, 'Follow up'.t, items, options, remind: true);
    return ListenableBuilder(
      listenable: z,
      builder: (context, _) {
        final scheduled = [
          for (final m in items)
            if (z.followUpAt(_chatOf(m), m.event.id!) case final at?) (m: m, at: at),
        ];
        // Older reminders keep working after the day rolls over. Resolve the
        // destination against current access and never replay an old, possibly
        // removed or blocked, message body from notification storage.
        if (options.hours == 0) {
          final seen = {for (final entry in scheduled) Snoozed.message(_chatOf(entry.m), entry.m.event.id!)};
          final missing = z.followUps.where((r) => !seen.contains(Snoozed.message(r.chat, r.id))).toList();
          if (missing.isNotEmpty) {
            final filter = DashboardFilter(options, day.now);
            for (final card in day.conversations.where(filter.accepts)) {
              final spaces = card.circle?.channels ?? (card.opens is VoiceChannel ? [card.opens as VoiceChannel] : <VoiceChannel>[]);
              for (final r in missing) {
                final space = spaces.where((v) => Snoozed.space(v.room) == r.chat).firstOrNull;
                if (space == null && card.sourceId != r.chat ||
                    space != null &&
                        (Voice.instance.archived(space) ||
                            Snoozed.instance.hides(r.chat) ||
                            space.blend && Circles.instance.blends.outOf(space.seed))) {
                  continue;
                }
                if (!seen.add(Snoozed.message(r.chat, r.id))) continue;
                final at = z.followUpAt(r.chat, r.id)!;
                final event = TldrEvent((who: '', text: 'Open thread'.t, at: at, mine: false), id: r.id, space: space);
                scheduled.add((m: (card: card, event: event), at: at));
              }
            }
          }
        }
        scheduled.sort((a, b) => a.at.compareTo(b.at));
        return _Panel(
          id: TldrWidget.followUps,
          count: scheduled.length,
          trailing: items.isEmpty
              ? null
              : (_) =>
                    IconTap(key: const ValueKey('tldr-remind'), icon: Lucide.plus, label: 'Follow up'.t, onPressed: add, box: 36, size: 18),
          child: scheduled.isEmpty
              ? items.isEmpty
                    ? _Quiet(icon: Lucide.bell, words: 'All caught up'.t)
                    : Center(
                        child: _Action(icon: Lucide.bell, words: 'Follow up'.t, onPressed: add),
                      )
              : LayoutBuilder(
                  builder: (context, box) => ListView.builder(
                    primary: false,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    itemCount: scheduled.length,
                    itemBuilder: (context, i) {
                      final (:m, :at) = scheduled[i];
                      final id = m.event.id!, chat = _chatOf(m);
                      return _Entry(
                        options: options,
                        title: m.card.title,
                        detail: m.event.line.text,
                        lines: _large(box) ? 2 : 1,
                        caption: scheduleWhen(at),
                        onTap: () => _openEvent(context, m),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconTap(icon: Lucide.clock, size: 17, box: 36, label: 'Snooze'.t, onPressed: () => _remind(context, m)),
                            IconTap(
                              key: ValueKey('tldr-complete-$chat-$id'),
                              icon: Lucide.square,
                              size: 17,
                              box: 36,
                              label: 'Mark complete'.t,
                              onPressed: () {
                                z.unsnoozeMessage(chat, id);
                                z.dismiss(chat, id);
                              },
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
        );
      },
    );
  }
}

class _Drafts extends StatelessWidget {
  const _Drafts(this.cards, this.drafts, this.discard, this.options);
  final List<TldrCard> cards;
  final Map<String, String> drafts;
  final ValueChanged<String> discard;
  final TldrOptions options;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: PortableSync.instance, builder: (context, _) => _list(context));

  Widget _list(BuildContext context) {
    final sync = PortableSync.instance;
    final entries = <({TldrCard card, String words, bool saved, DraftCopy? copy, String chat, VoiceChannel? space})>[];
    final visited = <String>{};
    for (final c in cards) {
      final local = drafts[c.replyKey];
      final conversation = c.opens is Conversation ? c.opens as Conversation : null;
      final stored = conversation?.draft;
      if (local != null && local.trim().isNotEmpty) {
        entries.add((card: c, words: local, saved: false, copy: null, chat: '', space: null));
      }
      if (stored != null && stored.trim().isNotEmpty && stored != local) {
        entries.add((card: c, words: stored, saved: true, copy: null, chat: '', space: null));
      }
      if (!sync.enabled(PortableTopic.drafts)) continue;
      void copies(String chat, [VoiceChannel? space]) {
        if (!visited.add(chat)) return;
        for (final copy in sync.draftsFor(chat)) {
          if (copy.text == stored || copy.text == local) continue;
          entries.add((card: c, words: copy.text, saved: false, copy: copy, chat: chat, space: space));
        }
      }

      if (conversation != null) {
        if (conversation.groupId case final group?) {
          copies(Typing.groupChat(group));
        } else if (conversation.people.length == 1) {
          copies(Typing.friendChat(conversation.people.single.address));
        }
      }
      if (c.opens case final VoiceChannel target) {
        for (final space in c.circle?.channels ?? [target]) {
          if (!Voice.instance.archived(space) &&
              !Snoozed.instance.hides(Snoozed.space(space.room)) &&
              !(space.blend && Circles.instance.blends.outOf(space.seed))) {
            copies('space:${space.chatRoom}:', space);
          }
        }
      }
    }
    return _Panel(
      id: TldrWidget.drafts,
      count: entries.length,
      child: entries.isEmpty
          ? _Quiet(icon: Lucide.penLine, words: 'No drafts'.t)
          : LayoutBuilder(
              builder: (context, box) => ListView.builder(
                primary: false,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                itemCount: entries.length,
                itemBuilder: (context, i) {
                  final (:card, :words, :saved, :copy, :chat, :space) = entries[i];
                  void remove() async {
                    if (copy != null) {
                      if (sync.enabled(PortableTopic.drafts)) sync.saveDraft(chat, '', previous: copy);
                      return;
                    }
                    if (!saved) {
                      if (drafts[card.replyKey] == words) discard(card.replyKey);
                      return;
                    }
                    final thread = (card.opens as Conversation).id;
                    try {
                      if (await Sms.instance.draft(thread) == words) await Sms.instance.setDraft(thread, '');
                      Sms.instance.changes.add(thread);
                    } catch (_) {
                      if (context.mounted) toast(context, 'Couldn’t discard draft'.t, tone: GlacierToastTone.danger);
                    }
                  }

                  return _Entry(
                    options: options,
                    title: card.title,
                    detail: words,
                    lines: _large(box) ? 3 : 1,
                    leading: _small(box) ? null : _Face(card: card, size: 32),
                    trailing: IconTap(
                      icon: Lucide.trash2,
                      box: 36,
                      size: 16,
                      label: 'Discard draft'.t,
                      onPressed: () => showChoices(
                        context,
                        title: 'Discard draft?',
                        choices: [Choice('Discard draft', Lucide.trash2, remove, danger: true)],
                      ),
                    ),
                    onTap: () {
                      if (copy != null && !sync.draftsFor(chat).contains(copy)) return;
                      if (space != null) {
                        ComposerHandoff.put('space:${space.seed}', words);
                        AppShell.maybeOf(context)?.openSpace(space);
                      } else {
                        openTldrCard(context, card, write: saved ? null : words);
                      }
                      if (!saved && copy == null) discard(card.replyKey);
                    },
                  );
                },
              ),
            ),
    );
  }
}

Map<String, String> get _mediaLabels => {'': 'All'.t, 'photo': 'Photos'.t, 'video': 'Videos'.t, 'file': 'Files'.t, 'link': 'Links'.t};
final _url = RegExp(r'https?://[^\s<>]+', caseSensitive: false);

class _Media extends StatefulWidget {
  const _Media(this.items, this.options);
  final List<DashboardMessage> items;
  final TldrOptions options;
  @override
  State<_Media> createState() => _MediaState();
}

class _MediaState extends State<_Media> {
  late String filter = widget.options.media;
  @override
  void didUpdateWidget(_Media oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.options.media != widget.options.media) filter = widget.options.media;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final options = widget.options;
    final media = [
      for (final m in widget.items) ...[
        for (final asset in m.event.assets)
          if (filter.isEmpty || asset.kind == filter) (asset: asset, m: m),
        if (filter.isEmpty || filter == 'link')
          for (final url in _url.allMatches(m.event.line.text)) (asset: TldrAsset('link', url[0]!), m: m),
      ],
    ];
    return _Panel(
      id: TldrWidget.media,
      child: LayoutBuilder(
        builder: (context, box) {
          final small = _small(box), large = _large(box);
          final columns = small ? 2 : math.max(2, (box.maxWidth - 20) ~/ (88 + 2 * options.spacing));
          final gap = options.spacing * .65;
          return Column(
            children: [
              if (large)
                SizedBox(
                  height: 44,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    primary: false,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    children: [
                      for (final e in _mediaLabels.entries)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 5, bottom: 6),
                          child: _SettingButton(
                            e.value,
                            filter == e.key,
                            () => setState(() => filter = e.key),
                            key: ValueKey('tldr-filter-${e.key}'),
                          ),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: media.isEmpty
                    ? _Quiet(icon: Lucide.image, words: 'No shared media'.t)
                    : GridView.builder(
                        primary: false,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          crossAxisSpacing: gap,
                          mainAxisSpacing: gap,
                          mainAxisExtent: small ? (box.maxHeight - gap) / 2 : ((box.maxWidth - 20) / columns) * .85,
                        ),
                        itemCount: media.length,
                        itemBuilder: (context, i) {
                          final (:asset, :m) = media[i];
                          final label = asset.label.isEmpty ? m.card.title : asset.label;
                          return GlacierPressable(
                            semanticLabel: '${m.card.title}, $label',
                            onPressed: () => _openEvent(context, m),
                            builder: (context, state) => ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: ColoredBox(
                                color: options.ink(t).withValues(alpha: state.hovered || state.pressed || state.focused ? .21 : .09),
                                child: _Thumbnail(asset, label, small, options.ink(t)),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Thumbnail extends StatefulWidget {
  const _Thumbnail(this.asset, this.label, this.small, this.color);
  final TldrAsset asset;
  final String label;
  final bool small;
  final Color color;
  @override
  State<_Thumbnail> createState() => _ThumbnailState();
}

class _ThumbnailState extends State<_Thumbnail> {
  Future<Uint8List?>? bytes;
  @override
  void didUpdateWidget(_Thumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.asset.part != widget.asset.part) bytes = null;
  }

  @override
  Widget build(BuildContext context) {
    final asset = widget.asset;
    final icon = switch (asset.kind) {
      'photo' => Lucide.image,
      'video' => Lucide.video,
      'link' => Lucide.link,
      _ => Lucide.file,
    };
    final t = context.tokens;
    final fallback = Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(icon, size: widget.small ? 19 : 24, wash: false, color: widget.color),
            if (!widget.small)
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text(
                    widget.label,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2')),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    Widget fromBytes(Uint8List data) => Image.memory(data, fit: BoxFit.cover, cacheWidth: 240, errorBuilder: (_, _, _) => fallback);
    if (asset.thumb case final thumb?) return fromBytes(thumb);
    if (asset.path case final path? when path.isNotEmpty) {
      return Image.file(File(path), fit: BoxFit.cover, cacheWidth: 240, errorBuilder: (_, _, _) => fallback);
    }
    if (asset.part case final id?) {
      return FutureBuilder<Uint8List?>(
        key: ValueKey(id),
        future: bytes ??= Sms.instance.part(id),
        builder: (context, snapshot) => snapshot.hasData ? fromBytes(snapshot.data!) : fallback,
      );
    }
    return fallback;
  }
}

void _remind(BuildContext context, DashboardMessage m) {
  final id = m.event.id;
  if (id == null) return;
  showChoices(
    context,
    title: 'Follow up',
    choices: [
      for (final o in Snoozed.choices(Snoozed.now()))
        Choice(
          o.label,
          Lucide.clock,
          () => Snoozed.instance.snoozeMessage(_chatOf(m), id, o.at, title: m.card.title, words: m.event.line.text),
        ),
    ],
  );
}

class _ExtraWidget extends StatelessWidget {
  const _ExtraWidget({
    required this.slot,
    required this.day,
    required this.editing,
    required this.drafts,
    required this.configure,
    required this.discard,
  });
  final TldrSlot slot;
  final TldrDay day;
  final bool editing;
  final Map<String, String> drafts;
  final VoidCallback configure;
  final ValueChanged<String> discard;

  @override
  Widget build(BuildContext context) {
    final o = slot.options;
    final filter = DashboardFilter(o, day.now);
    final id = slot.id;
    switch (id) {
      case TldrWidget.live:
      case TldrWidget.seatingChart:
        return _Live(day, editing);
      case TldrWidget.favorites:
        final cards = day.conversations
            .where(filter.accepts)
            .where(
              (c) =>
                  o.sources.isNotEmpty ||
                  switch (c.opens) {
                    final Conversation chat => chat.pinned,
                    final InboxChat chat => c.network?.isPinned(chat) ?? chat.pinned,
                    _ => false,
                  },
            )
            .toList();
        return _Panel(
          id: id,
          trailing: (_) => IconTap(icon: Lucide.settings, label: 'Choose favorites'.t, onPressed: configure, size: 16, box: 36),
          child: cards.isEmpty
              ? Center(
                  child: _Action(icon: Lucide.pin, words: 'Choose favorites'.t, onPressed: configure),
                )
              : _Favorites(cards, o),
        );
      case TldrWidget.drafts:
        return _Drafts(day.conversations.where(filter.accepts).toList(), drafts, discard, o);
      default:
        break;
    }
    final items = filter.timeline(day.cards);
    switch (id) {
      case TldrWidget.needsReply:
        final pending = needsReply(items);
        return _Panel(
          id: id,
          child: _Messages(pending, o, empty: 'All caught up'.t, icon: id.icon, day: editing ? null : day, compactTitle: slot.title),
        );
      case TldrWidget.feed:
        return _Panel(
          id: id,
          child: _Messages(items, o, empty: 'No matching messages'.t, icon: id.icon, reminders: true),
        );
      case TldrWidget.trending:
        return _Panel(id: id, child: _Topics(_topicCache[items] ??= dashboardTopics(items), o));
      case TldrWidget.followUps:
        return _FollowUps(items.where((m) => m.event.id != null).toList(), o, day);
      case TldrWidget.activity:
        return _Panel(id: id, child: _Pulse(items, day.now, o));
      case TldrWidget.decisions:
        return _Panel(id: id, child: _Decisions(day.app, items, o, !editing && Summaries.chosen(day.app) && TickerMode.valuesOf(context).enabled));
      case TldrWidget.media:
        return _Media(items, o);
      case TldrWidget.planChanges:
        return _PlanChanges(day, items);
      case TldrWidget.callRewind:
        return _CallRewind(day, items);
      case TldrWidget.handoffs:
        return ListenableBuilder(listenable: ChatLinks.instance, builder: (context, _) => _handoffs(context, items));
      case TldrWidget.buriedMentions:
        return _buriedMentions(context, items);
      case TldrWidget.contextZoom:
        return _contextZoom(context, items);
      case TldrWidget.linkEchoes:
        return _linkEchoes(context, items);
      case TldrWidget.replyBranches:
        return _replyBranches(context, items);
      case TldrWidget.topicTides:
        return _topicTides(context, items, day.now);
      default:
        throw StateError('Unknown widget $id');
    }
  }
}

bool _small(BoxConstraints box) => box.maxHeight < 148 || box.maxWidth < 240;
bool _large(BoxConstraints box) => box.maxWidth >= 380 && box.maxHeight >= 208;

class _Entry extends StatelessWidget {
  const _Entry({
    required this.title,
    required this.onTap,
    required this.options,
    this.detail,
    this.leading,
    this.trailing,
    this.lines = 1,
    this.caption,
    this.footer,
  });
  final String title;
  final String? detail, caption;
  final Widget? leading, trailing, footer;
  final TldrOptions options;
  final VoidCallback onTap;
  final int lines;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      children: [
        Expanded(
          child: GlacierPressable(
            semanticLabel: [title, ?detail, ?caption].join(', '),
            onPressed: onTap,
            builder: (context, state) => Container(
              padding: EdgeInsets.symmetric(horizontal: 7, vertical: options.spacing + 2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: state.hovered || state.focused || state.pressed ? t.color('app-paper-3') : null,
              ),
              child: Row(
                children: [
                  if (leading != null) ...[leading!, const SizedBox(width: 9)],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink')),
                        ),
                        if (detail != null)
                          Text(
                            detail!,
                            maxLines: lines,
                            overflow: TextOverflow.ellipsis,
                            style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')),
                          ),
                        if (caption != null)
                          Text(
                            caption!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: pageText(t, t.fontSize('xs'), color: options.ink(t)),
                          ),
                        ?footer,
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        ?trailing,
      ],
    );
  }
}

class _Total extends StatelessWidget {
  const _Total(this.count, this.words, this.options, this.onTap);
  final String words;
  final int count;
  final VoidCallback onTap;
  final TldrOptions options;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlacierPressable(
      semanticLabel: '$count $words',
      onPressed: onTap,
      builder: (context, state) => Container(
        margin: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: options.ink(t).withValues(alpha: state.hovered || state.focused || state.pressed ? .17 : .08),
        ),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  Text(
                    '$count',
                    style: pageText(t, 32, weight: 'semibold', color: options.ink(t)),
                  ),
                  Text(words, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink'))),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

void _showMessages(
  BuildContext context,
  String title,
  List<DashboardMessage> items,
  TldrOptions options, {
  bool remind = false,
  TldrDay? day,
}) {
  showMembersDrawer(
    context,
    title: title,
    mayAdd: false,
    list: (drawer) => _Messages(
      items,
      options,
      icon: Lucide.messageSquare,
      empty: 'All caught up'.t,
      day: day,
      select: (m, draft) {
        Navigator.of(drawer).pop();
        if (!context.mounted) return;
        if (remind) {
          _remind(context, m);
        } else {
          _openEvent(context, m, draft: draft);
        }
      },
    ),
  );
}

class _Messages extends StatelessWidget {
  const _Messages(
    this.items,
    this.options, {
    required this.empty,
    required this.icon,
    this.day,
    this.select,
    this.compactTitle,
    this.reminders = false,
  });
  final List<DashboardMessage> items;
  final String empty;
  final String? compactTitle;
  final LucideIcon icon;
  final TldrDay? day;
  final TldrOptions options;
  final bool reminders;
  final void Function(DashboardMessage, String?)? select;
  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return _Quiet(icon: icon, words: empty);
    return LayoutBuilder(
      builder: (context, box) {
        if (_small(box) && compactTitle != null) {
          return _Total(items.length, 'Open threads'.t, options, () => _showMessages(context, compactTitle!, items, options, day: day));
        }
        final large = _large(box);
        return ListView.builder(
          primary: false,
          scrollCacheExtent: day == null ? null : const ScrollCacheExtent.pixels(0),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          itemCount: items.length,
          itemBuilder: (context, i) {
            final m = items[i], c = m.card;
            final line = m.event.line;
            void open([String? draft]) => select != null ? select!(m, draft) : _openEvent(context, m, draft: draft);
            return _Entry(
              options: options,
              title: m.event.space != null && c.circle != null ? '${c.title} · ${m.event.space!.name}' : c.title,
              detail: c.kind == TldrKind.dm && !line.mine ? line.text : _line(line),
              caption: large ? listWhen(line.at) : null,
              lines: large ? 3 : 1,
              onTap: open,
              leading: box.maxWidth > 265 ? _Face(card: c, size: 32) : null,
              trailing: reminders && m.event.id != null
                  ? IconTap(icon: Lucide.bell, label: 'Follow up'.t, box: 36, size: 16, onPressed: () => _remind(context, m))
                  : null,
              footer: !large || day == null
                  ? null
                  : _ReplyOptions(
                      day!,
                      m.event.space?.seed == (c.opens is VoiceChannel ? (c.opens as VoiceChannel).seed : null) && c.replyLines.lastOrNull == line
                          ? c
                          : null,
                      open,
                    ),
            );
          },
        );
      },
    );
  }
}

class _ReplyOptions extends StatefulWidget {
  const _ReplyOptions(this.day, this.card, this.open);
  final TldrDay day;
  final TldrCard? card;
  final void Function([String? draft]) open;

  @override
  State<_ReplyOptions> createState() => _ReplyOptionsState();
}

class _ReplyOptionsState extends State<_ReplyOptions> {
  @override
  void didUpdateWidget(_ReplyOptions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.day != widget.day) oldWidget.day.focusReplies(null, owner: this);
  }

  @override
  void dispose() {
    widget.day.focusReplies(null, owner: this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    widget.day.focusReplies(TickerMode.valuesOf(context).enabled ? card : null, owner: this);
    // The compact widget opens its rows in a drawer outside the dashboard.
    return ListenableBuilder(listenable: widget.day, builder: (context, _) {
      final replies = card == null ? null : widget.day.repliesOf(card);
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Wrap(spacing: 6, runSpacing: 6, children: [
          if (replies == null || replies.isEmpty)
            _SettingButton('Write a reply'.t, false, widget.open)
          else
            for (final text in replies.take(3)) _SettingButton(text, false, () => widget.open(text)),
        ]),
      );
    });
  }
}

class _Favorites extends StatelessWidget {
  const _Favorites(this.cards, this.options);
  final List<TldrCard> cards;
  final TldrOptions options;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return LayoutBuilder(
      builder: (context, box) {
        final small = _small(box);
        final large = _large(box);
        final columns = math.max(
          1,
          (box.maxWidth - 20) ~/
              (large
                  ? 172
                  : small
                  ? 58
                  : 92),
        );
        return GridView.builder(
          primary: false,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisExtent:
                (small
                    ? 46
                    : large
                    ? 108
                    : 74) +
                options.spacing,
            crossAxisSpacing: 4,
            mainAxisSpacing: 4,
          ),
          itemCount: cards.length,
          itemBuilder: (context, i) {
            final c = cards[i];
            return GlacierPressable(
              semanticLabel: '${c.title}, ${_messages(c.unread)}',
              onPressed: () => openTldrCard(context, c),
              builder: (context, state) => Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: state.hovered || state.focused || state.pressed ? t.color('app-paper-3') : null,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        _Face(card: c, size: 36),
                        if (c.missed)
                          PositionedDirectional(
                            top: -2,
                            end: -6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                              decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), color: options.ink(t)),
                              child: Text(
                                c.unread > 99 ? '99+' : '${c.unread}',
                                textScaler: TextScaler.noScaling,
                                style: pageText(t, 10, weight: 'semibold', color: t.isDark ? _night : _white),
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (!small)
                      Flexible(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Text(
                            c.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink')),
                          ),
                        ),
                      ),
                    if (large && c.lines.isNotEmpty)
                      Flexible(
                        child: Text(
                          c.lines.last.text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

final _topicCache = Expando<List<DashboardTopic>>();

class _Topics extends StatelessWidget {
  const _Topics(this.topics, this.options);
  final List<DashboardTopic> topics;
  final TldrOptions options;
  @override
  Widget build(BuildContext context) {
    if (topics.isEmpty) return _Quiet(icon: Lucide.flame, words: 'No trending topics'.t);
    final t = context.tokens;
    return LayoutBuilder(
      builder: (context, box) => ListView.builder(
        primary: false,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        itemCount: topics.length,
        itemBuilder: (context, i) {
          final topic = topics[i];
          return _Entry(
            title: topic.name,
            options: options,
            detail: _large(box) ? topic.messages.first.event.line.text : null,
            trailing: Text(
              '${topic.count}',
              style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: options.ink(t)),
            ),
            footer: Padding(
              padding: const EdgeInsets.only(top: 5),
              child: FractionallySizedBox(
                widthFactor: topic.count / topics.first.count,
                child: Container(
                  height: 4,
                  decoration: BoxDecoration(color: options.ink(t).withValues(alpha: .68), borderRadius: BorderRadius.circular(5)),
                ),
              ),
            ),
            onTap: () => _showMessages(context, topic.name, topic.messages, options),
          );
        },
      ),
    );
  }
}
