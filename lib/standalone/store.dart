import 'dart:typed_data';

/// Where a device of its own keeps what it keeps (lib/standalone/standalone.dart, [StandaloneCalls]): the JSON
/// for choices, friends and conversations, the key that is who this device is, and the
/// secrets kept by name beside it (the account's words, forward secrecy's prekeys, circles' keys).
///
/// On a computer and an iPhone it is a folder and the Keychain (store_files.dart, exactly as before there was this).
/// A browser has neither: there it is the page's own IndexedDB, every record sealed with a key the page can use and
/// not read out (lib/web/store.dart).
abstract class StandaloneStore {
  /// Made ready, before anything is read.
  Future<void> open();

  /// The JSON as it was last kept, or null where there is none yet. Throws [StoreLost] where it is there and can't be
  /// opened, and whatever else stopped it being read just now: the app does not start on that, so it never writes
  /// over what it couldn't read (StandaloneCalls.load).
  Future<String?> readState();

  /// What [readState] gave makes no sense (damaged, or written by something else): kept aside where it can be (a
  /// computer's or an iPhone's folder keeps it beside the rest), so the app can start without writing over it. A
  /// browser's store can't be trusted after it, and throws [StoreLost].
  Future<void> unreadableState();

  /// Keeps [text] as the JSON, whole or not at all. Never two at once: whoever calls waits for one before the next.
  Future<void> writeState(String text);

  /// The file the JSON is in; null in a browser, which has none.
  String? get stateFile;

  /// The file the core keeps the conversations in ([UsernameChats.open]); null in a browser, which has none and keeps
  /// them in blocks ([readBlocks]).
  String? get chatsFile;

  /// The file beside it that has them as an older version of the app keeps them; null in a browser, where that is the
  /// block `old`.
  String? get oldChatsFile;

  /// The blocks kept, by name; none where there is a file. `old` is among them only where it is asked for ([old]) or
  /// there is no other.
  Future<Map<String, Uint8List>> readBlocks({required bool old});

  /// Keeps [bytes] as the block [name], whole or not at all; null for one that is to go.
  Future<void> writeBlock(String name, Uint8List? bytes);

  /// The key that is who this device is (64 hex digits), or null where there is none yet. Throws [StoreLost] where it
  /// is there and can't be opened, or is missing from a store that has the rest.
  Future<String?> readIdentity();

  /// Keeps [hex] as that key: one made here for a device that had none, or ([imported]) another put in its place as
  /// the device signs in to an account.
  Future<void> writeIdentity(String hex, {bool imported = false});

  /// The secret kept as [name], or null.
  Future<String?> readSecret(String name);

  /// Keeps [value] as [name].
  Future<void> writeSecret(String name, String value);

  /// Forgets what is kept as [name].
  Future<void> deleteSecret(String name);

  /// Everything kept deleted: the JSON, the key, every secret (lib/account: signed out with everything deleted, or
  /// removed from the account from another device).
  Future<void> wipe();

  /// Nothing more is written: what is asked to be written after this is let go (a page handing over to another tab,
  /// whose writes would cross this one's).
  void close();
}

/// What is kept is there and can't be opened, or is missing from what has the rest: kept no longer, and not to be
/// quietly replaced by a new identity while the choices beside it still name an account (lib/web/app.dart wipes it,
/// and the person signs in again).
class StoreLost implements Exception {
  StoreLost(this.name);
  final String name;
  @override
  String toString() => 'what is kept as $name can\'t be opened';
}

/// A store that is a folder, a computer's or an iPhone's: it can keep small files beside the record, and takes the
/// record as bytes from a worker. What moves with nearly every message and is only the app's own bookkeeping
/// (bookkeeping.dart) is kept beside the record, which is left as it is;
/// everything else of the person's stays in the one record. A browser has the record alone, and no workers.
abstract interface class FolderStore implements StandaloneStore {
  /// [writeState] for a record already in UTF-8.
  Future<void> writeStateBytes(Uint8List record);

  /// What is kept beside the record as [name], or null where nothing is, or nothing that can be read: the record
  /// stands without it.
  Future<String?> readBeside(String name);

  /// Keeps [text] there, whole or not at all, and on the disk as [writeState] keeps the record; in the same turn as
  /// that, never two at once.
  Future<void> writeBeside(String name, String text);

  /// Everything beside the record deleted, once a record that has all of it is in place.
  Future<void> removeBeside();
}
