part of 'invite_people.dart';

/// Picks stay in the creation draft. Only review can turn them into a delivery.
/// Use the same Rust search, deduplication and encryption identity checks as the
/// invite sheet. A contact's position in a filtered result is never its identity.
class CircleInviteDraft {
  CircleInviteDraft(this.buddies);

  final Buddies buddies;
  final _contacts = <core.InviteContact>[];
  final _people = <Someone>[];
  final _typed = <String, core.InviteCandidate>{};
  final _keys = <String>{};
  bool _loaded = false;
  bool _failed = false;

  Future<void> load(Future<List<Someone>> Function() read) async {
    try {
      for (final p in await read()) {
        if (!p.reaches.any((r) => r.address != null)) continue;
        _people.add(p);
        _contacts.add(_contact(p));
      }
    } catch (_) {
      _failed = true;
    }
    _loaded = true;
  }

  List<core.InviteCandidate> _offers(String query) => _inviteOffers(buddies, _contacts, query);
  List<core.InviteCandidate> _selected(List<core.InviteCandidate> all) =>
      core.invitePicked(all: all, typed: _typed.values.toList(), chosen: _keys.toList());

  List<core.InviteCandidate> get selected => _keys.isEmpty ? const [] : _selected(_offers(''));
  int get count => _keys.length;

  void remove(String key) {
    _keys.remove(key);
    _typed.remove(key);
  }

  void _toggle(core.InviteCandidate item) {
    if (_keys.contains(item.key)) return remove(item.key);
    _keys.add(item.key);
    if (item.contact == null && item.number != null) _typed[item.key] = item;
  }
}

enum _Source { all, friends, contacts, connections, selected }

extension on _Source {
  String get label => switch (this) {
    _Source.all => 'All'.t,
    _Source.friends => 'Friends'.t,
    _Source.contacts => 'Contacts'.t,
    _Source.connections => 'Connections'.t,
    _Source.selected => 'Selected'.t,
  };
}

/// A short list of visible direct conversations and entry points into the
/// directory. The search, chosen people and final action stay above the fold.
class CircleInvitePicker extends StatefulWidget {
  const CircleInvitePicker({super.key, required this.draft, required this.onChanged, required this.canText});
  final CircleInviteDraft draft;
  final VoidCallback onChanged;
  final bool canText;

  @override
  State<CircleInvitePicker> createState() => _CircleInvitePickerState();
}

class _CircleInvitePickerState extends State<CircleInvitePicker> {
  final _query = TextEditingController();
  final _scroll = ScrollController();
  _Source _source = _Source.all;
  CircleInviteDraft get _draft => widget.draft;

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _filter(_Source source) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      if (source == _Source.selected) _query.clear();
      _source = source;
    });
  }

  void _toggle(core.InviteCandidate item) {
    _draft._toggle(item);
    widget.onChanged();
  }

  bool _in(core.InviteCandidate c, _Source source) {
    final at = c.contact;
    return switch (source) {
      _Source.all => true,
      _Source.friends => c.id != null,
      _Source.contacts => c.number != null && (at == null || _draft._people[at].inPhone || _draft._contacts[at].contacts.isEmpty),
      _Source.connections => at != null && _draft._contacts[at].contacts.isNotEmpty,
      _Source.selected => _draft._keys.contains(c.key),
    };
  }

  // Use only people visible in the inbox. Never surface a hidden or archived
  // conversation or treat someone in a group as an individual correspondent.
  List<core.InviteCandidate> _recent(List<core.InviteCandidate> all) {
    final chats = ConversationsScreen.live?.order;
    if (chats == null) return const [];
    final addresses = <String, core.InviteCandidate>{};
    for (final c in all) {
      if (c.number != null) {
        addresses[c.number!] = c;
      } else if (_draft.buddies.byId(c.id!) case final buddy?) {
        addresses[FriendDirectory.addressOf(buddy.username)] = c;
      }
    }
    final recent = <String, core.InviteCandidate>{};
    for (final chat in chats) {
      if (chat.archived || chat.blocked || chat.groupId != null || chat.people.length != 1 || chat.people.single.gmGroup != null) continue;
      final c = addresses[chat.people.single.address];
      if (c != null) recent[c.key] = c;
      if (recent.length == 4) break;
    }
    return recent.values.toList();
  }

  Widget _tile(BuildContext context, _Source source, List<core.InviteCandidate> list) {
    final t = context.tokens;
    final loading = !_draft._loaded && (source == _Source.contacts || source == _Source.connections);
    final route = source == _Source.friends
        ? 'Uplink'
        : source == _Source.selected
        ? ''
        : widget.canText
        ? 'Invite by text'.t
        : 'Share'.t;
    return GlacierPressable(
      key: ValueKey('circle-source-${source.name}'),
      semanticLabel: '${source.label}, ${list.length}, $route',
      onPressed: () => _filter(source),
      builder: (context, state) => Container(
        decoration: BoxDecoration(
          color: t.color(state.pressed ? 'app-paper-3' : 'app-paper-2'),
          borderRadius: BorderRadius.circular(isBevelChrome(t) ? 0 : t.radius('lg')),
        ),
        padding: EdgeInsets.all(t.space(3)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 30,
                    child: list.isEmpty
                        ? Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: AppIcon(source == _Source.selected ? Lucide.check : Lucide.users, size: 20, color: t.color('app-ink-3')),
                          )
                        : Stack(
                            children: [
                              for (final (i, p) in list.take(3).indexed)
                                PositionedDirectional(
                                  start: i * 21,
                                  child: RippleAvatar(name: p.name, level: 0, size: 30),
                                ),
                            ],
                          ),
                  ),
                ),
                AppIcon(Lucide.chevronRight, size: 15, color: t.color('app-ink-3')),
              ],
            ),
            SizedBox(height: t.space(2)),
            Text(
              source.label,
              style: pageText(t, t.fontSize('md'), weight: 'semibold'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              loading ? '…' : ['${list.length}', if (route.isNotEmpty) route].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _person(BuildContext context, core.InviteCandidate c) {
    final t = context.tokens;
    final friend = c.id == null ? null : _draft.buddies.byId(c.id!);
    final person = c.contact == null ? null : _draft._people[c.contact!];
    return ColoredBox(
      color: t.color('app-paper-2'),
      child: _PersonRow(
        key: ValueKey(c.id == null ? 'new-circle-contact-${c.key}' : 'new-circle-friend-${c.id}'),
        candidate: InviteCandidate(
          key: c.key,
          name: c.name,
          friend: friend,
          number: c.number,
          photo: person?.photo,
          ghost: c.onApp,
          typed: c.number != null && c.contact == null,
        ),
        route: friend != null ? '@${friend.username}' : [widget.canText ? 'Invite by text'.t : 'Share'.t, ?c.number].join(' · '),
        chosen: _draft._keys.contains(c.key),
        onPress: () => _toggle(c),
      ),
    );
  }

  Widget _chips(BuildContext context, List<core.InviteCandidate> selected) {
    final t = context.tokens;
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: selected.length,
              separatorBuilder: (_, _) => SizedBox(width: t.space(2)),
              itemBuilder: (context, i) {
                final c = selected[i];
                return Center(
                  child: GlacierPressable(
                    key: ValueKey('circle-unpick-${c.key}'),
                    semanticLabel: '${'Remove'.t} ${c.name}',
                    onPressed: () => _toggle(c),
                    builder: (context, state) => Container(
                      padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(1)),
                      decoration: BoxDecoration(
                        color: t.color(state.pressed ? 'app-paper-3' : 'app-paper-2'),
                        borderRadius: BorderRadius.circular(t.radius('full')),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          RippleAvatar(name: c.name, level: 0, size: 23),
                          SizedBox(width: t.space(1)),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 100),
                            child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'))),
                          ),
                          SizedBox(width: t.space(1)),
                          AppIcon(Lucide.x, size: 14, color: t.color('app-ink-2')),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          GlacierPressable(
            onPressed: () => _filter(_Source.selected),
            builder: (_, _) => Padding(
              padding: EdgeInsets.all(t.space(2)),
              child: Text('{n} selected'.tf({'n': '${selected.length}'}), style: pageText(t, t.fontSize('sm'), weight: 'medium')),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final all = _draft._offers('');
    final selected = _draft._selected(all);
    final search = _query.text.trim();
    final directory = _source == _Source.all && search.isEmpty;
    final filtered = search.isEmpty ? all : _draft._offers(search);
    final recent = directory ? _recent(all) : const <core.InviteCandidate>[];
    final list = directory
        ? (recent.isNotEmpty ? recent : all.where((c) => c.id != null).take(4).toList())
        : _source == _Source.selected && search.isEmpty
        ? selected
        : filtered.where((c) => _in(c, _source)).toList();
    final gap = SizedBox(height: t.space(3));
    final head = <Widget>[
      if (directory) ...[
        for (final row in [
          [_Source.friends, _Source.contacts],
          [_Source.connections, _Source.selected],
        ]) ...[
          Row(
            children: [
              for (final (i, source) in row.indexed) ...[
                if (i == 1) SizedBox(width: t.space(3)),
                Expanded(child: _tile(context, source, source == _Source.selected ? selected : all.where((c) => _in(c, source)).toList())),
              ],
            ],
          ),
          gap,
        ],
        if (list.isNotEmpty)
          Row(
            children: [
              Expanded(
                child: Text(
                  recent.isNotEmpty ? 'Recent chats'.t : 'Friends'.t,
                  style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink-2')),
                ),
              ),
              if (recent.isEmpty) IconTap(icon: Lucide.chevronRight, label: 'Friends'.t, onPressed: () => _filter(_Source.friends)),
            ],
          ),
        if (list.isNotEmpty) SizedBox(height: t.space(1)),
      ] else ...[
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final source in _Source.values)
                GlacierPressable(
                  key: ValueKey('circle-filter-${source.name}'),
                  onPressed: () => _filter(source),
                  builder: (context, state) {
                    final on = source == _source;
                    return Container(
                      margin: EdgeInsetsDirectional.only(end: t.space(1)),
                      padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
                      decoration: BoxDecoration(
                        color: t.color(on ? 'app-ink' : 'app-paper-2'),
                        borderRadius: BorderRadius.circular(t.radius('full')),
                      ),
                      child: Text(
                        source.label,
                        style: pageText(t, t.fontSize('sm'), color: t.color(on ? 'app-paper' : 'app-ink'), weight: 'medium'),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
        gap,
        if (list.isEmpty)
          _draft._failed && _source == _Source.contacts
              ? _Empty(query: search, noContacts: true)
              : Text(!_draft._loaded ? '…' : 'No matches'.t, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
      ],
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final pin = box.maxHeight > 175;
        final controls = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlacierSearchField(
              key: const ValueKey('new-circle-search'),
              controller: _query,
              placeholder: 'Search friends and contacts'.t,
              onValueChange: (_) {
                if (_scroll.hasClients) _scroll.jumpTo(0);
                setState(() {});
              },
            ),
            if (selected.isNotEmpty) _chips(context, selected) else gap,
          ],
        );
        final first = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [if (!pin) controls, ...head]);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (pin) controls,
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                padding: EdgeInsets.only(bottom: t.space(4)),
                itemCount: list.length + 1,
                itemBuilder: (context, i) {
                  if (i == 0) return first;
                  final r = Radius.circular(isBevelChrome(t) ? 0 : t.radius('lg'));
                  return ClipRRect(
                    borderRadius: BorderRadius.vertical(top: i == 1 ? r : Radius.zero, bottom: i == list.length ? r : Radius.zero),
                    child: _person(context, list[i - 1]),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
