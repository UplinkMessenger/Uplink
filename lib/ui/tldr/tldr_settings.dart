// Adding a widget to the dashboard, and one widget's own settings: title, tone, time range, people and sources.
// Part of lib/ui/tldr/tldr_dashboard.dart.
part of 'tldr_dashboard.dart';

extension _SlotName on TldrSlot {
  String get title => options.title.isNotEmpty
      ? options.title
      : instance == 0
      ? id.label
      : '${id.label} ${instance + 1}';
}

extension _Appearance on TldrOptions {
  Color ink(Tokens t) => _accent(t, switch (tone) {
    WidgetTone.mint => TldrKind.dm,
    WidgetTone.amber => TldrKind.chat,
    _ => TldrKind.circle,
  });
  double get spacing => switch (density) {
    WidgetDensity.compact => 4,
    WidgetDensity.regular => 8,
    WidgetDensity.spacious => 13,
  };
}

class _WidgetStyle extends InheritedWidget {
  const _WidgetStyle({required this.slot, required super.child});
  final TldrSlot slot;
  static TldrSlot of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_WidgetStyle>()!.slot;
  @override
  bool updateShouldNotify(_WidgetStyle oldWidget) => oldWidget.slot.options != slot.options || oldWidget.slot.key != slot.key;
}

class _WidgetPicker extends StatefulWidget {
  const _WidgetPicker(this.ids, this.add);
  final List<TldrWidget> ids;
  final ValueChanged<TldrWidget> add;
  @override
  State<_WidgetPicker> createState() => _WidgetPickerState();
}

class _WidgetPickerState extends State<_WidgetPicker> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final results = widget.ids.where((id) => id.label.toLowerCase().contains(query));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.ids.length > 6) ...[
            GlacierInput(
              key: const ValueKey('tldr-widget-search'),
              type: GlacierInputType.search,
              placeholder: 'Search'.t,
              ariaLabel: 'Search'.t,
              onChange: (s) => setState(() => query = s.trim().toLowerCase()),
            ),
            const SizedBox(height: 8),
          ],
          Flexible(
            child: SingleChildScrollView(
              primary: false,
              child: Column(
                children: [
                  if (results.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Tr('Nothing found', style: pageText(t, t.fontSize('sm'))),
                    ),
                  for (final id in results)
                    GlacierPressable(
                      key: ValueKey('tldr-add-${id.name}'),
                      semanticLabel: id.label,
                      onPressed: () {
                        Navigator.of(context).pop();
                        widget.add(id);
                      },
                      builder: (context, state) => Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(9),
                          color: state.focused || state.pressed ? t.color('app-paper-3') : null,
                        ),
                        child: Row(
                          children: [
                            AppIcon(id.icon, size: 19, wash: false, color: _accent(t, TldrKind.circle)),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                id.label,
                                style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink')),
                              ),
                            ),
                            AppIcon(Lucide.plus, size: 16, wash: false, color: t.color('app-ink-3')),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingButton extends StatelessWidget {
  const _SettingButton(this.text, this.selected, this.onTap, {super.key, this.color});
  final String text;
  final bool selected;
  final VoidCallback onTap;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = color ?? _accent(t, TldrKind.circle);
    return GlacierPressable(
      onPressed: onTap,
      semanticLabel: text,
      toggled: selected,
      builder: (context, state) => Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 11),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: selected
              ? ink.withValues(alpha: .14)
              : t.color('app-paper-2'),
          border: Border.all(color: selected || state.focused ? ink : t.color('app-rule')),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (color != null) ...[
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(shape: BoxShape.circle, color: color),
              ),
              const SizedBox(width: 7),
            ],
            Flexible(
              child: Text(
                text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: pageText(t, t.fontSize('xs'), weight: 'medium', color: selected ? ink : t.color('app-ink')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _scheduleSource(ScheduledMessage m) {
  if (m.kind != 'space') return m.conversation;
  final room = Voice.instance.channels.where((c) => c.seed == m.target).firstOrNull;
  return room == null ? '' : Snoozed.space(room.room);
}

class _WidgetSettings extends StatefulWidget {
  const _WidgetSettings({required this.slot, required this.day, required this.apply});
  final TldrSlot slot;
  final TldrDay day;
  final ValueChanged<TldrOptions> apply;
  @override
  State<_WidgetSettings> createState() => _WidgetSettingsState();
}

class _WidgetSettingsState extends State<_WidgetSettings> {
  TldrOptions get initial => widget.slot.options;
  late String title = initial.title, keywords = initial.keywords, people = initial.people, exclude = initial.exclude, media = initial.media;
  late int hours = initial.hours;
  late WidgetTone tone = initial.tone;
  late WidgetDensity density = initial.density;
  late final sources = {...initial.sources}, networks = {...initial.networks};
  String search = '';

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final id = widget.slot.id;
    final isLive = id == TldrWidget.live || id == TldrWidget.seatingChart;
    final upcoming = id == TldrWidget.upcoming;
    final cards = widget.day.conversations.where(
      (c) => switch (id) {
        TldrWidget.circles => c.kind == TldrKind.circle,
        TldrWidget.dms => c.kind == TldrKind.dm,
        TldrWidget.chats => c.kind == TldrKind.chat,
        _ => true,
      },
    );
    final groups = {
      if (!isLive && !upcoming)
        for (final c in cards) c.networkId: c.network?.name ?? (c.networkId == 'text' ? 'Messages'.t : 'Uplink'),
    };
    final choices = <String, String>{
      if (upcoming) ...{
        for (final m in Scheduled.instance.all.where(widget.day.includes))
          if (_scheduleSource(m).isNotEmpty) _scheduleSource(m): m.who.isEmpty ? 'Scheduled message'.t : m.who,
      } else if (isLive)
        for (final room in _liveRooms(widget.day, includeEmpty: true)) room.id: room.title
      else
        for (final card in cards)
          if (networks.isEmpty || networks.contains(card.networkId)) card.sourceId: card.title,
    };
    final results = choices.entries.where((e) => e.value.toLowerCase().contains(search)).toList();
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(top: 15, bottom: 7),
      child: Text(
        text,
        style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink')),
      ),
    );
    Widget field(String key, String label, String initial, ValueChanged<String> change, {String? hint}) => GlacierInput(
      key: ValueKey('tldr-setting-$key'),
      defaultValue: initial,
      placeholder: hint ?? label,
      ariaLabel: label,
      onChange: change,
    );
    Widget row(List<Widget> children) => Wrap(spacing: 6, runSpacing: 6, children: children);
    void toggle(Set<String> set, String value) => setState(() {
      if (!set.add(value)) set.remove(value);
    });
    void done(TldrOptions options) {
      Navigator.of(context).pop();
      widget.apply(options);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: CustomScrollView(
              primary: false,
              shrinkWrap: true,
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      label('Title'.t),
                      field('title', 'Title'.t, title, (v) => title = v, hint: id.label),
                      label('Display density'.t),
                      row([
                        for (final d in WidgetDensity.values)
                          _SettingButton(
                            switch (d) {
                              WidgetDensity.compact => 'Compact'.t,
                              WidgetDensity.regular => 'Standard'.t,
                              WidgetDensity.spacious => 'Spacious'.t,
                            },
                            density == d,
                            () => setState(() => density = d),
                            key: ValueKey('tldr-density-${d.name}'),
                          ),
                      ]),
                      label('Appearance'.t),
                      row([
                        for (final v in WidgetTone.values)
                          _SettingButton(
                            switch (v) {
                              WidgetTone.auto => 'Auto'.t,
                              WidgetTone.blue => 'Blue'.t,
                              WidgetTone.mint => 'Mint'.t,
                              WidgetTone.amber => 'Amber'.t,
                            },
                            tone == v,
                            () => setState(() => tone = v),
                            key: ValueKey('tldr-tone-${v.name}'),
                            color: v == WidgetTone.auto ? null : TldrOptions(tone: v).ink(t),
                          ),
                      ]),
                      if (!isLive) ...[
                        label('Time range'.t),
                        row([
                          for (final h in [0, 1, 6, 24])
                            _SettingButton(
                              h == 0 ? 'Default'.t : '{n}h'.tf({'n': h}),
                              hours == h,
                              () => setState(() => hours = h),
                              key: ValueKey('tldr-hours-$h'),
                            ),
                        ]),
                      ],
                      if (id == TldrWidget.feed) ...[
                        label('Keywords'.t),
                        field('keywords', 'Keywords'.t, keywords, (v) => keywords = v, hint: 'Separate with commas'.t),
                        label('People'.t),
                        field('people', 'People'.t, people, (v) => people = v, hint: 'Names separated by commas'.t),
                        label('Exclude'.t),
                        field('exclude', 'Exclude'.t, exclude, (v) => exclude = v, hint: 'Names or keywords'.t),
                      ],
                      if (id == TldrWidget.media) ...[
                        label('Media type'.t),
                        row([
                          for (final e in _mediaLabels.entries)
                            _SettingButton(
                              e.value,
                              media == e.key,
                              () => setState(() => media = e.key),
                              key: ValueKey('tldr-media-type-${e.key}'),
                            ),
                        ]),
                      ],
                      if (!upcoming && !isLive && (groups.length > 1 || networks.isNotEmpty)) ...[
                        label('Networks'.t),
                        row([
                          _SettingButton('All'.t, networks.isEmpty, () => setState(networks.clear)),
                          for (final group in groups.entries)
                            _SettingButton(
                              group.value,
                              networks.contains(group.key),
                              () => toggle(networks, group.key),
                              key: ValueKey('tldr-network-${group.key}'),
                            ),
                        ]),
                      ],
                      label(id == TldrWidget.favorites ? 'Favorites'.t : 'Sources'.t),
                      if (choices.length > 8) field('search', 'Search'.t, search, (v) => setState(() => search = v.toLowerCase())),
                      if (choices.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(10),
                          child: Tr('Nothing found', style: pageText(t, t.fontSize('sm'))),
                        ),
                      if (choices.isNotEmpty || sources.isNotEmpty)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: _SettingButton(
                            id == TldrWidget.favorites ? 'Pinned conversations'.t : 'All'.t,
                            sources.isEmpty,
                            () => setState(sources.clear),
                          ),
                        ),
                    ],
                  ),
                ),
                SliverList.builder(
                  itemCount: results.length,
                  itemBuilder: (context, i) {
                    final e = results[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: GlacierSwitch(
                        key: ValueKey('tldr-widget-source-${e.key}'),
                        checked: sources.contains(e.key),
                        onCheckedChange: (_) => toggle(sources, e.key),
                        label: Text(
                          ownWords(e.value),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: pageText(t, t.fontSize('sm'), color: t.color('app-ink')),
                        ),
                      ),
                    );
                  },
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 12)),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: _Action(
                  key: const ValueKey('tldr-settings-reset'),
                  icon: Lucide.rotateCcw,
                  words: 'Reset'.t,
                  onPressed: () => done(const TldrOptions()),
                ),
              ),
              Flexible(
                child: _Pill(
                  key: const ValueKey('tldr-settings-apply'),
                  words: 'Apply'.t,
                  ink: t.color('app-ink'),
                  primary: true,
                  onPressed: () => done(
                    TldrOptions(
                      title: title.trim(),
                      hours: hours,
                      density: density,
                      tone: tone,
                      sources: Set.unmodifiable(sources),
                      networks: Set.unmodifiable(networks),
                      people: people.trim(),
                      keywords: keywords.trim(),
                      exclude: exclude.trim(),
                      media: media,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
