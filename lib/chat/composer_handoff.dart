import 'package:uplink_core/uplink_core.dart' as core;

/// Stores a suggested reply until its conversation opens. The composer consumes
/// the text once and leaves it for the user to edit or send.
///
/// Keyed as TL;DR's cards are (lib/tldr/tldr.dart): `text:<thread>` for texts and friends, `net:<network>:<chat>` for
/// another network's chat, `space:<seed>` for a space.
abstract final class ComposerHandoff {
  // Keep the core's immutable snapshot within this app instance. The opening
  // composer needs a synchronous answer before its first frame.
  static List<core.ComposerOffer> _waiting = const [];

  static String? _step(String key, {String? offer, String? draft, bool focused = false}) {
    final result = core.composerHandoff(waiting: _waiting, key: key, offer: offer, draft: draft, focused: focused);
    _waiting = result.waiting;
    return result.selected;
  }

  static void put(String key, String words) => _step(key, offer: words);

  /// A thread or a specific message is [focused]. A supplied [draft] takes precedence.
  static String? take(String key, {String? draft, bool focused = false}) =>
      _waiting.isEmpty ? draft : _step(key, draft: draft, focused: focused);
}
