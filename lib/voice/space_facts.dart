import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;

import '../circles/circles.dart';
import '../wallet/wallet.dart' show Wallet;
import 'hangout.dart';
import 'voice.dart' show VoiceChannel;

/// What [all] knows of [space], for its room to go by ([HangoutRoom.facts]).
core.RoomFacts factsFrom(Circles all, VoiceChannel space) {
  if (space.circle == null) return HangoutRoom.openToAll;
  final list = all.circleOf(space)?.manifest;
  final rights = list == null ? _none : _rightsIn(space, list, all);
  final blend = space.blend ? all.blends : null;
  final host = blend?.hostOwnerOf(space.seed) ?? '';
  final me = all.signer?.id, pay = me == null ? null : all.billsIn(space, me), own = Wallet.instance.own;
  return (
    open: rights.open,
    but: rights.but,
    removed: rights.removed,
    admins: rights.admins,
    moderators: rights.moderators,
    changedBy: list?.by ?? '',
    automod: jsonEncode(list?.automod ?? const {}),
    paid: all.billsIn(space, _stranger) != null,
    canPay: pay == null || (own != null && all.paid.mayPost(pay, me!, own.address)),
    circles: blend == null ? const [] : [for (final it in blend.membersOf(space.seed)) (id: it.id, moderators: it.mods)],
    host: core.spaceOwnerId(host),
    tag: switch (blend?.tagFor(space)) {
      final it? => (id: it.id, name: it.name, hue: it.hue),
      null => null,
    },
    outOfBlend: blend?.outOf(space.seed) ?? false,
  );
}

/// An id nobody has.
const _stranger = '-';

/// Whether people may write in a space, and those of whom the opposite holds; and who runs its circle, or was put out.
typedef _Rights = core.SpacePostRights;
const _Rights _none = (open: true, but: [], removed: [], admins: [], moderators: []);

/// They are the same for as long as the circle's list is, and who is who.
final _known = Expando<({Map<String, String> moved, Map<String, _Rights> spaces})>();

_Rights _rightsIn(VoiceChannel space, CircleManifest list, Circles all) {
  final moved = all.moved;
  var known = _known[list];
  if (known == null || !identical(known.moved, moved)) _known[list] = known = (moved: moved, spaces: {});
  return known.spaces[space.seed] ??= () {
    final people = core.spaceCandidates(
      named: list.named.toList(),
      plugins: [for (final plugin in list.plugins.values) if (plugin['ci'] case final String id) id],
      moved: [for (final e in moved.entries) (was: e.key, now: e.value)],
      owner: list.ownerId, admins: list.admins.toList(), removed: list.removed.toList(),
    );
    return core.spacePostRights(
      open: all.mayPostIn(space, _stranger),
      post: [for (final id in people.named) (id: id, yes: all.mayPostIn(space, id))],
      run: [for (final id in people.granted) (id: id, yes: list.permsOf(id).contains(CirclePerm.circle))],
      removed: list.removed.toList(),
    );
  }();
}
