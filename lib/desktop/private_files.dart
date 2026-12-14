import 'dart:io';

import 'package:meta/meta.dart';

import '../platform_info.dart';
import 'platform.dart' show MacPlatform;
import 'private_file_writer.dart';

export 'private_file_writer.dart';

/// A secret kept in the computer's own place where it has one (the Keychain, or Windows' and Linux's: system_vault.dart),
/// and in the app's folder only where it has none or it refuses. Where the vault holds it on Windows or Linux, the
/// folder holds a [marker] in its place, so that a vault that can't be read later (a Linux keyring left locked) is told
/// apart from a secret never kept, and nothing is made anew over it.
class VaultFiles {
  VaultFiles._();

  /// What the folder's file says where the vault holds the secret.
  static const marker = 'uplink-vault-v1';

  /// Whether the folder's file holds a [marker] where the vault holds the secret: Windows and Linux.
  static bool get marking => _markers;

  static bool get _markers => markersForTest ?? (PlatformInfo.isWindows || PlatformInfo.isLinux);

  /// A test's stand-in for "this is Windows or Linux", which a test run on a Mac can't otherwise be.
  @visibleForTesting
  static bool? markersForTest;

  /// The secret kept for [account], from the vault where [vault], else [file]. A file found as it is, where the vault
  /// takes it now (one kept before the vault was), is moved in and the file left with the [marker] only. Throws
  /// [VaultUnreadable] where the file says the vault holds it and the vault can't give it back.
  static Future<String?> read(File file, String account, {required bool vault}) async {
    final kept = vault ? await MacPlatform.keyRead(account) : null;
    final inFile = file.existsSync() ? file.readAsStringSync() : null;
    final marked = inFile != null && inFile.trim() == marker;
    if (kept != null) {
      // A copy left in the folder from before: the vault's is the one, and the folder's goes.
      if (inFile != null && !marked && _markers) _leave(file);
      return kept;
    }
    if (inFile == null) return null;
    if (marked) throw VaultUnreadable(account);
    if (vault && _markers && await MacPlatform.keyWrite(account, inFile)) _leave(file);
    return inFile;
  }

  /// [value] kept for [account]: in the vault where [vault] and it takes it, the folder's file then holding only the
  /// [marker] (Windows, Linux) or nothing (a Mac); else in [file], as only this person can read it, and no older copy
  /// left in the vault to be read in its place.
  static Future<void> keep(File file, String account, String value, {required bool vault}) async {
    if (vault && await MacPlatform.keyWrite(account, value)) {
      if (_markers) {
        _leave(file);
      } else if (file.existsSync()) {
        _scrub(file);
      }
      return;
    }
    if (vault && _markers) await MacPlatform.keyDelete(account);
    PrivateFiles.writeSync(file, value);
  }

  /// What is kept for [account] deleted, in the vault and the folder.
  static Future<void> forget(File file, String account, {required bool vault}) async {
    if (vault) await MacPlatform.keyDelete(account);
    if (file.existsSync()) _scrub(file);
  }

  /// [file] overwritten with the [marker] alone.
  static void _leave(File file) {
    if (file.existsSync()) _blank(file);
    PrivateFiles.writeSync(file, marker);
  }

  /// [file] overwritten, then deleted.
  static void _scrub(File file) {
    _blank(file);
    try {
      file.deleteSync();
    } catch (_) {}
  }

  static void _blank(File file) {
    try {
      if (FileSystemEntity.typeSync(file.path, followLinks: false) != FileSystemEntityType.file) return;
      final n = file.lengthSync();
      if (n > 0) file.writeAsBytesSync(List.filled(n, 0), flush: true);
    } catch (_) {}
  }
}

/// The folder says the vault holds [account]'s secret, and the vault doesn't give it back (a Linux keyring locked or
/// gone): said rather than taken for none, which would make a new identity over the one kept.
class VaultUnreadable implements Exception {
  VaultUnreadable(this.account);
  final String account;
  @override
  String toString() => 'The secret "$account" is kept by this computer\'s keyring, which can\'t be read just now. Unlock it, then open Uplink again.';
}
