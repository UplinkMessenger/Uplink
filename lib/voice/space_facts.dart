import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

import '../circles/circles.dart';
import '../circles/paid_circle.dart';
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
    canPay: pay == null || (own != null && PaidPosts.instance.mayPost(pay, me!, own.address)),
    circles: blend == null ? const [] : [for (final it in blend.membersOf(space.seed)) (id: it.id, moderators: it.mods)],
    host: host.isEmpty ? '' : NetCrypto.idOf(NetCrypto.unhex(host)),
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
typedef _Rights = ({bool open, List<String> but, List<String> removed, List<String> admins, List<String> moderators});
const _Rights _none = (open: true, but: [], removed: [], admins: [], moderators: []);

/// They are the same for as long as the circle's list is, and who is who.
final _known = Expando<({Map<String, String> moved, Map<String, _Rights> spaces})>();

_Rights _rightsIn(VoiceChannel space, CircleManifest list, Circles all) {
  final moved = all.moved;
  var known = _known[list];
  if (known == null || !identical(known.moved, moved)) _known[list] = known = (moved: moved, spaces: {});
  return known.spaces[space.seed] ??= () {
    final named = {
      ...list.named,
      for (final plugin in list.plugins.values)
        if (plugin['ci'] case final String id) id,
    };
    named.addAll([for (final MapEntry(key: was, value: now) in moved.entries) if (named.contains(now)) was]);
    final open = all.mayPostIn(space, _stranger);
    final granted = {list.ownerId, ...list.admins}.difference(list.removed);
    bool runs(String id) => list.permsOf(id).contains(CirclePerm.circle);
    return (
      open: open,
      but: [for (final id in named) if (id.isNotEmpty && all.mayPostIn(space, id) != open) id],
      removed: [...list.removed],
      admins: [for (final id in granted) if (id.isNotEmpty && runs(id)) id],
      moderators: [for (final id in granted) if (id.isNotEmpty && !runs(id)) id],
    );
  }();
}
