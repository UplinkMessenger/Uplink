// The Roles page of a circle's settings: a table of roles against permissions, where each cell can be switched.
// Part of lib/ui/circles/circle_settings.dart. Each switch is reviewed first, by access_menu.dart beside it.
part of 'circle_settings.dart';

class _AccessButton extends StatelessWidget {
  const _AccessButton(this.label, this.icon, this.press, {super.key, this.primary = false});
  final String label;
  final LucideIcon icon;
  final VoidCallback press;
  final bool primary;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = t.color(primary ? 'app-paper' : 'app-ink');
    return GlacierPressable(
      onPressed: press,
      semanticLabel: label,
      builder: (context, s) => GlacierFocusRing(
        radius: 8,
        visible: s.focused,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: primary ? t.color('app-ink') : t.color('app-paper-2'),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: t.color('app-rule')),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(icon, size: 15, color: ink, wash: false),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  style: pageText(t, t.fontSize('sm'), weight: 'medium', color: ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const _columns = [
  (CirclePerm.write, 'Write', Lucide.messageSquare),
  (CirclePerm.files, 'Files', Lucide.file),
  (CirclePerm.voice, 'Talk', Lucide.mic),
  (CirclePerm.invite, 'Invite', Lucide.userPlus),
  (CirclePerm.claude, 'Claude', Lucide.sparkles),
  (CirclePerm.codex, 'Codex', Lucide.code),
  (CirclePerm.roles, 'Roles', Lucide.shieldCheck),
  (CirclePerm.spaces, 'Spaces', Lucide.listOrdered),
  (CirclePerm.circle, 'Circle', Lucide.settings),
];

class _RolesList extends StatefulWidget {
  const _RolesList({required this.circle, required this.onOpen});
  final Circle circle;
  final ValueChanged<_Open> onOpen;
  @override
  State<_RolesList> createState() => _RolesListState();
}

class _RolesListState extends State<_RolesList> {
  String _group = 'All', _query = '';
  String? _selected;
  int _page = 0;
  final circles = Circles.instance;
  Circle get c => widget.circle;

  void _newRole([CircleRole? source]) {
    final snapshot = c;
    askCircleWords(
      context,
      title: source == null ? 'New role' : 'Duplicate ${source.name}',
      then: (name) async {
        final role = CircleRole.make(
          name,
          hue: source?.hue ?? circleHues[snapshot.manifest.roles.length % circleHues.length],
          perms: source?.perms ?? const {},
        );
        final ok = circles.currentAccess(snapshot) && await circles.saveRole(snapshot, role);
        if (!mounted) return;
        if (!ok) return toast(context, 'Couldn’t create the role', tone: GlacierToastTone.danger);
        widget.onOpen((kind: 'role', id: role.id));
      },
    );
  }

  Future<void> _move(CircleRole r, int to) async {
    final ok = await circles.moveRole(c, r.id, to);
    if (!mounted) return;
    if (ok) {
      setState(() => _selected = r.id);
    } else {
      toast(context, 'Move roles only below your highest role.', tone: GlacierToastTone.danger);
    }
  }

  void _review(CircleRole? role, CirclePerm p) {
    final snapshot = c;
    final m = snapshot.manifest;
    final next = {...?role?.perms, if (role == null) ...m.everyone};
    final give = next.add(p);
    if (!give) next.remove(p);
    final who = role == null ? 'Everyone in ${c.name}' : _count(m.holdersOf(role.id), 'member', 'members');
    final signing = role != null && role.signs != next.any((x) => x.signs);
    setState(() => _selected = role?.id);
    reviewAccess(
      context,
      '${role?.name ?? "@everyone"} · ${p.label}',
      [
        '${p.blurb}\n$who · ${give ? "Grant" : "Remove grant"}',
        if (signing)
          give ? 'This gives holders admin signing authority.' : 'Holders without another admin role will lose signing authority.',
        if (!give && !p.signs) 'Other roles, @everyone and space permissions may still grant access.',
      ].join('\n\n'),
      'Apply changes',
      () async =>
          circles.currentAccess(snapshot) &&
          await (role == null ? circles.setEveryone(snapshot, next) : circles.saveRole(snapshot, role.copyWith(perms: next))),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final t = context.tokens;
      final m = c.manifest;
      final all = m.roles;
      final people = circlePeople(c);
      final assignments = m.roleAssignments;
      final me = circles.signer?.id ?? '';
      final owner = me == m.ownerId;
      final manage = circles.can(c, CirclePerm.roles);
      final top = m.rankOf(me);
      final ink = t.color('app-ink'), quiet = t.color('app-ink-3'), rule = t.color('app-rule');
      final accent = t.color('app-accent');
      final small = pageText(t, t.fontSize('sm'), color: quiet);
      final medium = pageText(t, t.fontSize('sm'), weight: 'medium', color: ink);
      final narrow = box.maxWidth < 530;
      final first = (box.maxWidth * .26).clamp(box.maxWidth < 340 ? 153.0 : 184.0, 270.0);
      final available = _columns.where((col) {
        final n = col.$1;
        final ai = n == CirclePerm.claude || n == CirclePerm.codex;
        final group = n.signs
            ? 'Admin'
            : ai
            ? 'Assistants'
            : 'Participation';
        return (_group == 'All' || _group == group) && '${col.$2} ${n.node} ${n.label}'.toLowerCase().contains(_query.trim().toLowerCase());
      }).toList();
      final capacity = ((box.maxWidth - first - 2) / 62).floor().clamp(1, 9);
      final pages = (available.length / capacity).ceil().clamp(1, 9);
      final page = _page.clamp(0, pages - 1);
      final columns = available.skip(page * capacity).take(capacity).toList();
      final selected = all.where((r) => r.id == _selected).firstOrNull ?? all.firstOrNull;
      final holders = [
        for (final p in people)
          if (assignments[p.id]?.contains(selected?.id) ?? false) p,
      ];
      final search = GlacierSearchField(
        placeholder: 'Find permission',
        value: _query,
        onValueChange: (v) => setState(() {
          _page = 0;
          _query = v;
        }),
      );
      final filter = GlacierSegmentedControl(
        fullWidth: true,
        ariaLabel: 'Permission group',
        value: _group,
        size: GlacierSegmentedSize.sm,
        options: [
          for (final g in ['All', 'Participation', 'Assistants', 'Admin'])
            GlacierSegmentedOption(
              value: g,
              label: Text(
                narrow && g == 'Participation'
                    ? 'Basic'
                    : narrow && g == 'Assistants'
                    ? 'AI'
                    : g,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onValueChange: (v) => setState(() {
          _group = v;
          _page = 0;
        }),
      );
      void open(String id, {bool members = false}) => widget.onOpen((kind: members ? 'holders' : 'role', id: id));
      Widget track(Widget start, List<Widget> cells, {bool active = false, double height = 60}) {
        return Container(
          height: height,
          decoration: BoxDecoration(
            color: active ? accent.withValues(alpha: .12) : null,
            border: Border(
              top: BorderSide(color: rule, width: .7),
              left: BorderSide(color: active ? accent : const Color(0x00000000), width: 2),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: first - 2, child: start),
              for (final (i, cell) in cells.indexed)
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: i == 0 || columns[i].$1.signs != columns[i - 1].$1.signs
                          ? BorderDirectional(start: BorderSide(color: rule, width: .7))
                          : null,
                      color: columns[i].$1.signs ? accent.withValues(alpha: .055) : null,
                    ),
                    child: cell,
                  ),
                ),
            ],
          ),
        );
      }

      Widget row({CircleRole? role, int index = -1, CirclePerson? fixed}) {
        final everyone = role == null && fixed == null;
        final name =
            role?.name ??
            (everyone
                ? '@everyone'
                : fixed!.owner
                ? 'Owner'
                : 'Admin · ${fixed.name}');
        final canMove = role != null && m.mayManageRole(me, role.id);
        final editable = manage && fixed == null && (everyone || canMove && (owner || !role.signs));
        final grants = role?.perms ?? (everyone ? m.everyone : CirclePerm.values.toSet());
        final count = role == null ? people.length : m.holdersOf(role.id);
        final up = canMove && index > 0 && index - 1 > top;
        final down = canMove && index < all.length - 1;
        void edit() => fixed == null ? open(role?.id ?? CircleManifest.everyoneId) : circleMemberActions(context, c, fixed);
        void menu() {
          if (role == null) return edit();
          final id = role.id;
          setState(() => _selected = id);
          showChoices(
            context,
            title: name,
            choices: [
              Choice(editable ? 'Edit role' : 'See role', Lucide.pencil, edit),
              Choice('Manage members', Lucide.users, () => open(id, members: true)),
              if (up) Choice('Move up', Lucide.arrowUp, () => _move(role, index - 1)),
              if (down) Choice('Move down', Lucide.arrowDown, () => _move(role, index + 1)),
              if (editable && all.length < circleRolesMax) Choice('Duplicate role', Lucide.copy, () => _newRole(role)),
              if (editable) Choice('Delete role', Lucide.trash2, () => _confirmDeleteRole(context, c, role), danger: true),
            ],
          );
        }

        final key = role != null
            ? 'circle-role-${role.id}'
            : everyone
            ? 'circle-role-everyone'
            : fixed!.owner
            ? 'circle-role-owner'
            : 'circle-role-admin-${fixed.id}';
        final label = Focus(
          skipTraversal: true,
          onKeyEvent: (_, event) {
            if (role == null || event is! KeyDownEvent || !HardwareKeyboard.instance.isAltPressed) return KeyEventResult.ignored;
            if (up && event.logicalKey == LogicalKeyboardKey.arrowUp) {
              _move(role, index - 1);
              return KeyEventResult.handled;
            }
            if (down && event.logicalKey == LogicalKeyboardKey.arrowDown) {
              _move(role, index + 1);
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: MenuTarget(
            mouse: false,
            open: menu,
            child: GlacierPressable(
              key: ValueKey(key),
              semanticLabel: name,
              onPressed: edit,
              onLongPress: menu,
              builder: (context, s) => GlacierFocusRing(
                visible: s.focused,
                radius: 6,
                offset: -3,
                child: ColoredBox(
                  color: s.pressed ? t.color('app-paper-3') : const Color(0x00000000),
                  child: Row(
                    children: [
                      if (canMove)
                        ReorderableDragStartListener(
                          index: index,
                          child: Semantics(
                            label: 'Drag $name to move it',
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 16),
                              child: AppIcon(Lucide.gripVertical, size: 16, color: quiet),
                            ),
                          ),
                        )
                      else
                        SizedBox(
                          width: 30,
                          child: Center(child: AppIcon(Lucide.lock, size: 13, color: quiet)),
                        ),
                      if (role != null)
                        RoleDot(hue: role.hue, size: 10)
                      else
                        AppIcon(
                          everyone
                              ? Lucide.users
                              : fixed!.owner
                              ? Lucide.crown
                              : Lucide.shield,
                          size: 14,
                          color: quiet,
                        ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: medium),
                      ),
                      if (fixed != null && fixed.me) Text('You', style: small),
                      if (fixed == null && first > 175)
                        GlacierPressable(
                          onPressed: role == null ? edit : () => setState(() => _selected = role.id),
                          semanticLabel: '$count members of $name',
                          builder: (_, s) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 3),
                            child: Row(
                              children: [
                                AppIcon(Lucide.userRound, size: 12, color: quiet),
                                const SizedBox(width: 3),
                                Text('$count', style: small),
                              ],
                            ),
                          ),
                        ),
                      if (role != null)
                        IconTap(
                          key: ValueKey('circle-role-menu-${role.id}'),
                          icon: Lucide.ellipsis,
                          label: 'More for $name',
                          box: 32,
                          size: 16,
                          onPressed: menu,
                        )
                      else
                        const SizedBox(width: 10),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        return track(label, [
          for (final col in columns)
            _GrantCell(
              key: ValueKey('grant-$key-${col.$1.wire}'),
              role: name,
              perm: col.$1,
              granted: grants.contains(col.$1),
              fixed: fixed != null,
              review: editable && (!col.$1.signs || (owner && !everyone)) && (owner || circles.myPerms(c).contains(col.$1))
                  ? () => _review(role, col.$1)
                  : null,
            ),
        ], active: role != null && role.id == selected?.id);
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              Text(
                'Roles & permissions',
                style: pageText(t, t.fontSize('lg'), weight: 'semibold', color: ink),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _AccessButton(
                    'Check access',
                    Lucide.search,
                    () => showChoices(
                      context,
                      title: 'Check access',
                      choices: [
                        for (final p in people.where((p) => !p.guest))
                          Choice(p.name, Lucide.userRound, () => checkMember(context, c, p), hint: memberLabel(p)),
                      ],
                    ),
                  ),
                  if (manage && all.length < circleRolesMax)
                    _AccessButton('New role', Lucide.plus, () => _newRole(), primary: true, key: const ValueKey('circle-role-new')),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text('Drag roles to set rank. Select a permission to review its impact.', style: small),
          const SizedBox(height: 16),
          if (box.maxWidth > 690)
            Row(
              children: [
                SizedBox(width: 420, child: filter),
                const Spacer(),
                SizedBox(width: 210, child: search),
              ],
            )
          else ...[
            filter,
            const SizedBox(height: 8),
            search,
          ],
          const SizedBox(height: 12),
          if (pages > 1)
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text('Permissions ${page * capacity + 1}–${page * capacity + columns.length} of ${available.length}', style: small),
                IconTap(
                  icon: Lucide.chevronLeft,
                  label: 'Previous permissions',
                  box: 38,
                  onPressed: page > 0 ? () => setState(() => _page = page - 1) : null,
                ),
                IconTap(
                  icon: Lucide.chevronRight,
                  label: 'Next permissions',
                  box: 38,
                  onPressed: page + 1 < pages ? () => setState(() => _page = page + 1) : null,
                ),
              ],
            ),
          if (columns.isEmpty)
            Text('No matching permissions', style: small)
          else
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Container(
                decoration: BoxDecoration(
                  color: t.color('app-paper-2'),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: rule),
                ),
                child: Column(
                  children: [
                    if (!narrow)
                      SizedBox(
                        height: 29,
                        child: Row(
                          children: [
                            SizedBox(width: first),
                            for (final admin in [false, true])
                              if (columns.any((col) => col.$1.signs == admin))
                                Expanded(
                                  flex: columns.where((col) => col.$1.signs == admin).length,
                                  child: Container(
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: admin ? accent.withValues(alpha: .07) : null,
                                      border: BorderDirectional(start: BorderSide(color: rule, width: .7)),
                                    ),
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(admin ? 'Admin access' : 'Circle permissions', style: small),
                                    ),
                                  ),
                                ),
                          ],
                        ),
                      ),
                    track(
                      Padding(
                        padding: const EdgeInsetsDirectional.only(start: 13),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text('Role order', style: medium),
                            const SizedBox(height: 4),
                            Text('Highest first', style: small),
                          ],
                        ),
                      ),
                      [
                        for (final col in columns)
                          Semantics(
                            label: col.$1.label,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                AppIcon(col.$3, size: 15, color: col.$1.signs ? accent : quiet),
                                const SizedBox(height: 5),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(col.$2, style: medium),
                                ),
                              ],
                            ),
                          ),
                      ],
                      height: 62,
                    ),
                    for (final p in people)
                      if (p.owner || p.admin && p.roleId == null) row(fixed: p),
                    if (all.isNotEmpty)
                      ReorderableList(
                        key: const ValueKey('circle-roles-list'),
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: all.length,
                        proxyDecorator: (child, _, _) => ColoredBox(color: t.color('app-paper-3'), child: child),
                        onReorderItem: (from, to) {
                          if (from != to) _move(all[from], to);
                        },
                        itemBuilder: (_, i) => KeyedSubtree(
                          key: ValueKey(all[i].id),
                          child: row(role: all[i], index: i),
                        ),
                      ),
                    row(),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              for (final item in [(Lucide.check, 'Granted'), (Lucide.minus, 'No extra grant'), (Lucide.lock, 'Locked')])
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppIcon(item.$1, size: 14, color: item.$1 == Lucide.check ? t.online : quiet),
                    const SizedBox(width: 5),
                    Text(item.$2, style: small),
                  ],
                ),
              Text(owner ? 'You can manage all roles' : 'You can manage roles below your highest role', style: small),
            ],
          ),
          if (selected != null) ...[
            const SizedBox(height: 16),
            Container(height: 1, color: rule),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    RoleChip(name: selected.name, hue: selected.hue),
                    const SizedBox(height: 5),
                    Text(
                      'Rank ${all.indexOf(selected) + 1} of ${all.length} · ${_count(holders.length, "member", "members")} · ${selected.perms.length} grants',
                      style: small,
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _AccessButton('Manage members', Lucide.users, () => open(selected.id, members: true)),
                    _AccessButton('Display', Lucide.pencil, () => open(selected.id)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final p in holders.take(8))
                  RoleChip(name: p.name, hue: selected.hue, onPressed: () => circleMemberActions(context, c, p)),
              ],
            ),
          ],
        ],
      );
    },
  );
}

class _GrantCell extends StatelessWidget {
  const _GrantCell({super.key, required this.role, required this.perm, required this.granted, required this.fixed, required this.review});
  final String role;
  final CirclePerm perm;
  final bool granted, fixed;
  final VoidCallback? review;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final locked = review == null && !fixed;
    final label = '$role, ${perm.label}, ${granted ? "granted" : "no grant"}${review == null ? ", locked" : ""}';
    Widget mark(bool ringed) => Center(
      child: Container(
        width: 42,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: ringed ? Border.all(color: t.color('app-accent')) : null,
          color: fixed
              ? null
              : granted
              ? t.online.withValues(alpha: .16)
              : t.color('app-paper-3'),
        ),
        child: AppIcon(
          granted
              ? Lucide.check
              : locked
              ? Lucide.lock
              : Lucide.minus,
          size: locked && !granted ? 13 : 16,
          color: granted ? t.online : t.color('app-ink-3'),
          wash: false,
        ),
      ),
    );
    if (review == null) return Semantics(label: label, enabled: false, child: mark(false));
    return GlacierPressable(semanticLabel: label, onPressed: review, builder: (_, s) => mark(s.focused));
  }
}
