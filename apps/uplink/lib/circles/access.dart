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

enum RoleAction { add, remove, promote, demote }

/// A reviewed change belongs to one signed snapshot. Both menus and chat
/// use these operations, including when several people are selected.
extension MemberAccess on Circles {
  bool currentAccess(Circle c) => bySeed(c.seed)?.manifest.raw == c.manifest.raw;

  bool canEditMember(Circle c, String member) {
    final m = c.manifest;
    final actor = signer?.id;
    return actor != null &&
        member.isNotEmpty &&
        member != actor &&
        member != m.ownerId &&
        !isOut(c, member) &&
        m.permsOf(actor).contains(CirclePerm.roles) &&
        m.rankOf(actor) < m.rankOf(member);
  }

  bool canQuickEdit(Circle c, String member) =>
      canEditMember(c, member) &&
      !c.manifest.canSign(member) &&
      !c.manifest.rolesOf(member).any((r) => r.signs) &&
      (_seen[c.seed]?.containsKey(member) == true || _knownIn(c).contains(member)) &&
      sameAs(member) == member;

  /// An explicit destination replaces only the highest role. Another
  /// retained role must not silently outrank a demotion's destination.
  List<String>? roleResult(Circle c, String member, RoleAction action, String roleId) {
    if (!canQuickEdit(c, member)) return null;
    final m = c.manifest;
    final roles = m.roles;
    final held = m.rolesOf(member);
    final rank = roles.indexWhere((r) => r.id == roleId);
    final top = m.rankOf(member);
    final everyone = roleId == CircleManifest.everyoneId;
    if (everyone) {
      if (action != RoleAction.demote || held.length != 1) return null;
      return [];
    }
    if (rank < 0 || roles[rank].signs || !m.mayManageRole(signer!.id, roleId)) return null;
    final next = {for (final r in held) r.id};
    if (action == RoleAction.remove) {
      if (!next.remove(roleId)) return null;
    } else {
      if (!myPerms(c).containsAll(roles[rank].perms)) return null;
      if (action == RoleAction.add && next.contains(roleId)) return null;
      if (action == RoleAction.promote && rank >= top) return null;
      if (action == RoleAction.demote && (rank <= top || held.skip(1).any((r) => roles.indexWhere((x) => x.id == r.id) < rank))) {
        return null;
      }
      if (action != RoleAction.add && held.isNotEmpty) next.remove(held.first.id);
      next.add(roleId);
    }
    return [
      for (final r in roles)
        if (next.contains(r.id)) r.id,
    ];
  }

  Future<bool> changeMemberRoles(Circle c, Set<String> members, RoleAction action, String roleId) {
    if (!currentAccess(c) || members.isEmpty) return Future.value(false);
    final assignments = {...c.manifest.roleAssignments};
    for (final member in members) {
      final after = roleResult(c, member, action, roleId);
      if (after == null) return Future.value(false);
      assignments[member] = after;
    }
    return _publish(c, (m) => m.next(extra: m.withRoles(assignments: assignments)));
  }

  /// The chat composer requires Write for attachments and assistant mentions.
  /// A files space has a separate list that can accept uploads without chat.
  bool requiresPost(CircleSpace space, CirclePerm n) =>
      n == CirclePerm.claude || n == CirclePerm.codex || n == CirclePerm.delegate || (n == CirclePerm.files && space.kind == SpaceKind.text);

  bool canChangeNode(Circle c, String member, String seed, CirclePerm perm, {required bool give}) {
    final space = c.space(seed);
    if (space == null || space.isBlend || perm.signs || !CirclePerm.inSpace(space.kind).contains(perm) || !canQuickEdit(c, member)) {
      return false;
    }
    final m = c.manifest;
    if (m.directAccess(member, space).contains(perm)) return !give;
    if (!give || !m.permsIn(signer!.id, seed).contains(perm) || m.permsIn(member, seed).contains(perm)) return false;
    if (perm == CirclePerm.voice && space.adminsOnly) return false;
    if (perm == CirclePerm.write && readOnlyOf(space)) return false;
    if (requiresPost(space, perm) && (readOnlyOf(space) || !m.permsIn(member, seed).contains(CirclePerm.write))) return false;
    return true;
  }

  Future<bool> changeNode(Circle c, String member, String seed, CirclePerm perm, {required bool give}) {
    if (!currentAccess(c) || !canChangeNode(c, member, seed, perm, give: give)) return Future.value(false);
    return _publish(c, (m) => m.next(extra: m.withDirectAccess(member, c.space(seed)!, perm, give)));
  }
}
