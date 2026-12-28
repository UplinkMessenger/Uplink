/// Who is on, wherever someone's face is drawn (lib/ui/common/common.dart Avatar).
///
/// Uplink's own first: someone this phone shares keys with (by their number) or a friend by username
/// (`@name`), as the relay server's hub says they come and go and put the app away (lib/net/hub_carrier.dart). Then
/// the other networks that say so (Telegram; lib/inbox/inbox.dart). Online anywhere wins.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/foundation.dart';

import 'buddies.dart';
import 'friends.dart';
import '../inbox/inbox.dart';
import '../net/net.dart';

/// Asks who is on, by address. Nothing is kept here: each answer is read from the networks' own stores.
class Presence {
  Presence._();

  /// Told whenever anyone's presence changes, on our own system or another network, and whenever the friends do: whom a
  /// username names is theirs to say ([ghostIdOf]), and someone who is no friend any more is seen no more. One thing from
  /// one asking to the next, so a face built again goes on listening as it was (lib/ui/common/avatar.dart): made anew
  /// only when the networks or the friends are others ([Inbox.instance], [Buddies.instance] replaced, as tests do), never
  /// kept past them.
  static Listenable get changes {
    final of = (Inbox.instance, Buddies.instance);
    if (of != _changesOf) {
      _changes = Listenable.merge([Net.instance.presence, of.$1.presenceChanges, of.$2]);
      _changesOf = of;
    }
    return _changes!;
  }

  static (Inbox, Buddies)? _changesOf;
  static Listenable? _changes;

  /// The install name on our own system of whoever [address] names: a friend by username (`@name`), the one that
  /// username stands for (Buddies.standingFor: never a request not yet answered, or someone blocked, that gave the same
  /// username); or someone this phone shares keys with, by their number: the id the encryption record for that number
  /// names (Friends.idOf), never whoever the routes happen to hold under it (a member of a group, under a number its
  /// admin wrote). Both found in review, 2026-11-23. Null for anyone else.
  static String? ghostIdOf(String address) => switch (core.friendPresenceLookup(address)) {
    .username => Buddies.instance.standingFor(address)?.id,
    .phone => Friends.instance.idOf(address),
    .other => null,
  };

  /// Whether the install named [id] is on our own system now, or when it was last seen, as the relay's hub says: by
  /// its name, for whoever is known by it already (one of the routes' people, a friend by username).
  static InboxPresence? ofId(String id) {
    // A friend on another relay: who is here doesn't cross relays yet (docs/network/open-network.md, section 4), and what this
    // relay last saw of them (before they moved away, say) would only mislead. Nothing is shown.
    final buddy = Buddies.instance.byId(id);
    if (buddy != null && Buddies.instance.apart(buddy)) return null;
    final g = Net.instance.presenceOfId(id);
    return g == null ? null : InboxPresence(network: 'Uplink', online: g.online, lastSeen: g.lastSeen, away: g.away, busy: g.busy);
  }

  /// Whether whoever [address] names is on now, and where; or when they were last seen. Null where nothing is known.
  static InboxPresence? of(String address) {
    final id = ghostIdOf(address);
    final ghost = id == null ? null : ofId(id);
    core.PersonPresence? asSeen(InboxPresence? p) => p == null ? null : (online: p.online, busy: p.busy, away: p.away, seen: p.lastSeen?.microsecondsSinceEpoch);
    final own = asSeen(ghost);
    if (own != null && core.friendLivePresence(own)) return ghost;
    final other = Inbox.instance.presenceOfAddress(address);
    // Faces in Home and the list often have no matching install. Only
    // distinct answers need ranking. Always read the live networks above.
    if (own == null) return other;
    if (other == null) return ghost;
    return core.friendPresence(own: own, other: asSeen(other), apart: false) ? ghost : other;
  }
}
