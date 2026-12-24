// A circle member's menu of role changes, and the review that says what a change will do before it is signed.
// Part of lib/ui/circles/new_circle.dart.
part of 'new_circle.dart';

String memberLabel(CirclePerson p) => '${p.name} · ${p.id.substring(0, math.min(8, p.id.length))}';

String _held(CircleManifest m, String id) {
  final roles = m.rolesOf(id);
  return roles.isEmpty ? '@everyone' : roles.map((r) => r.name).join(', ');
}

void reviewAccess(BuildContext context, String title, String details, String apply, Future<bool> Function() save, {VoidCallback? done}) {
  final t = context.tokens;
  showChoices(
    context,
    header: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: pageText(t, t.fontSize('md'), weight: 'medium', color: t.color('app-ink')),
          ),
          const SizedBox(height: 8),
          Text(details, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
        ],
      ),
    ),
    choices: [
      Choice(apply, Lucide.check, () async {
        final ok = await save();
        if (!context.mounted) return;
        if (ok) done?.call();
        toast(
          context,
          ok ? 'Access updated' : 'Couldn’t apply this change. Check the latest roles and try again.',
          tone: ok ? GlacierToastTone.neutral : GlacierToastTone.danger,
        );
      }),
      Choice('Cancel', Lucide.x, () {}),
    ],
  );
}

extension ActionWords on RoleAction {
  String get label => switch (this) {
    RoleAction.add => 'Add role',
    RoleAction.remove => 'Remove role',
    RoleAction.promote => 'Promote',
    RoleAction.demote => 'Demote',
  };
  LucideIcon get icon => switch (this) {
    RoleAction.add => Lucide.userPlus,
    RoleAction.remove => Lucide.userMinus,
    RoleAction.promote => Lucide.arrowUp,
    RoleAction.demote => Lucide.arrowDown,
  };
}

Iterable<CircleRole> destinations(Circle c, RoleAction action) sync* {
  yield* action == RoleAction.promote ? c.manifest.roles.reversed : c.manifest.roles;
  if (action == RoleAction.demote) yield const CircleRole(id: CircleManifest.everyoneId, name: '@everyone');
}

void reviewRoles(
  BuildContext context,
  Circles circles,
  Circle c,
  List<CirclePerson> people,
  RoleAction action,
  CircleRole role, {
  VoidCallback? done,
}) {
  final m = c.manifest;
  final before = m.roleAssignments;
  final changes = <String, List<String>>{};
  for (final p in people) {
    final next = circles.roleResult(c, p.id, action, role.id);
    if (next == null) {
      toast(context, 'This role change is unavailable.', tone: GlacierToastTone.danger);
      return;
    }
    changes[p.id] = next;
  }
  final after = m.next(extra: m.withRoles(assignments: {...before, ...changes}));
  final lines = <String>[];
  for (final p in people) {
    final old = m.permsOf(p.id), now = after.permsOf(p.id);
    final gains = now.difference(old), losses = old.difference(now);
    lines.add(
      [
        memberLabel(p),
        '${_held(m, p.id)} → ${_held(after, p.id)}',
        if (gains.isNotEmpty) '+ ${gains.map((x) => x.label).join(', ')}',
        if (losses.isNotEmpty) '− ${losses.map((x) => x.label).join(', ')}',
        if (gains.isEmpty && losses.isEmpty) 'No change to circle permissions',
        for (final s in c.spaces.where((s) => !s.isBlend && m.overrides.containsKey(s.seed)))
          if (CirclePerm.inSpace(s.kind).any((n) => m.permsIn(p.id, s.seed).contains(n) != after.permsIn(p.id, s.seed).contains(n)))
            '#${s.name} permissions change',
      ].join('\n'),
    );
  }
  reviewAccess(
    context,
    '${action.label} · ${role.name}',
    lines.join('\n\n'),
    'Apply changes',
    () => circles.changeMemberRoles(c, changes.keys.toSet(), action, role.id),
    done: done,
  );
}

/// Mixed bulk selection only changes the members who need it. Their
/// identities and exact resulting roles are listed before publication.
void chooseRole(BuildContext context, Circle c, List<CirclePerson> people, RoleAction action, {VoidCallback? done}) {
  final circles = Circles.instance;
  final choices = <Choice>[];
  for (final r in destinations(c, action)) {
    final affected = [
      for (final p in people)
        if (circles.roleResult(c, p.id, action, r.id) != null) p,
    ];
    if (affected.isEmpty) continue;
    choices.add(
      Choice(
        r.name,
        action.icon,
        () => reviewRoles(context, circles, c, affected, action, r, done: done),
        mark: RoleDot(hue: r.hue, size: 12),
        hint: people.length > 1 ? '${affected.length} of ${people.length} selected' : '${r.perms.length} permissions',
      ),
    );
  }
  if (choices.isEmpty) return toast(context, 'No eligible roles for this selection.');
  showChoices(context, title: action.label, choices: choices);
}

bool _allowed(CircleManifest m, String id, CircleSpace s, CirclePerm n) =>
    m.permsIn(id, s.seed).contains(n) &&
    (n != CirclePerm.write || !readOnlyOf(s) || m.writesReadOnly(id)) &&
    (!Circles.instance.requiresPost(s, n) || _allowed(m, id, s, CirclePerm.write));

String _why(CircleManifest m, String id, CircleSpace s, CirclePerm n) {
  if (Circles.instance.requiresPost(s, n) && !_allowed(m, id, s, CirclePerm.write)) return 'Requires chat.write';
  if (m.canSign(id)) return 'Admin access · circle permissions';
  if (n == CirclePerm.voice && s.adminsOnly) return 'Admins-only call';
  if (n == CirclePerm.write && readOnlyOf(s)) return 'Read-only space';
  if (m.directAccess(id, s).contains(n)) return 'Direct grant';
  final roles = m.rolesOf(id);
  for (final state in [PermOverride.allow, PermOverride.deny]) {
    final r = roles.where((r) => m.overrideOf(s.seed, r.id).of(n) == state).firstOrNull;
    if (r != null) return 'Space override · ${r.name}';
  }
  if (m.overrideOf(s.seed, CircleManifest.everyoneId).of(n) != PermOverride.inherit) return 'Space override · @everyone';
  if (m.everyone.contains(n)) return '@everyone';
  return roles.where((r) => r.perms.contains(n)).firstOrNull?.name ?? 'No grant';
}

void reviewNode(
  BuildContext context,
  Circles circles,
  Circle c,
  CirclePerson p,
  CircleSpace space,
  CirclePerm n,
  String verb, {
  VoidCallback? done,
}) {
  final m = c.manifest;
  final title = '${memberLabel(p)} · #${space.name}';
  final status = _allowed(m, p.id, space, n) ? 'Allowed' : 'Blocked';
  final why = _why(m, p.id, space, n);
  if (verb == 'check') {
    showChoices(
      context,
      title: title,
      choices: [
        Choice('${n.label} · $status', Lucide.shieldCheck, () {}, hint: why),
        if (circles.canChangeNode(c, p.id, space.seed, n, give: status == 'Blocked'))
          Choice(
            status == 'Blocked' ? 'Grant permission' : 'Revoke direct grant',
            Lucide.slidersHorizontal,
            () => reviewNode(context, circles, c, p, space, n, status == 'Blocked' ? 'grant' : 'revoke'),
          ),
      ],
    );
    return;
  }
  final give = verb == 'grant';
  final after = m.next(extra: m.withDirectAccess(p.id, space, n, give));
  final next = _allowed(after, p.id, space, n) ? 'Allowed' : 'Blocked';
  reviewAccess(
    context,
    title,
    '${n.node}\n$status · $why\n→ $next · ${_why(after, p.id, space, n)}\nOnly in #${space.name}.',
    give ? 'Grant permission' : 'Revoke direct grant',
    () => circles.changeNode(c, p.id, space.seed, n, give: give),
    done: done,
  );
}

void checkMember(BuildContext context, Circle c, CirclePerson p) {
  final circles = Circles.instance;
  final m = c.manifest;
  final spaces = c.spaces.where((s) => !s.isBlend);
  if (spaces.isEmpty) return toast(context, 'No individual spaces to check.');
  showChoices(
    context,
    title: 'Check access · ${p.name}',
    choices: [
      for (final s in spaces)
        Choice('#${s.name}', Lucide.shield, () {
          showChoices(
            context,
            title: '${p.name} · #${s.name}',
            choices: [
              for (final n in CirclePerm.inSpace(s.kind))
                Choice(n.label, _allowed(m, p.id, s, n) ? Lucide.check : Lucide.minus, () {
                  final give = !m.directAccess(p.id, s).contains(n);
                  reviewNode(
                    context,
                    circles,
                    c,
                    p,
                    s,
                    n,
                    circles.canChangeNode(c, p.id, s.seed, n, give: give) ? (give ? 'grant' : 'revoke') : 'check',
                  );
                }, hint: '${_allowed(m, p.id, s, n) ? "Allowed" : "Blocked"} · ${_why(m, p.id, s, n)}'),
            ],
          );
        }, hint: m.directAccess(p.id, s).isEmpty ? null : '${m.directAccess(p.id, s).length} direct grants'),
    ],
  );
}

List<Choice> memberAccessChoices(BuildContext context, Circle c, CirclePerson p) {
  final circles = Circles.instance;
  if (p.guest || !circles.can(c, CirclePerm.roles)) return [];
  final edit = circles.canQuickEdit(c, p.id);
  return [
    if (edit)
      for (final a in RoleAction.values)
        if (destinations(c, a).any((r) => circles.roleResult(c, p.id, a, r.id) != null))
          Choice(a.label, a.icon, () => chooseRole(context, c, [p], a)),
    Choice(
      'Check access',
      Lucide.shieldCheck,
      () => checkMember(context, c, p),
      hint: edit ? 'Grant or revoke permissions by space' : null,
    ),
  ];
}

void circleMemberActions(BuildContext context, Circle c, CirclePerson p) {
  final have = Circles.instance.bySeed(c.seed) ?? c;
  showChoices(
    context,
    title: memberLabel(p),
    choices: [
      Choice('View profile', Lucide.userRound, () => circlePersonMenu(context, have, p), hint: _held(have.manifest, p.id)),
      ...circlePersonChoices(context, have, p),
    ],
  );
}
