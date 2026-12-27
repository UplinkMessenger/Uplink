import 'dart:io';

import 'package:meta/meta.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../platform_info.dart';
import 'platform.dart' show KeychainUnavailable, MacPlatform;
import 'private_file_writer.dart';

export 'private_file_writer.dart';

/// Production stores require the platform vault. Only an explicitly isolated development profile uses files.
/// Where the vault holds a secret on Windows or Linux, the
/// folder holds a [marker] in its place, so that a vault that can't be read later (a Linux keyring left locked) is told
/// apart from a secret never kept, and nothing is made anew over it.
class VaultFiles {
  VaultFiles._();

  /// What the folder's file says where the vault holds the secret.
  static const marker = 'uplink-vault-v1';

  /// A test's stand-in for "this is Windows or Linux", which a test run on a Mac can't otherwise be.
  @visibleForTesting
  static bool? markersForTest;

  /// A legacy file is retired only when the protected copy has been read back.
  static Future<String?> read(File file, String account, {required bool vault}) async {
    final kept = vault ? await MacPlatform.keyRead(account) : null;
    final inFile = file.existsSync() ? file.readAsStringSync() : null;
    switch (core.deskVaultRead(vault: vault, kept: kept, file: inFile, marker: marker)) {
      case core.DeskVaultRead.stored:
        return kept;
      case core.DeskVaultRead.retire:
        await _apply(core.PrivateVaultOp.retire, file, account, vault);
        return kept;
      case core.DeskVaultRead.missing:
        return null;
      case core.DeskVaultRead.locked:
        throw VaultUnreadable(account);
      case core.DeskVaultRead.migrate:
        await writeVerified(account, inFile!);
        await _apply(core.PrivateVaultOp.retire, file, account, vault);
        return inFile;
      case core.DeskVaultRead.local:
        return inFile;
    }
  }

  /// A failed write must not delete a previous vault value or create a plaintext fallback.
  static Future<void> writeVerified(String account, String value) async {
    if (!await MacPlatform.keyWrite(account, value) || await MacPlatform.keyRead(account) != value) {
      throw const KeychainUnavailable();
    }
  }

  static Future<void> keep(File file, String account, String value, {required bool vault}) =>
      _apply(core.PrivateVaultOp.keep, file, account, vault, value);

  /// What is kept for [account] deleted, in the vault and the folder.
  static Future<void> forget(File file, String account, {required bool vault}) =>
      _apply(core.PrivateVaultOp.forget, file, account, vault);

  static Future<void> _apply(core.PrivateVaultOp op, File file, String account, bool vault, [String? value]) async {
    final plan = core.privateVaultPlan(
      op: op, vault: vault, system: PlatformInfo.operatingSystem, markers: markersForTest,
    );
    for (final step in plan) {
      switch (step) {
        case core.PrivateVaultStep.local:
          PrivateFiles.writeSync(file, value!);
        case core.PrivateVaultStep.verify:
          await writeVerified(account, value!);
        case core.PrivateVaultStep.inspectFolder:
          if (!_left(file)) continue;
          // A fresh marker is unnecessary. Close an open folder synchronously
          // so simultaneous ACL edits cannot undo one another.
          if (await PrivateFiles.dirOpen(file.parent)) PrivateFiles.closeDirSync(file.parent);
          return;
        case core.PrivateVaultStep.marker:
          _leave(file);
        case core.PrivateVaultStep.scrub:
          if (file.existsSync()) _scrub(file);
        case core.PrivateVaultStep.deleteVault:
          await MacPlatform.keyDelete(account);
      }
    }
  }

  /// [file] overwritten with the [marker] alone.
  static void _leave(File file) {
    if (file.existsSync()) _blank(file);
    PrivateFiles.writeSync(file, marker);
  }

  /// Whether [file] is as [_leave] leaves it: a file of its own, no link, with the [marker] in it to the byte, and
  /// closed to others where its mode says so. (On Windows only a program could say, and the marker is nothing secret:
  /// a secret written in its place later comes in a new file, closed before a word goes in.)
  static bool _left(File file) {
    try {
      if (FileSystemEntity.typeSync(file.path, followLinks: false) != FileSystemEntityType.file) return false;
      final stat = file.statSync();
      return core.deskVaultMarker(
        markers: true, posix: PrivateFiles.accessModel == PrivateAccessModel.posix,
        mode: stat.mode, size: stat.size, marker: marker,
      ) && file.readAsStringSync() == marker;
    } catch (_) {
      return false;
    }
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
