part of 'contacts.dart';

enum _ContactView {
  directory('Directory', Lucide.layoutList),
  cards('Cards', Lucide.layoutGrid),
  networks('Networks', Lucide.network);

  const _ContactView(this.label, this.icon);
  final String label;
  final LucideIcon icon;
}

String _sourceName(String id) => switch (id) {
  'all' => 'All',
  'friends' => 'Friends',
  'phone' => 'Phone',
  _ => Inbox.instance.named(id)?.name ?? id,
};

String _routeName(Someone person, Reach r) => r.contact == null ? (person.friend ? 'Uplink' : 'Text message') : _sourceName(r.kind);

Widget _sourceMark(Tokens t, String id, double size, {Color? color}) {
  final network = Inbox.instance.named(id);
  if (network != null) return inboxMark(network, size: size, badge: true);
  final icon = switch (id) {
    'all' => Lucide.users,
    'friends' => Lucide.userCheck,
    'phone' => Lucide.smartphone,
    _ => Lucide.messageSquare,
  };
  return AppIcon(icon, size: size, wash: false, color: color ?? t.color('app-ink-2'));
}

class _ViewPicker extends StatelessWidget {
  const _ViewPicker({required this.view, required this.labels, required this.select});
  final _ContactView view;
  final bool labels;
  final ValueChanged<_ContactView> select;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final dialup = isBevelChrome(t);
    Widget option(_ContactView v) {
      final selected = view == v;
      final key = ValueKey('contacts-view-${v.name}');
      if (dialup) {
        return RetroButton(key: key, icon: v.icon, semanticLabel: v.label, toggled: selected, onPressed: () => select(v));
      }
      return GlacierPressable(
        key: key,
        selected: selected,
        semanticLabel: v.label.t,
        onPressed: () => select(v),
        builder: (context, state) {
          final ink = t.color(selected ? 'app-paper' : 'app-ink-2');
          return GlacierFocusRing(
            visible: state.focused,
            radius: 10,
            // The chosen one's ground goes from one to the next, and its words turn as it reaches them.
            child: TravelMark(on: selected, color: t.color('app-ink'), radius: 10, child: AnimatedContainer(
              duration: UiMotion.of(context).time(145),
              alignment: Alignment.center,
              height: 34,
              constraints: const BoxConstraints(minWidth: 40),
              padding: EdgeInsets.symmetric(horizontal: labels ? 12 : 8),
              decoration: BoxDecoration(
                color: t.color('app-paper-3').withValues(alpha: !selected && (state.hovered || state.pressed) ? 1 : 0),
                borderRadius: BorderRadius.circular(10),
              ),
              child: TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: ink),
                duration: Pace.time(context, Pace.touch),
                builder: (context, ink, _) => Row(mainAxisSize: MainAxisSize.min, spacing: 7, children: [
                  AppIcon(v.icon, size: 17, wash: false, color: ink),
                  if (labels) Text(v.label.t, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)),
                ]),
              ),
            )),
          );
        },
      );
    }

    return Container(
      decoration: dialup ? null : BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(13)),
      margin: EdgeInsetsDirectional.only(end: t.space(2)),
      padding: EdgeInsets.all(dialup ? 0 : 3),
      child: TravelScope(axis: Axis.horizontal, ms: Pace.medium, child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final v in _ContactView.values)
          HoverTip(message: v.label.t, below: true, end: true, child: option(v)),
      ])),
    );
  }
}

/// Use the available pane width, including when the app is split on desktop.
class _Sources extends StatefulWidget {
  const _Sources({required this.search, required this.rail});
  final ContactSearch search;
  final bool rail;

  @override
  State<_Sources> createState() => _SourcesState();
}

class _SourcesState extends State<_Sources> {
  final _selected = GlobalKey();
  String? _last;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final search = widget.search;
    final rail = widget.rail;
    final dialup = isBevelChrome(t);
    final ids = ['all', 'friends', if (search.hasPhone) 'phone', for (final n in search.networks) n.id];
    // A choice made from the menu or a section header may be off screen.
    if (!rail && _last != search.filter) {
      _last = search.filter;
      final duration = UiMotion.of(context).time(165);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final selected = _selected.currentContext;
        if (selected != null) unawaited(Scrollable.ensureVisible(selected, alignment: 0.5, duration: duration));
      });
    }
    Widget item(String id) {
      final on = search.filter == id;
      final name = _sourceName(id);
      final ink = dialup ? DialupColors.of(t).onChrome : t.color(on && !rail ? 'app-paper' : 'app-ink');
      final label = Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: on ? 'bold' : 'medium', color: ink));
      final content = Row(mainAxisSize: rail ? MainAxisSize.max : MainAxisSize.min, spacing: rail ? 10 : 6, children: [
        if (rail || id != 'all') _sourceMark(t, id, rail ? 20 : 16, color: ink),
        if (rail) Expanded(child: label) else label,
        if (rail && on) AppIcon(Lucide.check, size: 15, color: ink),
      ]);
      if (dialup) {
        return RetroButton(
          toggled: on, semanticLabel: name, onPressed: () => search.select(id),
          faceHeight: 32, child: content,
        );
      }
      return GlacierPressable(
        key: ValueKey('contacts-source-$id'),
        onPressed: () => search.select(id),
        selected: on, semanticLabel: name,
        builder: (context, state) => GlacierFocusRing(
          visible: state.focused,
          radius: rail ? 10 : 24,
          child: TravelMark(on: rail && on, color: t.color('app-paper-2'), radius: 10, child: AnimatedContainer(
            duration: UiMotion.of(context).time(120),
            padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: rail ? 12 : 8),
            decoration: BoxDecoration(
              color: on ? (rail ? const Color(0x00000000) : t.color('app-ink'))
                  : state.hovered || state.pressed ? t.color('app-paper-3')
                  : rail ? const Color(0x00000000) : t.color('app-paper-2'),
              borderRadius: BorderRadius.circular(rail ? 10 : 24),
            ),
            child: content,
          )),
        ),
      );
    }

    if (rail) {
      return TravelScope(child: ListView(
        padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
        children: [
          for (final id in ids) ...[
            if (id == search.networks.firstOrNull?.id)
              Padding(
                padding: EdgeInsetsDirectional.fromSTEB(t.space(3), 22, 0, 6),
                child: Text('Linked networks'.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'), weight: 'semibold')),
              ),
            item(id),
          ],
        ],
      ));
    }
    return Padding(
      padding: EdgeInsets.only(bottom: t.space(2)),
      child: Row(children: [
        Expanded(child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) => const LinearGradient(
            colors: [Color(0x00FFFFFF), Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0x00FFFFFF)],
            stops: [0, 0.04, 0.95, 1],
          ).createShader(bounds),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: t.space(4)),
            child: Row(spacing: t.space(2), children: [
              for (final id in ids)
                KeyedSubtree(key: id == search.filter ? _selected : ValueKey(id), child: item(id)),
            ]),
          ),
        )),
        if (ids.length > 3)
          IconTap(
            icon: Lucide.listFilter, label: 'Choose network', size: 18,
            onPressed: () => showChoices(context, title: 'Search in', choices: [
              for (final id in ids) Choice(_sourceName(id), Lucide.users, () => search.select(id), mark: _sourceMark(t, id, 20)),
            ]),
          ),
      ]),
    );
  }
}

typedef _Entry = ({Someone person, Reach? via});

class _ContactResults extends StatelessWidget {
  const _ContactResults({
    required this.search, required this.view, required this.people,
    required this.routes, required this.onPress, required this.onMenu, required this.onReach,
  });

  final ContactSearch search;
  final _ContactView view;
  final List<Someone> people;
  final List<Reach> Function(Someone) routes;
  final ValueChanged<Someone> onPress, onMenu;
  final void Function(Someone, Reach) onReach;

  /// In Networks, every listed identity has its own route. In the other
  /// views one row represents all of a person's accounts together.
  Map<String, List<_Entry>> _sections() {
    final sections = <String, List<_Entry>>{};
    if (view == _ContactView.networks) {
      for (final id in ['friends', for (final n in search.networks) n.id, 'phone']) {
        sections[id] = [];
      }
      for (final person in people) {
        final ways = routes(person);
        if (ways.isEmpty) sections['phone']!.add((person: person, via: null));
        for (final r in ways) {
          if (r.contact == null && !person.friend && !person.inPhone) continue;
          final id = r.contact == null && person.friend ? 'friends' : r.kind;
          sections[id]!.add((person: person, via: r));
        }
      }
      sections.removeWhere((_, entries) => entries.isEmpty);
    } else {
      for (final person in people) {
        final id = person.friend && search.filter != 'friends' ? 'friends' : 'all';
        (sections[id] ??= []).add((person: person, via: null));
      }
    }
    return sections;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final gap = t.space(3);
    final pad = t.space(4);
    final sections = _sections();
    final busy = search.pending.isNotEmpty;
    final browsing = search.query.isEmpty;
    final grouping = view == _ContactView.networks;
    final cards = view == _ContactView.cards;
    final friends = search.filter == 'friends';
    final showInvites = browsing && (friends || search.filter == 'all');
    final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;

    Widget tile(_Entry entry) {
      final (:person, :via) = entry;
      return _ContactTile(
        person: person,
        view: view,
        query: search.query,
        ways: via == null ? routes(person) : [via],
        onPress: () => via == null ? onPress(person) : onReach(person, via),
        onMenu: () => onMenu(person),
        onReach: (r) => onReach(person, r),
      );
    }

    Widget section(String id, int count) {
      final name = id == 'friends' ? 'On Uplink' : grouping ? _sourceName(id)
          : !browsing ? 'Matches' : friends ? 'Your friends' : sections.containsKey('friends') ? 'Other contacts' : 'Everyone';
      final canFilter = grouping && search.filter == 'all' && sections.length > 1;
      Widget heading(bool highlight) => Container(
        margin: EdgeInsetsDirectional.fromSTEB(pad, gap, pad, cards || grouping ? gap : 4),
        padding: grouping ? EdgeInsets.symmetric(horizontal: gap, vertical: 10) : EdgeInsets.zero,
        decoration: grouping ? BoxDecoration(color: t.color(highlight ? 'app-paper-3' : 'app-paper-2'), borderRadius: BorderRadius.circular(12)) : null,
        child: Row(spacing: t.space(2), children: [
          if (grouping) _sourceMark(t, id, 22),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 155),
            child: Text(name.t, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize(grouping ? 'md' : 'sm'), weight: 'semibold')),
          ),
          Text('$count', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
          Expanded(child: grouping ? const SizedBox() : Container(height: t.len('glacier-hairline'), color: t.color('app-rule'))),
          if (canFilter) AppIcon(Lucide.listFilter, wash: false, size: 17, color: t.color('app-ink-2')),
        ]),
      );
      if (!canFilter) return heading(false);
      return GlacierPressable(
        onPressed: () => search.select(id),
        semanticLabel: 'Search only ${_sourceName(id)}',
        builder: (_, state) => GlacierFocusRing(visible: state.focused, radius: 12, child: heading(state.hovered || state.pressed)),
      );
    }

    return LayoutBuilder(builder: (context, box) {
      final columns = ((box.maxWidth - 2 * pad + gap) / ((cards ? 167 : 290) * textScale.clamp(1, 1.5))).floor().clamp(1, cards ? 6 : 3);
      final extent = cards ? 152 + 46 * textScale : 30 + 43 * textScale;
      final grid = cards || (grouping && columns > 1);
      final gridLayout = SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns, crossAxisSpacing: gap, mainAxisSpacing: cards ? gap : 0, mainAxisExtent: extent,
      );
      Widget placeholder(int i) => tile((
        person: Someone(name: boneWords(14, i), number: '+1 555 010 00$i', reaches: const [Reach.phone('')]),
        via: null,
      ));
      return CustomScrollView(
        key: ValueKey((view, search.filter, search.query)),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          if (showInvites) const SliverToBoxAdapter(child: UsernameFriends()),
          if (!StoreBuild.on && showInvites && friends) const SliverToBoxAdapter(child: InviteCodeCard()),
          if (search.failed.isNotEmpty)
            SliverToBoxAdapter(child: Padding(
              padding: EdgeInsets.symmetric(horizontal: pad, vertical: gap),
              child: Row(spacing: gap, children: [
                AppIcon(Lucide.circleAlert, size: 16, color: t.color('app-ink-2')),
                Expanded(child: Text('Couldn’t search ${search.failed.map(_sourceName).join(', ')}.', style: pageText(t, t.fontSize('sm')))),
                GlacierPressable(onPressed: search.retry, builder: (_, state) => Text('Try again'.t, style: pageText(t, t.fontSize('sm'), weight: 'semibold').copyWith(decoration: state.hovered ? TextDecoration.underline : null))),
              ]),
            )),
          if (busy && people.isNotEmpty)
            SliverToBoxAdapter(child: Padding(
              padding: EdgeInsets.symmetric(horizontal: pad, vertical: 6),
              child: Row(spacing: 8, children: [
                const GhostSpinner(size: 14),
                Expanded(child: Text('Searching ${search.pending.map(_sourceName).join(', ')}…', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')))),
              ]),
            )),
          if (people.isEmpty && busy)
            SliverToBoxAdapter(child: Boned(
              label: 'Reading your contacts…',
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                section(grouping && search.filter == 'all' ? 'phone' : search.filter, 12),
                if (grid)
                  GridView.builder(
                    primary: false,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: EdgeInsets.symmetric(horizontal: pad),
                    gridDelegate: gridLayout,
                    itemCount: columns * (box.maxHeight / extent).ceil(),
                    itemBuilder: (_, i) => placeholder(i),
                  )
                else
                  for (var i = 0; i < (box.maxHeight / (grouping ? 58 : 66)).ceil(); i++) placeholder(i),
              ]),
            )),
          if (people.isEmpty && !busy && search.failed.isEmpty)
            SliverToBoxAdapter(child: Padding(
              padding: EdgeInsets.all(t.space(6)),
              child: SettingsEmpty(
                icon: AppIcon(browsing ? Lucide.contactRound : Lucide.search, size: 28, color: t.color('app-ink-3')),
                title: !browsing ? 'Nobody found' : friends ? 'No friends yet' : 'No contacts',
                body: Text(!browsing ? 'Try a different name, username or number.'
                    : friends ? 'People you add on Uplink appear here.'
                    : search.filter == 'phone' ? 'People in your phone’s address book appear here.'
                    : search.filter != 'all' ? 'Search ${_sourceName(search.filter)} by name or username.'
                    : 'Search by name or username, or add a friend on Uplink.'),
                action: !browsing && search.filter != 'all' ? SettingsEmptyAction('Search all networks', () => search.select('all')) : null,
              ),
            )),
          for (final e in sections.entries) ...[
            SliverToBoxAdapter(child: section(e.key, e.value.length)),
            if (grid)
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: pad),
                sliver: SliverGrid.builder(
                  gridDelegate: gridLayout,
                  itemCount: e.value.length,
                  itemBuilder: (_, i) => tile(e.value[i]),
                ),
              )
            else
              SliverList.builder(itemCount: e.value.length, itemBuilder: (_, i) => tile(e.value[i])),
          ],
          if (!StoreBuild.on && showInvites && !friends) const SliverToBoxAdapter(child: InviteCodeCard()),
          SliverToBoxAdapter(child: SizedBox(height: t.space(6))),
        ],
      );
    });
  }
}

class _ContactTile extends StatelessWidget {
  const _ContactTile({
    required this.person, required this.ways, required this.view, required this.query,
    required this.onPress, required this.onMenu, required this.onReach,
  });

  final Someone person;
  final List<Reach> ways;
  final _ContactView view;
  final String query;
  final VoidCallback onPress, onMenu;
  final ValueChanged<Reach> onReach;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final card = view == _ContactView.cards;
    final grouped = view == _ContactView.networks;
    final accounts = ways.map((r) => r.contact).whereType<InboxContact>();
    final account = accounts.where((c) => contactAnswers(c, query)).firstOrNull ?? accounts.firstOrNull;
    final specific = grouped || ways.length == 1;
    final name = grouped && account != null ? account.name : person.name;
    final address = account != null && (specific || person.number == null)
        ? '${account.network}:${account.id}' : person.number ?? '';
    final face = Person(address: address, name: name, photo: (specific ? account?.avatar : null) ?? person.photo);
    final preferred = account != null && (specific || (query.isNotEmpty && contactAnswers(account, query)));
    final detail = preferred
        ? account.handle ?? account.number ?? (account.name != name ? account.name : null)
        : person.number ?? account?.handle;
    final sub = [
      if (detail != null && detail != name) detail,
      if (preferred && account.workspaceName != null) account.workspaceName!,
      if (!preferred && person.label?.isNotEmpty == true) person.label!,
    ].join(' · ');
    final services = [for (final r in ways) _routeName(person, r)];
    final line = sub.isNotEmpty ? sub : services.join(' · ');
    final title = Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'semibold'));
    final subtitle = Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')));
    Widget avatar(bool active) => FaceToProfile(
      address: address, name: name,
      child: Avatar(people: [face], size: card ? 68 : grouped ? 36 : 44).onActivation(context, ControlEffect.contact, active),
    );

    return GlacierPressable(
      onPressed: onPress,
      onLongPress: onMenu,
      semanticLabel: [name, ...services].join(', '),
      builder: (context, state) {
        final lit = state.hovered || state.pressed || state.focused;
        final bg = t.color(lit ? 'app-paper-3' : 'app-paper-2');
        final radius = card ? 18.0 : 12.0;
        return GlacierFocusRing(
          visible: state.focused,
          radius: radius,
          child: AnimatedContainer(
            duration: UiMotion.of(context).time(120),
            margin: card ? null : EdgeInsets.symmetric(horizontal: t.space(2)),
            decoration: BoxDecoration(
              color: card || lit ? bg : const Color(0x00000000),
              borderRadius: BorderRadius.circular(radius),
            ),
            padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: card ? 10 : 11),
            child: card
                ? Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    avatar(lit),
                    const SizedBox(height: 12),
                    title,
                    const SizedBox(height: 3),
                    subtitle,
                    const SizedBox(height: 10),
                    _RouteButtons(person: person, ways: ways, card: true, onReach: onReach, more: onPress),
                  ])
                : Row(spacing: t.space(3), children: [
                    avatar(lit),
                    Expanded(child: Column(
                      mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
                      children: [title, if (line.isNotEmpty && !(grouped && sub.isEmpty)) ...[const SizedBox(height: 2), subtitle]],
                    )),
                    if (grouped)
                      AppIcon(Lucide.messageSquare, size: 17, wash: false, color: t.color(lit ? 'app-ink' : 'app-ink-3'))
                    else
                      _RouteButtons(person: person, ways: ways, card: false, onReach: onReach, more: onPress),
                  ]),
          ),
        );
      },
    );
  }
}

/// Keep individual routes tappable without letting a long list of networks
/// crowd out the name. The remaining routes open in the same chooser as the row.
class _RouteButtons extends StatelessWidget {
  const _RouteButtons({required this.person, required this.ways, required this.card, required this.onReach, required this.more});
  final Someone person;
  final List<Reach> ways;
  final bool card;
  final ValueChanged<Reach> onReach;
  final VoidCallback more;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget button(Reach? r, int extra) {
      final label = r == null ? 'Show all ways to message ${person.name}' : 'Message on ${_routeName(person, r)}';
      return HoverTip(
        message: label,
        end: !card,
        child: GlacierPressable(
          semanticLabel: label,
          onPressed: () => r == null ? more() : onReach(r),
          builder: (_, state) => Container(
            height: 38, width: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: state.hovered || state.pressed || state.focused ? t.controlRule
                  : card ? t.color('app-paper') : null,
            ),
            child: r == null
                ? Text('+$extra', style: pageText(t, t.fontSize('sm'), weight: 'semibold'))
                : _sourceMark(t, r.contact?.network ?? (person.friend ? 'friends' : 'text'), 21),
          ),
        ),
      );
    }

    return LayoutBuilder(builder: (context, bounds) {
      final width = bounds.hasBoundedWidth ? bounds.maxWidth : MediaQuery.sizeOf(context).width;
      final max = card ? ((width + 4) / 42).floor().clamp(1, 4) : width < 365 ? 2 : 3;
      final take = ways.length <= max ? ways.length : max - 1;
      return Row(mainAxisSize: MainAxisSize.min, spacing: card ? 4 : 0, children: [
        for (final r in ways.take(take)) button(r, 0),
        if (take < ways.length) button(null, ways.length - take),
      ]);
    });
  }
}
