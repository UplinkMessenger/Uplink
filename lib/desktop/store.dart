import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, kReleaseMode, visibleForTesting;
import '../platform_info.dart';

import 'package:uplink_core/uplink_core.dart' as core;
import '../standalone/bookkeeping.dart';
import '../standalone/record_file.dart';
import 'link/link.dart';
import 'platform.dart';
import 'private_files.dart';
import 'profile.dart';

export 'profile.dart' show DeskProfile, DeskProfileUnavailable;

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
/// apart, sealed with a key made from the pairing's (cache.dart; docs/app/desktop.md, "What the Mac keeps").
///
/// The key is kept in the Keychain. Where the Keychain will not take it (a build signed to run on this Mac alone
/// loses its Keychain items' trust with every rebuild, and macOS would ask for the password each time), it is kept
/// in the app's own folder, in a file only the person's account can read: [keychain] false.
class DeskStore implements LinkStore {
  DeskStore(this.dir, {this.keychain = true, DeskProfile? profile})
      : profile = profile ?? DeskProfile(dataDir: dir, cacheDir: Directory('${dir.path}/cache'), stateDir: dir, isolated: true);

  final Directory dir;
  final bool keychain;
  final DeskProfile profile;

  /// A local `flutter build macos --release` is still signed ad hoc. Decide once
  /// before opening any store, including the helpers that use [defaultDir].
  static Future<DeskStore> forLaunch({required bool macOS, String? folder, bool keychain = const bool.fromEnvironment('GHOST_DESK_KEYCHAIN', defaultValue: kReleaseMode)}) async {
    final signing = core.deskSigning(mac: macOS, keychain: keychain, signed: macOS && keychain && await MacPlatform.hasSigningTeam());
    final localMac = signing.local;
    final profile = DeskProfile.resolve(folder: folder, localMac: localMac);
    if (profile.isolated) await profile.ensureAccessible();
    DeskProfile.localMac = localMac;
    DeskProfile.activate(profile);
    return DeskStore(profile.dataDir, keychain: signing.vault, profile: profile);
  }

  /// A preview without the Keychain needs its own profile. Otherwise it could
  /// open a signed install's conversations without its identity or lock.
  static Directory defaultDir() => DeskProfile.defaultDir(localMac: DeskProfile.localMac);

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

  // The large snapshot rarely changes. Two atomic overlays hold only what
  // changed since that snapshot: one the long lists of activity, one the small
  // marks that nearly every message moves (Bookkeeping). Apart, a mark doesn't
  // write the lists again, and a version from before the marks' file starts:
  // it refuses a key it doesn't know in the other.
  // A new snapshot invalidates the old overlays *at the rename*, even if
  // the process dies before the obsolete files can be unlinked.
  List<core.Kept> _halves = const [];
  File _overlay(String name) => File('${dir.path}/prefs.$name.json');
  File get _activity => _overlay('activity');
  File get _marks => _overlay('marks');
  String? _revision;
  Map<String, String>? _snapshot;
  Map<String, String>? _committed;
  Map<String, String>? _writing;

  // How long the snapshot is; whether marks are kept beside it; and whether
  // the last overlays were not all written, so that the next save writes the
  // snapshot, whatever it changes.
  int _size = 0;
  bool _marked = false, _torn = false;

  /// For a test: the files put in place since this was last cleared, by name, how many times and with how many bytes.
  @visibleForTesting
  static final written = <String, ({int times, int bytes})>{};

  /// For a test: how many characters were made into JSON and UTF-8 on this isolate for a snapshot.
  @visibleForTesting
  static int encoded = 0;

  Future<void> _replace(File target, List<int> bytes) async {
    assert(() {
      final name = target.uri.pathSegments.last, had = written[name];
      written[name] = (times: (had?.times ?? 0) + 1, bytes: (had?.bytes ?? 0) + bytes.length);
      return true;
    }());
    // A process can die after creating the temporary file. A later
    // process with the same pid starts counting at zero again. Leave
    // any such file alone and reserve a fresh name for this checkpoint.
    File tmp;
    while (true) {
      tmp = File('${target.path}.$pid.${_writes++}.tmp');
      try {
        await tmp.create(exclusive: true);
        break;
      } on PathExistsException {
        if (await FileSystemEntity.type(tmp.path, followLinks: false) != FileSystemEntityType.file) rethrow;
      }
    }
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);
    } catch (_) {
      try {
        await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  /// [fold]: marks go into the snapshot itself, as a version from before their overlay keeps them.
  Future<void> _persist(Map<String, String> value, {bool fold = false}) async {
    final previous = _committed;
    final base = _snapshot;
    final revision = _revision;
    // Compare existing maps locally. Only changed data crosses the bridge.
    final plan = core.deskPersist((
      torn: _torn, fold: fold, marked: _marked, previous: previous != null,
      same: previous != null && previous.length == value.length && value.keys.every((key) => previous[key] == value[key]),
      base: base != null, revision: revision != null,
    ));
    if (plan == core.DeskPersist.skip) return;
    await closeFolder();
    if (plan == core.DeskPersist.delta) {
      final beside = await Bookkeeping.beside(revision: revision!, base: base!, kept: previous!, now: value);
      final overlays = beside?.map((name, text) => MapEntry(name, utf8.encode(text)));
      final delta = overlays == null ? null : core.deskOverlayWrite(
        marks: overlays['marks']?.length, activity: overlays.containsKey('activity'),
        record: _size, fold: fold, marked: _marked, torn: _torn,
      );
      if (delta != null) {
        _torn = true;
        for (final name in delta.write) {
          await _replace(_overlay(name), overlays![name]!);
          _marked = delta.marked;
        }
        _torn = false;
        _committed = value;
        return;
      }
    }

    final snapshot = core.deskSnapshot(
      keys: value.keys.toList(), fold: fold, micros: DateTime.now().microsecondsSinceEpoch, process: pid, writes: _writes,
      revision: revision != null,
    );
    final next = snapshot.revision;
    final bytes = await core.settingsEncode(prefs: Bookkeeping.entries(value), revision: next, halves: _halves);
    await _replace(_prefs, bytes);
    _revision = next;
    _snapshot = _committed = value;
    _size = bytes.length;
    _marked = _torn = false;
    for (final name in snapshot.retire) {
      try {
        await _overlay(name).delete();
      } on FileSystemException {
        // No overlay yet, or a stale one that the new revision already excludes.
      }
    }
  }

  Future<void> _writePrefs(Map<String, String> value, {bool fold = false}) {
    _writing = value;
    final next = _prefsOp.then((_) => _persist(value, fold: fold)).whenComplete(() {
      if (identical(_writing, value)) _writing = null;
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

  // Room cursors often arrive in several waves at launch. Combine these
  // small updates without changing the snapshot format that older releases
  // read. The first update starts a fixed deadline, even under steady traffic.

  Map<String, String>? _prefsNext;
  Completer<void>? _batch;
  Timer? _ordinary, _bookkeepingDeadline;

  @override
  Future<PairedPhone?> load() {
    final gen = _pairingGen;
    return _enqueuePairing(() async {
      try {
        if (!await _pairing.exists()) return null;
        final text = await _pairing.readAsString();
        final plan = core.pairReadFile(text, keychain);
        if (plan == null) return null;
        String? key, link;
        var step = core.pairUnlock(plan, null);
        while (step != core.PairUnlock.recover) {
          switch (step) {
            case core.PairUnlock.key:
              key = await MacPlatform.keyRead(plan.keySlot!);
              step = core.pairUnlock(plan, (step: step, length: key?.length));
            case core.PairUnlock.link:
              link = await MacPlatform.keyRead(plan.linkSlot!);
              step = core.pairUnlock(plan, (step: step, length: link?.length));
            case core.PairUnlock.refuse:
              throw const KeychainUnavailable();
            case core.PairUnlock.recover:
              break;
          }
        }
        final row = core.pairRecoverFile(text: text, key: key, link: link);
        if (row == null) return null;
        final phone = PairedPhone(
          id: row.id, name: row.name, key: row.key, mode: row.mode, relay: row.relay,
          since: DateTime.fromMillisecondsSinceEpoch(row.since), host: row.host, port: row.port, link: row.link,
        );
        // Migrate inside the held queue. Enqueueing another save would wait for this load.
        if (plan.migrate) await _saveLocked(gen, row);
        return phone;
      } on KeychainUnavailable {
        rethrow;
      } catch (_) {
        return null;
      }
    });
  }

  Future<void> _saveLocked(int gen, core.PairStored phone) async {
    if (gen != _pairingGen) return;
    await closeFolder();
    if (gen != _pairingGen) return;
    final prior = keychain && await _pairing.exists() ? await _pairing.readAsString() : null;
    final record = core.pairWriteFile(phone: phone, vault: keychain, previous: prior);
    final slots = record.slots;
    final publication = record.publication;
    try {
      for (final step in publication.steps) {
        switch (step) {
          case core.PairSaveStep.key:
            await VaultFiles.writeVerified(slots.account, record.key!);
            if (gen != _pairingGen) return;
          case core.PairSaveStep.link:
            await VaultFiles.writeVerified(slots.link, record.link!);
            if (gen != _pairingGen) return;
          case core.PairSaveStep.publish:
            await PrivateFiles.write(_pairing, record.text);
        }
      }
    } catch (_) {
      for (final slot in publication.rollback) {
        await MacPlatform.keyDelete(slot);
      }
      rethrow;
    }
    for (final slot in publication.retire) {
      await MacPlatform.keyDelete(slot);
    }
  }

  @override
  Future<void> save(PairedPhone p) {
    final gen = _pairingGen;
    // Snapshot mutable fields synchronously at call time so later mutations cannot mix across queued writes.
    final core.PairStored row = (
      id: p.id, name: p.name, mode: p.mode, relay: p.relay,
      since: p.since.millisecondsSinceEpoch, host: p.host, port: p.port,
      key: Uint8List.fromList(p.key), link: p.link == null ? null : Uint8List.fromList(p.link!),
    );
    return _enqueuePairing(() => _saveLocked(gen, row));
  }

  @override
  Future<void> clear() {
    // Invalidate all prior-generation saves immediately so queued or mid-flight saves cannot resurrect the pairing.
    _pairingGen++;
    return _enqueuePairing(() async {
      final errors = <Object>[];
      if (keychain) {
        for (final account in core.pairAccounts()) {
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
    final latest = _prefsNext ?? _writing ?? _committed;
    if (latest != null) return Map.of(latest);
    // A recovery rename must not cross a save or another opening read.
    final read = _prefsOp.then((_) => _readPrefs());
    _prefsOp = read.then<void>((_) {}, onError: (_) {});
    return read;
  }

  Future<Map<String, String>> _readPrefs() async {
    if (_committed case final kept?) return Map.of(kept);
    final bytes = await readRecordBytes(_prefs);
    if (bytes == null) return {};
    String? marks;
    try {
      marks = await _marks.readAsString();
    } on FileSystemException {
      // A missing or unreadable marks file leaves the snapshot in place.
    }
    // Only a completed read can establish damage. Leave a temporarily
    // unavailable overlay in place and stop before any subsequent save.
    final overlay = await readRecordBytes(_activity);
    String? activity;
    if (overlay != null) {
      try {
        activity = utf8.decode(overlay);
      } on FormatException {
        // Preserve the original bytes once the base has been checked.
      }
    }
    var opened = await core.desktopSettings(bytes: bytes, marks: marks, activity: activity);
    if (opened.damaged) {
      await putRecordAside(_prefs);
      return {};
    }
    if (overlay != null && (activity == null || opened.record == null)) {
      await putRecordAside(_activity);
      if (activity != null) opened = await core.desktopSettings(bytes: bytes, marks: marks, activity: null);
    }
    final record = opened.record;
    if (record == null) throw const FormatException('Invalid settings record');
    final base = Bookkeeping.prefs(record.prefs);
    final merged = Map.of(base);
    for (final patch in [record.marks, record.activity]) {
      if (patch != null) merged.addAll(Bookkeeping.prefs(patch));
    }
    final newer = _prefsNext ?? _writing ?? _committed;
    if (newer != null) return Map.of(newer);
    _revision = record.revision;
    _halves = record.halves;
    _snapshot = base;
    _committed = merged;
    _size = opened.size;
    _marked = record.marks != null;
    return Map.of(merged);
  }

  void _commitBatch({bool fold = false}) {
    _ordinary?.cancel();
    _bookkeepingDeadline?.cancel();
    _ordinary = _bookkeepingDeadline = null;
    final batch = _batch!;
    final next = _prefsNext!;
    _batch = null;
    _prefsNext = null;
    batch.complete(_writePrefs(next, fold: fold));
  }

  /// Normal Quit should not have to wait for a bookkeeping deadline. It leaves the marks in the snapshot, where a
  /// version from before their overlay finds them too.
  Future<void> flushPrefs() async {
    final pending = _batch;
    if (pending != null) {
      _commitBatch(fold: true);
      await pending.future;
    }
    await _prefsOp;
    if (!_marked) return;
    // Nothing is lost where this fails: they are kept beside it.
    await (_prefsOp = _prefsOp.then((_) => _marked ? _persist(_committed!, fold: true) : null).catchError((_) {}));
  }

  /// Keep a snapshot at call time. An ordinary edit in a batch of cursors
  /// still saves within its usual 200 ms, or sooner at the earlier deadline.
  /// Every caller awaits the same atomic write, including any write error.
  Future<void> savePrefs(Map<String, String> prefs, {String? changedKey}) {
    _prefsNext = Map.of(prefs);
    final batch = _batch ??= Completer<void>();
    final plan = core.deskSaveTimer(
      mac: PlatformInfo.isMacOS, key: changedKey, ordinary: _ordinary != null, bookkeeping: _bookkeepingDeadline != null,
    );
    if (plan.delay != 0) {
      final timer = Timer(Duration(milliseconds: plan.delay), _commitBatch);
      if (plan.ordinary) {
        _ordinary = timer;
      } else {
        _bookkeepingDeadline = timer;
      }
    }
    return batch.future;
  }
}
