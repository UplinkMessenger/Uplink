import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, kReleaseMode;
import '../platform_info.dart';

import 'link/link.dart';
import 'platform.dart';
import 'private_files.dart';

/// Thrown when one or more pairing clear operations fail (for example, deleting Keychain/vault items or `pairing.json`).
class DeskStoreException implements Exception {
  const DeskStoreException(this.message, {this.errors = const []});
  final String message;
  final List<Object> errors;

  @override
  String toString() => 'DeskStoreException: $message';
}

/// Where the Mac keeps what it must between runs: the pairing (who the phone is, how the two connect, and the
/// pairing's key) and the person's choices (the theme, the relay's address). What was read from the phone is kept
/// apart, sealed with a key made from the pairing's (cache.dart; docs/desktop.md, "What the Mac keeps").
///
/// The key is kept in the Keychain. Where the Keychain will not take it (a build signed to run on this Mac alone
/// loses its Keychain items' trust with every rebuild, and macOS would ask for the password each time), it is kept
/// in the app's own folder, in a file only the person's account can read: [keychain] false.
class DeskStore implements LinkStore {
  DeskStore(this.dir, {this.keychain = true});

  final Directory dir;
  final bool keychain;

  /// The name the pairing's key is kept under in the Keychain.
  static const _account = 'pairing-key';
  static const _linkAccount = 'pairing-link';

  /// A local `flutter build macos --release` is still signed ad hoc. Decide once
  /// before opening any store, including the helpers that use [defaultDir].
  static Future<DeskStore> forLaunch({
    required bool macOS,
    String? folder,
    bool keychain = const bool.fromEnvironment('GHOST_DESK_KEYCHAIN', defaultValue: kReleaseMode),
  }) async {
    _localMac = macOS && (!keychain || !await MacPlatform.hasSigningTeam());
    final dir = folder == null || folder.isEmpty ? defaultDir() : Directory(folder);
    return DeskStore(dir, keychain: keychain && !_localMac);
  }

  static bool _localMac = false;

  /// A preview without the Keychain needs its own profile. Otherwise it could
  /// open a signed install's conversations without its identity or lock.
  static Directory defaultDir() {
    final name = PlatformInfo.isMacOS && const bool.fromEnvironment('UPLINK_REVIEW') ? 'Uplink Review' : _localMac ? 'Ghost Messaging Local' : 'Ghost Messaging';
    final appData = PlatformInfo.environment['APPDATA'];
    if (PlatformInfo.isWindows && appData != null) return Directory('$appData\\$name');
    // iOS gives a Flutter app no HOME: the container is the parent of its tmp folder.
    final home = PlatformInfo.environment['HOME'] ?? (PlatformInfo.isIOS ? Directory.systemTemp.parent.path : Directory.systemTemp.path);
    return Directory('$home/Library/Application Support/$name');
  }

  /// The two files: the paired phone, and this computer's choices.
  File get _pairing => File('${dir.path}/pairing.json');
  File get _prefs => File('${dir.path}/prefs.json');

  /// Serializes all pairing operations (save, clear, load), including Keychain calls, so a slow or overlapping save
  /// can never resurrect a pairing after [clear].
  Future<void> _pairingOp = Future.value();
  int _pairingGen = 0;

  /// Serializes prefs writes independently from pairing lifecycle; each temporary file has a name of its own.
  Future<void> _prefsOp = Future.value();
  int _writes = 0;

  Future<T> _enqueuePairing<T>(Future<T> Function() action) {
    final prev = _pairingOp;
    final next = prev.catchError((_) {}).then((_) => action());
    _pairingOp = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  /// Written whole to a file beside it and moved into place, one write after another: two choices changed at once
  /// are two writes, and the later is what is kept.
  Future<void> _writePrefs(Map<String, String> value) {
    final text = jsonEncode(value);
    final next = _prefsOp.catchError((_) {}).then((_) async {
      await closeFolder();
      final tmp = File('${_prefs.path}.${_writes++}.tmp');
      try {
        await tmp.writeAsString(text, flush: true);
        await tmp.rename(_prefs.path);
      } catch (_) {
        try {
          if (await tmp.exists()) await tmp.delete();
        } catch (_) {}
        rethrow;
      }
    });
    _prefsOp = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  /// Closes the app's folder to every other account (`chmod 700` and verified on POSIX; Windows uses NTFS ACLs and
  /// iOS uses its app sandbox) as the app opens, before anything is written in it. Best effort, as it always was: a
  /// folder that is a link, owned by another account (after one `sudo` run), on a file system that keeps no modes
  /// (exFAT, vfat, CIFS) or whose ACL can't be read back is logged and left as it is, so the app still opens and its
  /// choices and pairing are still written (PR #2003's review, blocker).
  Future<void> closeFolder() async {
    try {
      await PrivateFiles.closeDir(dir);
    } catch (e) {
      debugPrint('Couldn\'t close ${dir.path} to other accounts: $e');
    }
  }

  /// The choices are written at most once in [_prefsEvery]: several changed together (a screen's worth, a store's
  /// bookkeeping) are one write of the newest, where each was the whole file written and a program started
  /// (docs/performance-audit.md). Every caller's future ends when a write holding its choices has.
  static const _prefsEvery = Duration(milliseconds: 200);
  Map<String, String>? _prefsNext;
  Future<void>? _prefsGoing;

  @override
  Future<PairedPhone?> load() {
    final gen = _pairingGen;
    return _enqueuePairing(() async {
      try {
        if (!await _pairing.exists()) return null;
        final o = jsonDecode(await _pairing.readAsString()) as Map<String, dynamic>;
        final key = (o['key'] as String?) ?? (keychain ? await MacPlatform.keyRead(_account) : null);
        if (key == null) return null;
        // The key connections are made under now (D7), where the two have changed it: beside the pairing's.
        final link = (o['link'] as String?) ?? (keychain && o['linked'] == true ? await MacPlatform.keyRead(_linkAccount) : null);
        final phone = PairedPhone(
          id: o['id'] as String,
          name: (o['name'] as String?) ?? 'Your phone',
          key: base64.decode(key),
          mode: (o['mode'] as String?) ?? 'both',
          relay: (o['relay'] as String?) ?? '',
          since: DateTime.fromMillisecondsSinceEpoch((o['since'] as num?)?.toInt() ?? 0),
          host: o['host'] as String?,
          port: (o['port'] as num?)?.toInt(),
          link: link == null || link.isEmpty ? null : base64.decode(link),
        );
        // Kept in the file before Windows and Linux had a vault of their own (system_vault.dart): moved in now.
        // Run inline on the already-held pairing queue rather than awaiting save() (which would deadlock behind load()).
        if (keychain && (o['key'] != null || o['link'] != null) && VaultFiles.marking) {
          try {
            await _saveLocked(
              gen: gen,
              id: phone.id,
              name: phone.name,
              mode: phone.mode,
              relay: phone.relay,
              since: phone.since.millisecondsSinceEpoch,
              host: phone.host,
              port: phone.port,
              key: base64.encode(phone.key),
              link: phone.link == null ? null : base64.encode(phone.link!),
            );
          } catch (_) {}
        }
        return phone;
      } on KeychainUnavailable {
        rethrow;
      } catch (_) {
        return null;
      }
    });
  }

  Future<void> _saveLocked({
    required int gen,
    required String id,
    required String name,
    required String mode,
    required String relay,
    required int since,
    required String? host,
    required int? port,
    required String key,
    required String? link,
  }) async {
    if (gen != _pairingGen) return;
    await closeFolder();
    if (gen != _pairingGen) return;
    final kept = keychain && await MacPlatform.keyWrite(_account, key);
    if (gen != _pairingGen) return;
    final linkKept = link != null && keychain && await MacPlatform.keyWrite(_linkAccount, link);
    if (gen != _pairingGen) return;
    final text = jsonEncode({
      'id': id,
      'name': name,
      'mode': mode,
      'relay': relay,
      'since': since,
      'host': host,
      'port': port,
      // In the file only where the Keychain/vault did not take it.
      if (!kept) 'key': key,
      if (linkKept) 'linked': true,
      if (link != null && !linkKept) 'link': link,
    });
    // The writer names its own temporary file (pid, count and random), so one left by a crash never blocks a save.
    await PrivateFiles.write(_pairing, text);
  }

  @override
  Future<void> save(PairedPhone p) {
    final gen = _pairingGen;
    // Snapshot mutable fields synchronously at call time so later mutations cannot mix across queued writes.
    final id = p.id;
    final name = p.name;
    final mode = p.mode;
    final relay = p.relay;
    final since = p.since.millisecondsSinceEpoch;
    final host = p.host;
    final port = p.port;
    final key = base64.encode(p.key);
    final link = p.link == null ? null : base64.encode(p.link!);
    return _enqueuePairing(
      () => _saveLocked(
        gen: gen,
        id: id,
        name: name,
        mode: mode,
        relay: relay,
        since: since,
        host: host,
        port: port,
        key: key,
        link: link,
      ),
    );
  }

  @override
  Future<void> clear() {
    // Invalidate all prior-generation saves immediately so queued or mid-flight saves cannot resurrect the pairing.
    _pairingGen++;
    return _enqueuePairing(() async {
      final errors = <Object>[];
      if (keychain) {
        for (final account in const [_account, _linkAccount]) {
          try {
            await MacPlatform.keyDeleteOrThrow(account);
          } catch (e) {
            errors.add(e);
          }
        }
      }
      try {
        if (await _pairing.exists()) await _pairing.delete();
      } on PathNotFoundException {
        // Already absent.
      } catch (e) {
        errors.add(e);
      }
      if (errors.length == 1) {
        Error.throwWithStackTrace(errors.first, StackTrace.current);
      }
      if (errors.isNotEmpty) {
        throw DeskStoreException('Failed to clear pairing: ${errors.join('; ')}', errors: errors);
      }
    });
  }

  /// The person's choices on this Mac, by name.
  Future<Map<String, String>> prefs() async {
    // The choices waiting to be written are the choices: read before their write, they are not the file's older ones.
    final waiting = _prefsNext;
    if (waiting != null) return Map.of(waiting);
    try {
      if (!await _prefs.exists()) return {};
      return {for (final e in (jsonDecode(await _prefs.readAsString()) as Map).entries) '${e.key}': '${e.value}'};
    } catch (_) {
      return {};
    }
  }

  /// Keeps the choices, all of them: the newest map given is what the next write holds.
  Future<void> savePrefs(Map<String, String> prefs) {
    _prefsNext = Map.of(prefs);
    return _prefsGoing ??= Future<void>.delayed(_prefsEvery).then((_) {
      final next = _prefsNext!;
      _prefsNext = null;
      _prefsGoing = null;
      return _writePrefs(next);
    });
  }
}
