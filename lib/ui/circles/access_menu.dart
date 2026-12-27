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

CircleRole commandRole(Circle c, String id) => id == CircleManifest.everyoneId
    ? const CircleRole(id: CircleManifest.everyoneId, name: '@everyone')
    : c.manifest.roles[core.screenPersonIndex([for (final role in c.manifest.roles) role.id], id)!];

Iterable<CircleRole> destinations(Circle c, RoleAction action) =>
    core.circleDestinations([for (final r in c.manifest.roles) r.id], action).map((id) => commandRole(c, id));

void reviewRoles(
  BuildContext context,
  Circles circles,
  Circle c,
  List<CirclePerson> people,
  RoleAction action,
  CircleRole role, {
  VoidCallback? done,
}) {
  final m = c.manifest, ids = {for (final p in people) p.id};
  final after = circles.afterStep(c, ids, action, role.id);
  if (after == null) {
    toast(context, 'This role change is unavailable.', tone: GlacierToastTone.danger);
    return;
  }
  final lines = <String>[];
  final effects = core.circleEffects(before: m.said, after: after.said, ids: [for (final p in people) p.id]);
  for (final (i, p) in people.indexed) {
    final effect = effects[i], gains = CirclePerm.ofBits(effect.gains), losses = CirclePerm.ofBits(effect.losses);
    lines.add(
      [
        memberLabel(p),
        '${_held(m, p.id)} → ${_held(after, p.id)}',
        if (gains.isNotEmpty) '+ ${gains.map((x) => x.label).join(', ')}',
        if (losses.isNotEmpty) '− ${losses.map((x) => x.label).join(', ')}',
        if (gains.isEmpty && losses.isEmpty) 'No change to circle permissions',
        for (final name in effect.spaces) '#$name permissions change',
      ].join('\n'),
    );
  }
  reviewAccess(
    context,
    '${action.label} · ${role.name}',
    lines.join('\n\n'),
    'Apply changes',
    () => circles.changeMemberRoles(c, ids, action, role.id),
    done: done,
  );
}

/// Mixed bulk selection only changes the members who need it. Their
/// identities and exact resulting roles are listed before publication.
void chooseRole(BuildContext context, Circle c, List<CirclePerson> people, RoleAction action, {VoidCallback? done}) {
  final circles = Circles.instance;
  final choices = <Choice>[], steps = circles.roleSteps(c, [for (final p in people) p.id]);
  for (final r in destinations(c, action)) {
    final able = steps[(action, r.id)];
    if (able == null) continue;
    final rows = core.screenSelected([for (final p in people) p.id], able.toList());
    final affected = [for (final i in rows) people[i]];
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

core.CircleAnswer _answer(Circles circles, Circle c, CircleManifest m, String id, CircleSpace s, CirclePerm n) => core.circleExplain(
  record: m.said, me: circles.signer?.id ?? '', id: id, seed: s.seed,
  right: core.CircleRight.values[n.index], quick: circles.canQuickEdit(c, id),
)!;

String _why(core.CircleAnswer answer) => switch (answer.basis) {
  core.CircleBasis.post => 'Requires chat.write',
  core.CircleBasis.admin => 'Admin access · circle permissions',
  core.CircleBasis.call => 'Admins-only call',
  core.CircleBasis.readOnly => 'Read-only space',
  core.CircleBasis.direct => 'Direct grant',
  core.CircleBasis.override => 'Space override · ${answer.role}',
  core.CircleBasis.everyone => '@everyone',
  core.CircleBasis.role => answer.role,
  core.CircleBasis.missing => 'No grant',
};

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
  final m = c.manifest, answer = _answer(circles, c, c.manifest, p.id, space, n);
  final title = '${memberLabel(p)} · #${space.name}';
  final status = answer.allowed ? 'Allowed' : 'Blocked';
  final why = _why(answer);
  if (verb == 'check') {
    showChoices(
      context,
      title: title,
      choices: [
        Choice('${n.label} · $status', Lucide.shieldCheck, () {}, hint: why),
        if (answer.toggle case final give?)
          Choice(
            give ? 'Grant permission' : 'Revoke direct grant',
            Lucide.slidersHorizontal,
            () => reviewNode(context, circles, c, p, space, n, give ? 'grant' : 'revoke'),
          ),
      ],
    );
    return;
  }
  final give = verb == 'grant';
  final after = circles.afterNode(c, p.id, space.seed, n, give: give) ?? m;
  final changed = _answer(circles, c, after, p.id, space, n);
  final next = changed.allowed ? 'Allowed' : 'Blocked';
  reviewAccess(
    context,
    title,
    '${n.node}\n$status · $why\n→ $next · ${_why(changed)}\nOnly in #${space.name}.',
    give ? 'Grant permission' : 'Revoke direct grant',
    () => circles.changeNode(c, p.id, space.seed, n, give: give),
    done: done,
  );
}

void checkMember(BuildContext context, Circle c, CirclePerson p) {
  final circles = Circles.instance;
  final m = c.manifest;
  final rows = core.screenCircleRows([for (final s in c.spaces) s.isBlend], false);
  final spaces = [for (final i in rows) c.spaces[i]];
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
                _permissionChoice(context, circles, c, p, s, n),
            ],
          );
        }, hint: m.directAccess(p.id, s).isEmpty ? null : '${m.directAccess(p.id, s).length} direct grants'),
    ],
  );
}

Choice _permissionChoice(BuildContext context, Circles circles, Circle c, CirclePerson p, CircleSpace s, CirclePerm n) {
  final answer = _answer(circles, c, c.manifest, p.id, s, n);
  final verb = switch (answer.offer) { true => 'grant', false => 'revoke', null => 'check' };
  return Choice(n.label, answer.allowed ? Lucide.check : Lucide.minus, () {
    reviewNode(context, circles, c, p, s, n, verb);
  }, hint: '${answer.allowed ? "Allowed" : "Blocked"} · ${_why(answer)}');
}

List<Choice> memberAccessChoices(BuildContext context, Circle c, CirclePerson p) {
  final circles = Circles.instance;
  if (!core.screenCircleRoles(p.guest, circles.can(c, CirclePerm.roles))) return [];
  final edit = circles.canQuickEdit(c, p.id), steps = circles.roleSteps(c, [p.id]);
  final actions = core.screenSelected([for (final a in RoleAction.values) a.name], [for (final step in steps.keys) step.$1.name]);
  return [
    if (edit)
      for (final a in actions.map((i) => RoleAction.values[i]))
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
