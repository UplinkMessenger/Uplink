import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../desktop/platform.dart';
import '../desktop/private_files.dart';
import '../platform_info.dart';
import 'bookkeeping.dart';
import 'store.dart';

/// [StandaloneStore] on a computer and an iPhone: a folder of this app's, and the Keychain where the build has it.
///
/// - `standalone.json` holds settings, friends and conversations, replaced atomically.
/// - `secret-record_marks.key`, `secret-record_activity.key` and `secret-record_drafts.key` hold what of the app's own
///   bookkeeping, and of what is half written, has changed since that was written ([FolderStore]).
/// - The identity's key is in the Keychain ([keychain]: a build for a device), or in `identity.key` (a test, a build
///   signed to run on one Mac alone).
/// - A secret is in the Keychain as `standalone-secret-<name>`, or in `secret-<name>.key`. The names of the secrets
///   kept (never their values) are listed in `secret-names.json`, so that [wipe] can find every one in the Keychain,
///   which can't be asked what it holds.
class StandaloneFiles implements FolderStore, SplitHistory {
  StandaloneFiles(this.dir, {this.keychain = true});

  final Directory dir;

  /// Whether the identity is kept in the Keychain (a build for a device) or in the folder (a test).
  final bool keychain;

  /// The identity's name in the Keychain.
  static const _account = 'standalone-identity';

  // The files in [dir]. A secret's file is named by its name's small letters, digits and underscores only.
  File get _file => File('${dir.path}/standalone.json');
  // Named as a secret's file is: the marks name spaces by their seeds, and a version from before these files, put back
  // and signed out of with everything deleted, takes them with the rest.
  File _besideFile(String name) => _secretFile('record_$name');
  // Only read when the state contains the split-format marker.
  File get _history => File('${_file.path}.history');
  File get _keyFile => File('${dir.path}/identity.key');
  File get _namesFile => File('${dir.path}/secret-names.json');
  File _secretFile(String name) => File('${dir.path}/secret-${name.replaceAll(RegExp(r'[^a-z0-9_]'), '')}.key');

  /// The names of the secrets kept here ([_namesFile]), read once.
  Set<String>? _names;

  /// Those names; none where the list is not there or can't be read.
  Set<String> _keptNames() {
    final had = _names;
    if (had != null) return had;
    try {
      return _names = {for (final n in jsonDecode(_namesFile.readAsStringSync()) as List) '$n'};
    } catch (_) {
      return _names = {};
    }
  }

  /// Where the first builds kept it by mistake: inside tmp, which iOS may empty. Moved from once, if it is there.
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
  Future<String?> readState() async => _file.existsSync() ? _file.readAsString() : null;

  /// Path to `standalone.json` when it exists and is at least [minBytes] long, so large records can be streamed and
  /// decoded in a worker isolate without allocating the full file text on the main isolate.
  String? largeStatePath(int minBytes) {
    if (!_file.existsSync()) return null;
    return _file.lengthSync() >= minBytes ? _file.path : null;
  }

  /// Streams a replacement `standalone.json` through [write] (which atomically writes `<path>.new` and renames it),
  /// recording the write in [written] under debug assertions.
  Future<int> writeStateStreaming(Future<int> Function(String path) write) async {
    final bytes = await write(_file.path);
    assert(() {
      final name = _file.uri.pathSegments.last, had = written[name];
      written[name] = (times: (had?.times ?? 0) + 1, bytes: (had?.bytes ?? 0) + bytes);
      return true;
    }());
    return bytes;
  }

  /// Kept aside as `standalone.json.unreadable-<ms>`, never written over or deleted by the app but by [wipe], which
  /// deletes everything of the person's.
  @override
  Future<void> unreadableState() async {
    if (_file.existsSync()) _file.renameSync('${_file.path}.unreadable-${DateTime.now().millisecondsSinceEpoch}');
  }

  @override
  Future<String?> readHistory() async => _history.existsSync() ? _history.readAsString() : null;

  @override
  Future<void> removeHistory() async {
    if (await _history.exists()) await _history.delete();
  }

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
    for (final name in [...Bookkeeping.files.keys, Bookkeeping.drafts]) {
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
    final names = _keptNames();
    if (names.add(name)) {
      try {
        _namesFile.writeAsStringSync(jsonEncode([...names]), flush: true);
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
      for (final name in _keptNames()) {
        await MacPlatform.keyDelete('standalone-secret-$name');
      }
    }
    _names = {};
    // The folder's own files, by name: on an iPhone the folder is the app's Application Support, which keeps more
    // than this. A copy kept aside because it couldn't be read ([unreadableState]) is the person's too.
    // A secret's `.new`, or the writer's `.<pid>.<count>.<random>.tmp` (PrivateFileWriter), is one whose write was cut
    // short, the secret in it as it is.
    final ours = RegExp(r'^(standalone\.json(\.history(\.new)?|\.new|\.unreadable-[0-9]+)?|identity\.key(\.new)?|secret-names\.json|secret-[a-z0-9_]+\.key(\.new)?)(\.[0-9]+\.[0-9]+\.[0-9a-f]{16}\.tmp)?$');
    if (dir.existsSync()) {
      for (final f in dir.listSync().whereType<File>()) {
        if (ours.hasMatch(f.uri.pathSegments.last)) f.deleteSync();
      }
    }
    // And what a first build left in tmp, which [open] would otherwise carry back over.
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
