part of 'circles.dart';

/// Whether this device may write in [room]'s chat, or in [thread] where given (a feed's members comment there and
/// nowhere else: HangoutRoom.mayWriteIn): the space's roster, and in a circle its roles (CirclePerm.write).
bool spaceMayWrite(HangoutRoom room, {Circles? circles, String? thread}) => room.mayWriteIn(thread) && (circles ?? Circles.instance).allows(room.channel, CirclePerm.write);

/// Whether this device may send files in [room]'s chat (or [thread]): whoever may write there, and in a circle whose
/// roles let them share files (CirclePerm.files, on for everyone unless the owner took it off).
bool spaceMayAttach(HangoutRoom room, {Circles? circles, String? thread}) => spaceMayWrite(room, circles: circles, thread: thread) && (circles ?? Circles.instance).allows(room.channel, CirclePerm.files);

extension PermissionNode on CirclePerm {
  String get node => switch (this) {
    CirclePerm.write => 'chat.write',
    CirclePerm.files => 'files.share',
    CirclePerm.voice => 'voice.talk',
    CirclePerm.invite => 'members.invite',
    CirclePerm.claude => 'ai.claude',
    CirclePerm.codex => 'ai.codex',
    CirclePerm.delegate => 'agents.delegate',
    CirclePerm.circle => 'circle.manage',
    CirclePerm.roles => 'roles.manage',
    CirclePerm.spaces => 'spaces.manage',
  };
}

/// A step with a role: it is added, taken, or put in the place of a lower or a higher one.
typedef RoleAction = core.RoleStep;

/// What a person may change of what others may do. A change that was looked at first belongs to the record it was
/// looked at with: menus and the chat's commands go the same way, also for several people at once.
extension MemberAccess on Circles {
  Future<bool> grant(Circle c, String? role, CirclePerm right) => _change((it, work) => it.circleReviewedGrant(
    work: work, seed: c.seed, record: c.manifest.said, role: role, right: core.CircleRight.values[right.index],
  ));

  Future<bool> reviewedRole(Circle c, CircleRole role) => _change((it, work) => it.circleReviewedRole(
    work: work, seed: c.seed, record: c.manifest.said, role: (id: role.id, name: role.name, hue: role.hue, rights: CirclePerm.bitsOf(role.perms)),
  ));

  Future<bool> reviewedMember(Circle c, String id, {List<String>? roles, bool? admin}) => _change((it, work) => it.circleReviewedMember(
    work: work, seed: c.seed, record: c.manifest.said, id: id, roles: roles, admin: admin,
  ));

  bool canRemoveMember(Circle c, String member) => _rows[c.seed]?[member]?.remove ?? false;
  bool canEditMember(Circle c, String member) => _rows[c.seed]?[member]?.edit ?? false;
  bool canQuickEdit(Circle c, String member) => _rows[c.seed]?[member]?.quick ?? false;

  /// The steps that can be made for some of [members], by what each does and with which role, and for whom.
  Map<(RoleAction, String), Set<String>> roleSteps(Circle c, Iterable<String> members) => {
    for (final s in core.circleSteps(record: c.manifest.said, me: signer?.id ?? '', ids: [for (final id in members) if (canQuickEdit(c, id)) id])) (s.step, s.role): {...s.ids},
  };

  Future<bool> changeMemberRoles(Circle c, Set<String> members, RoleAction action, String role) async =>
      _change((it, work) => it.circleReviewedRoles(work: work, seed: c.seed, record: c.manifest.said, ids: [...members], step: action, role: role));

  /// The chat composer requires Write for attachments and assistant mentions.
  /// A files space has a separate list that can accept uploads without chat.
  bool requiresPost(CircleSpace space, CirclePerm n) => core.circleRequiresPost(Circles._kindOf(space.kind), core.CircleRight.values[n.index]);

  /// What [member] can be allowed by name in each space, and what can be taken back.
  Map<String, ({Set<CirclePerm> give, Set<CirclePerm> take})> spaceSteps(Circle c, String member) => !canQuickEdit(c, member)
      ? const {}
      : {
          for (final (i, s) in core.circleGives(record: c.manifest.said, me: signer?.id ?? '', id: member).indexed)
            c.spaces[i].seed: (give: CirclePerm.ofBits(s.give), take: CirclePerm.ofBits(s.take)),
        };

  Future<bool> changeNode(Circle c, String member, String space, CirclePerm perm, {required bool give}) async =>
      _change((it, work) => it.circleReviewedRight(work: work, seed: c.seed, record: c.manifest.said, id: member, space: space, right: core.CircleRight.values[perm.index], on: give));

  /// [c]'s record as it would be after such a change.
  CircleManifest? afterStep(Circle c, Iterable<String> members, RoleAction action, String role) =>
      _after(core.circleAfterStep(record: c.manifest.said, me: signer?.id ?? '', ids: [...members], step: action, role: role));
  CircleManifest? afterNode(Circle c, String member, String space, CirclePerm perm, {required bool give}) =>
      _after(core.circleAfterDirect(record: c.manifest.said, me: signer?.id ?? '', id: member, space: space, right: core.CircleRight.values[perm.index], on: give));

  CircleManifest? _after(core.CircleRecord? next) => next == null ? null : CircleManifest.read(next.said, me: signer?.id ?? '');
}
