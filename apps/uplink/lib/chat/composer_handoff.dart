/// Stores a suggested reply until its conversation opens. The composer consumes
/// the text once and leaves it for the user to edit or send.
///
/// Keyed as TL;DR's cards are (lib/tldr/tldr.dart): `text:<thread>` for texts and friends, `net:<network>:<chat>` for
/// another network's chat, `space:<seed>` for a space.
abstract final class ComposerHandoff {
  static final Map<String, String> _waiting = {};

  /// [words] wait for [key]'s composer, in place of any that waited before.
  static void put(String key, String words) => _waiting[key] = words;

  /// The words waiting for [key]'s composer, taken; null where none wait.
  static String? take(String key) => _waiting.remove(key);
}
