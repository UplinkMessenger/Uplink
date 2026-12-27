import 'dart:typed_data';

import 'crypto.dart';

/// A Files space's files sealed end to end. The relay keeps them (services/relay/lib/files.dart) and never has a key to them.
///
/// - Each file has a key of its own (32 random bytes) and is sealed in chunks of [chunk] bytes, each with AES-256-GCM.
///   Chunks let a file go up and come down a piece at a time, without being read into memory whole, pick up where a
///   lost connection stopped, and be fetched from the middle with a Range.
/// - A chunk's nonce is the file's eight random bytes then the chunk's number (four bytes): never the same twice under
///   one key. What each chunk is bound to (the AAD) is the file's id, its number and whether it is the last, so chunks
///   can't be swapped, reordered or a file cut short without its opening failing.
/// - The file's key and those eight bytes travel in its description, which is sealed with the space's own files key
///   ([filesKey]), made from the space's seed: whoever has the space can open its files, and nobody else.
class FileSeal {
  FileSeal._();

  /// The plain bytes in each chunk; each sealed chunk is 16 bytes more (GCM's tag).
  static const chunk = 256 * 1024;
  static const tag = 16;

  /// The key a space's file descriptions are sealed with, from its seed (64 hex digits).
  static Uint8List filesKey(String seed) => NetCrypto.derive(NetCrypto.unhex(seed), 'files key');

  /// The relay's name for the space's files, and the token to reach them: made from the seed as a hub room's are, under
  /// words of their own, so neither says anything of the space's chat or call.
  static String filesRoom(String seed) => NetCrypto.hex(NetCrypto.derive(NetCrypto.unhex(seed), 'files room').sublist(0, 16));
  static String filesToken(String seed) => NetCrypto.hex(NetCrypto.derive(NetCrypto.unhex(seed), 'files token'));

  /// How many chunks a file of [size] plain bytes is: at least one, so an empty file is one empty sealed chunk.
  static int chunks(int size, {int chunkSize = chunk}) => size <= 0 ? 1 : (size + chunkSize - 1) ~/ chunkSize;

  /// The sealed size of a file of [size] plain bytes.
  static int sealedSize(int size, {int chunkSize = chunk}) => (size < 0 ? 0 : size) + tag * chunks(size, chunkSize: chunkSize);

  /// Where chunk [index] starts in the sealed file.
  static int sealedOffset(int index, {int chunkSize = chunk}) => index * (chunkSize + tag);

  /// The plain length of chunk [index] of a file of [size].
  static int plainLength(int index, int size, {int chunkSize = chunk}) {
    final n = chunks(size, chunkSize: chunkSize);
    if (index < n - 1) return chunkSize;
    return size - (n - 1) * chunkSize;
  }
}
