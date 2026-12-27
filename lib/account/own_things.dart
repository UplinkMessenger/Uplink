/// What this device keeps that is a person's and not the device's: their picture, banner, status and links, what their
/// profile wears, how they are seen, the note, and the chats with Claude and Codex.
///
/// Signing out leaves them here ("your choices stay on this device"), and signing in to the same account finds them as
/// they were. As another account is signed in to, the last one's are put aside, and they are brought back with it. Which
/// they are and what becomes of them is the core's to say (native/core/src/account/things.rs).
library;

import 'package:uplink_core/uplink_core.dart' as core;

import '../me/cosmetics.dart';
import '../me/me.dart' show MeStore, MeStoreKeep;

abstract final class OwnThings {
  /// The account whose things are here, once it is signed out of.
  static const ofKey = 'acct_things_of';

  /// The account signed in to here after another one was: what is on this device from before is that one's, or may be. Kept
  /// for as long as no other is signed in to, so that signing out and in again doesn't make it this one's.
  static const afterKey = 'acct_after';

  /// Whether they were changed for another account's since the app was opened. What holds one in memory writes it no
  /// more: it is the last account's until the app has started again.
  static bool turned = false;

  static List<core.ToKeep> _kept(MeStore store) => [for (final MapEntry(:key, :value) in store.withPrefix('').entries) (name: key, value: value)];

  /// [address] is being signed in to, or made, on a device that was in [was] until now, or in the one it was last signed
  /// out of. Nothing happens where that is the same one, or there was none: what a person set up before they made their
  /// account goes into it. [identity] is who [address] is. Whether another account was here.
  static bool turnTo(MeStore store, String address, {String? was, String identity = ''}) {
    final pieces = core.accountChoicePieces(
      [for (final piece in CosmeticCatalog.all) piece.id],
      [for (final piece in CosmeticCatalog.all) piece.choices.length],
    );
    final (:other, :to, :changedOwner) = core.ownThingsTurn(kept: _kept(store), pieces: pieces, address: address, was: was, me: identity);
    turned |= changedOwner;
    _keep(store, to);
    return other;
  }

  /// The account at [from] is now at [to], the same person's: nothing here changes hands, and what its devices keep the
  /// same goes into the new account's record as into any met for the first time.
  static void moved(MeStore store, String from, String to) => _keep(store, core.accountGoesOn(kept: _kept(store), from: from, to: to));

  static void _keep(MeStore store, List<core.ToKeep> all) {
    for (final (:name, :value) in all) {
      core.accountQuiet(name) ? store.keep(name, value) : store.set(name, value);
    }
  }
}
