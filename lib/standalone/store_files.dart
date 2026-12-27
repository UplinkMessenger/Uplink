import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../desktop/platform.dart';
import '../desktop/private_files.dart';
import '../platform_info.dart';
import 'bookkeeping.dart';
import 'record_file.dart';
import 'store.dart';

/// [StandaloneStore] on a computer and an iPhone: a folder of this app's, and the Keychain where the build has it.
///
/// - `standalone.json` holds settings and friends, replaced atomically.
/// - `secret-record_marks.key` and `secret-record_activity.key` hold what of the app's own bookkeeping has changed since
///   that was written ([FolderStore]).
/// - `secret-chats.key` is the core's database, with the conversations. `standalone.json.history` has them as an older
///   version keeps them, from now and then ([UsernameChats.keepOldForm]).
/// - The identity's key is in the Keychain ([keychain]: a build for a device), or in `identity.key` (a test, a build
///   signed to run on one Mac alone).
/// - A secret is in the Keychain as `standalone-secret-<name>`, or in `secret-<name>.key`. The names of the secrets
///   kept (never their values) are listed in `secret-names.json`, so that [wipe] can find every one in the Keychain,
///   which can't be asked what it holds.
class StandaloneFiles implements FolderStore {
  StandaloneFiles(this.dir, {this.keychain = true});

  final Directory dir;

  /// Whether the identity is kept in the Keychain (a build for a device) or in the folder (a test).
  final bool keychain;

  /// The identity's name in the Keychain.
  static const _account = 'standalone-identity';

  // The files in [dir]. A secret's file is named by its name's small letters, digits and underscores only.
  File get _file => File('${dir.path}/standalone.json');
  // Named as a secret's file is, as [chatsFile] is too: a version from before these files, put back and signed out of
  // with everything deleted, takes them with the rest.
  File _besideFile(String name) => _secretFile('record_$name');
  File get _keyFile => File('${dir.path}/identity.key');
  File get _namesFile => File('${dir.path}/secret-names.json');
  File _secretFile(String name) => File('${dir.path}/${core.standaloneSecret(name)}');

  // The core's index travels with the open folder, including during a failed write.
  List<String> _known = const [];

  core.SecretIndex _secrets([String? add]) {
    String text;
    try {
      text = _namesFile.readAsStringSync();
    } catch (_) {
      text = '[]';
    }
    final next = core.standaloneSecrets(text: text, known: _known, add: add);
    _known = next.names;
    return next;
  }

  static Directory get _misplaced => Directory('${Directory.systemTemp.path}/Library/Application Support/Ghost Messaging');

  @override
  Future<void> open() async {
    // What a first build left in tmp is carried over: who this iPhone is (its username is held by that key) and
    // what was written.
    final old = _misplaced;
    if (PlatformInfo.isIOS && !_file.existsSync() && old.existsSync() && old.path != dir.path) {
      dir.createSync(recursive: true);
      final oldKey = File('${old.path}/identity.key');
      if (oldKey.existsSync()) {
        if (keychain) {
          await VaultFiles.read(oldKey, _account, vault: true);
        } else {
          oldKey.copySync(_keyFile.path);
        }
      }
      final oldState = File('${old.path}/standalone.json');
      if (oldState.existsSync()) oldState.copySync(_file.path);
    }
    dir.createSync(recursive: true);
  }

  /// None yet (a first start) is null; anything else that stops it being read is thrown, for the app not to start on.
  @override
  Future<String?> readState() async {
    final bytes = await readRecordBytes(_file);
    if (bytes == null) return null;
    try {
      return utf8.decode(bytes);
    } on FormatException {
      // Invalid UTF-8 goes through the core's empty-record recovery path.
      // Null is reserved for a file that was never there.
      return '';
    }
  }

  /// Kept aside as `standalone.json.unreadable-<ms>`, never written over or deleted by the app but by [wipe], which
  /// deletes everything of the person's.
  @override
  Future<void> unreadableState() => putRecordAside(_file);

  @override
  String get stateFile => _file.path;

  @override
  String get chatsFile => _secretFile('chats').path;

  @override
  String get oldChatsFile => '${_file.path}.history';

  @override
  Future<Map<String, Uint8List>> readBlocks({required bool old}) async => const {};

  @override
  Future<void> writeBlock(String name, Uint8List? bytes) async {}

  /// For a test: the files put in place since this was last cleared, by name, how many times and with how many bytes.
  @visibleForTesting
  static final written = <String, ({int times, int bytes})>{};

  /// For a test: how many characters were made into UTF-8 on this isolate for them.
  @visibleForTesting
  static int encoded = 0;

  static Uint8List _utf8(String text) {
    assert(() {
      encoded += text.length;
      return true;
    }());
    return utf8.encode(text);
  }

  @override
  Future<void> writeState(String text) => _put(_file, _utf8(text));

  @override
  Future<void> writeStateBytes(Uint8List record) => _put(_file, record);

  @override
  Future<String?> readBeside(String name) async {
    final file = _besideFile(name);
    try {
      return file.existsSync() ? await file.readAsString() : null;
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> writeBeside(String name, String text) => _put(_besideFile(name), _utf8(text));

  @override
  Future<void> removeBeside() async {
    for (final name in Bookkeeping.files.keys) {
      final file = _besideFile(name);
      if (file.existsSync()) await file.delete();
    }
  }

  /// [file] put in place whole: written beside itself, on the disk, and then moved over the one before.
  static Future<void> _put(File file, Uint8List bytes) async {
    assert(() {
      final name = file.uri.pathSegments.last, had = written[name];
      written[name] = (times: (had?.times ?? 0) + 1, bytes: (had?.bytes ?? 0) + bytes.length);
      return true;
    }());
    final temp = File('${file.path}.new');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(file.path);
  }

  @override
  Future<String?> readIdentity() async {
    return (await VaultFiles.read(_keyFile, _account, vault: keychain))?.trim();
  }

  @override
  Future<void> writeIdentity(String hex, {bool imported = false}) async {
    // A release build requires protected storage. A failure leaves the existing key intact.
    await VaultFiles.keep(_keyFile, _account, hex, vault: keychain);
  }

  @override
  Future<String?> readSecret(String name) async {
    return VaultFiles.read(_secretFile(name), 'standalone-secret-$name', vault: keychain);
  }

  @override
  Future<void> writeSecret(String name, String value) async {
    if (_secrets(name).write case final next?) {
      try {
        _namesFile.writeAsStringSync(next, flush: true);
      } catch (_) {}
    }
    await VaultFiles.keep(_secretFile(name), 'standalone-secret-$name', value, vault: keychain);
  }

  @override
  Future<void> deleteSecret(String name) async {
    await VaultFiles.forget(_secretFile(name), 'standalone-secret-$name', vault: keychain);
  }

  @override
  Future<void> wipe() async {
    // The Keychain's: the identity, and every secret kept by name (each owner deletes its own too as the account is
    // forgotten, lib/account/account.dart; this finds what they don't name).
    if (keychain) {
      await MacPlatform.keyDelete(_account);
      for (final name in _secrets().names) {
        await MacPlatform.keyDelete('standalone-secret-$name');
      }
    }
    _known = const [];
    if (dir.existsSync()) {
      final files = {for (final f in dir.listSync(followLinks: false).whereType<File>()) f.uri.pathSegments.last: f};
      for (final name in core.standaloneFiles(files.keys.toList())) {
        files[name]!.deleteSync();
      }
    }
    final old = _misplaced;
    if (PlatformInfo.isIOS && old.path != dir.path) {
      for (final name in ['standalone.json', 'identity.key']) {
        final f = File('${old.path}/$name');
        if (f.existsSync()) f.deleteSync();
      }
    }
  }

  /// Nothing to close: a computer or an iPhone is the one copy of the app writing here.
  @override
  void close() {}
}
