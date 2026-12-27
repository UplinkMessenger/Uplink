import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import '../standalone/store.dart';
import 'browser.dart';

/// [StandaloneStore] for the app in a web page: the browser's own store for this page (IndexedDB, browser_web.dart).
///
/// What is kept here, and what that is worth (said the same way in Settings › About in a browser, lib/web/settings.dart,
/// web/index.html and docs/network/open-network.md, part 6):
///
/// - **Every record is sealed**, including conversations, choices and friends (`state`), the circles' and spaces'
///   keys, the password-sealed copy of the account's backup, the key that is who this device is, and every secret
///   (forward secrecy's prekeys, circles' keys, the key the account's devices seal copies to each other with). Sealed
///   with AES-256-GCM under a key the browser made for this page as not extractable: the page's own code can't read
///   the key's bytes out.
/// - **What that does not do.** Anything that runs in this page can ask the browser to open every record with that key,
///   just as the app does: a script slipped into the page, or a browser extension allowed to read and change pages on
///   this address. And the key itself is kept among the browser profile's files: in Chrome, Edge and Firefox as it is,
///   so a copy of the profile opens everything; Safari wraps it with a key kept in the Keychain.
/// - **What is not kept here at all**: the recovery words and the key the password makes. They are opened from the
///   backup with the password each time they are wanted (lib/account/account.dart: showing the words, a new password,
///   the backup brought up to date, the devices listed or one removed) and forgotten again. The password-sealed copy
///   of the backup is kept, so whoever reads it could try passwords against it, as fast as they like: a long password
///   is what stands in the way. So is the key the account's devices seal copies to each other with (Me.mineSecret),
///   which opens every copy of what is said with friends by username, both ways, and never changes.
/// - **Signing out, or being removed from the account, deletes the whole database**, the key with it ([wipe]), and
///   asks the server for `Clear-Site-Data: "storage"`. Deleted, the database is gone to the page and to anyone using
///   the browser after; but the browser may keep its bytes among the profile's files for a while (Chrome did, the key
///   among them, until the clearing above took them away). On a shared computer, a private window, or clearing the
///   browser's data for the app, is safer.
class WebStandaloneStore implements StandaloneStore {
  WebStandaloneStore(this.store);
  final BrowserStore store;

  /// The records' names in the browser's store: the JSON, the conversations as the version before had them, the
  /// identity's key, and each secret by its name.
  static const stateName = 'state', historyName = 'history', identityName = 'identity';
  static String secretName(String name) => core.pageSecret(name);

  /// What the names of the core's blocks of conversations begin with.
  static String get _block => core.pageBlock('');

  /// The one that is kept as [historyName].

  /// The JSON was there as the page started: a store in use, which has an identity too.
  bool _hadState = false;

  @override
  Future<void> open() async {}

  /// [name], opened; what won't open means the whole store is lost.
  Future<String?> _sealed(String name) async {
    try {
      return await store.readSealed(name);
    } on BrowserStoreLost {
      throw StoreLost(name);
    }
  }

  @override
  Future<String?> readState() async {
    final ({String text, bool plain})? kept;
    try {
      kept = await store.read(stateName);
    } on BrowserStoreLost {
      throw StoreLost(stateName);
    }
    // Kept plain by a build from before every record was sealed: sealed now, in the same place.
    if (core.pageReseal(kept?.plain)) await store.writeSealed(stateName, kept!.text);
    _hadState = kept != null;
    return kept?.text;
  }

  @override
  Future<void> writeState(String text) => store.writeSealed(stateName, text);

  @override
  String? get stateFile => null;

  @override
  String? get chatsFile => null;

  @override
  String? get oldChatsFile => null;

  @override
  Future<Map<String, Uint8List>> readBlocks({required bool old}) async {
    try {
      final records = await store.readAll(_block);
      final kept = <String, Uint8List>{}, moved = <String>[];
      for (final MapEntry(key: at, value: bytes) in records.entries) {
        final said = core.pageBlockName(at, Uint8List.sublistView(bytes, 0, math.min(bytes.length, _nameBytes)));
        final name = said?.name ?? core.pageBlocks([at], old).names.single;
        final own = await _at(name) == at;
        // Two of one name: a page that went before the old one was deleted. The one in its place is the newer.
        if (own || !kept.containsKey(name)) kept[name] = said == null ? bytes : Uint8List.sublistView(bytes, said.skip);
        if (!own) moved.add(at);
      }
      if (moved.isNotEmpty) {
        for (final name in kept.keys.where(core.pageBlockQuiet)) {
          await writeBlock(name, kept[name]);
        }
        for (final at in moved) {
          await store.delete(at);
        }
      }
      final blocks = core.pageBlocks(records.keys.toList(), old);
      final before = blocks.history ? await store.readSealed(historyName) : null;
      return {...kept, if (before != null) blocks.old: utf8.encode(before)};
    } on BrowserStoreLost {
      throw StoreLost(_block);
    }
  }

  /// As much of a record as is looked at for its name.
  static const _nameBytes = 4096;

  /// The key the quiet names are made with, kept sealed as every record is; made the first time one is needed.
  static const namesName = 'names';
  Future<Uint8List>? _names;
  Future<Uint8List> _namesKey() async {
    if (await store.readSealed(namesName) case final kept?) return base64Decode(kept);
    final key = core.randomBytes(32);
    await store.writeSealed(namesName, base64Encode(key));
    return key;
  }

  Future<core.PageBlockPlace> _place(String name) async => core.pageBlockPlace(name, await (_names ??= _namesKey()));

  /// What the block [name] is kept as.
  Future<String> _at(String name) async => core.pageBlockQuiet(name) ? (await _place(name)).at : core.pageBlock(name);

  @override
  Future<void> writeBlock(String name, Uint8List? bytes) async {
    if (bytes == null) return store.delete(await _at(name));
    if (!core.pageBlockQuiet(name)) return store.writeBytes(core.pageBlock(name), bytes);
    final place = await _place(name);
    return store.writeBytes(place.at, (BytesBuilder(copy: false)..add(place.head)..add(bytes)).takeBytes());
  }

  /// Opened and makes no sense: what else this store holds can't be trusted either.
  @override
  Future<void> unreadableState() async => throw StoreLost(stateName);

  @override
  Future<String?> readIdentity() async {
    final hex = await _sealed(identityName);
    // The identity is written as the page first starts, before anything else is: a store with the rest and not that
    // has lost it, and must not quietly become someone new while its choices still say whose account it is.
    if (core.pageIdentityLost(_hadState, hex != null)) throw StoreLost(identityName);
    return hex;
  }

  @override
  Future<void> writeIdentity(String hex, {bool imported = false}) => store.writeSealed(identityName, hex);

  @override
  Future<String?> readSecret(String name) => _sealed(secretName(name));

  @override
  Future<void> writeSecret(String name, String value) => store.writeSealed(secretName(name), value);

  @override
  Future<void> deleteSecret(String name) => store.delete(secretName(name));

  @override
  Future<void> wipe() => store.wipe();

  @override
  void close() => store.close();
}
