/// What this device keeps that is a person's and not the device's: their picture, banner, status and links, what their
/// profile wears, how they are seen, the note, and the chats with Claude and Codex.
///
/// Signing out leaves them here ("your choices stay on this device"), and signing in to the same account finds them as
/// they were. Another account signed in to on the same device used to find them too, take them for its own, and hand
/// them to all of its devices, over what was there: each was kept with when it was changed, and with nothing of whose it
/// was. So the last account's are put aside as another one is signed in to, and brought back with it.
library;

import '../me/cosmetics.dart';
import '../me/me.dart' show MeStore;

abstract final class OwnThings {
  /// The account whose things are here, once it is signed out of.
  static const ofKey = 'acct_things_of';

  static List<String> get keys => [
    for (final part in const ['', '_sharp', '_full', '_past']) 'me_picture$part',
    'me_banner', 'me_status', 'me_share_links', 'me_own_links', 'me_cosmetics', 'me_showcase', //
    for (final piece in CosmeticCatalog.all)
      if (piece.choices.isNotEmpty) 'me_choice_${piece.id}',
    'me_at_words', 'me_at_picture', 'me_at_banner', 'me_untold', //
    'me_presence', 'me_listed', 'me_listed_chosen', //
    'notes_doc', 'claude_dm', 'codex_dm', 'claude_dm_read', 'codex_dm_read',
  ];

  static String _aside(String owner, String key) => 'of_${owner.toLowerCase()}:$key';

  /// Whether they were changed for another account's since the app was opened. What holds one in memory writes it no
  /// more: it is the last account's until the app has started again.
  static bool turned = false;

  /// [address] is being signed in to, or made, on a device that was in [was] until now, or in the one it was last signed
  /// out of. Nothing happens where that is the same one, or there was none: what a person set up before they made their
  /// account goes into it.
  static void turnTo(MeStore store, String address, {String? was}) {
    final owner = was ?? store.choice(ofKey, '');
    if (owner.isNotEmpty && owner.toLowerCase() != address.toLowerCase()) _swap(store, owner, address);
    if (store.choice(ofKey, '').isNotEmpty) store.set(ofKey, '');
  }

  static void _swap(MeStore store, String owner, String address) {
    turned = true;
    for (final key in keys) {
      final had = store.choice(key, ''), aside = _aside(address, key), next = store.choice(aside, '');
      if (had != store.choice(_aside(owner, key), '')) store.set(_aside(owner, key), had);
      if (next.isNotEmpty) store.set(aside, '');
      if (had != next) store.set(key, next);
    }
  }
}
