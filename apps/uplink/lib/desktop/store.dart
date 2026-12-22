import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, kReleaseMode, visibleForTesting;
import '../platform_info.dart';

import '../standalone/bookkeeping.dart';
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
  static const _otherAccount = 'pairing-key-next';
  static const _otherLinkAccount = 'pairing-link-next';

  /// A local `flutter build macos --release` is still signed ad hoc. Decide once
  /// before opening any store, including the helpers that use [defaultDir].
  static Future<DeskStore> forLaunch({required bool macOS, String? folder, bool keychain = const bool.fromEnvironment('GHOST_DESK_KEYCHAIN', defaultValue: kReleaseMode)}) async {
    _localMac = macOS && (!keychain || !await MacPlatform.hasSigningTeam());
    final dir = folder == null || folder.isEmpty ? defaultDir() : Directory(folder);
    return DeskStore(dir, keychain: keychain && !_localMac);
  }

  static bool _localMac = false;

  /// A preview without the Keychain needs its own profile. Otherwise it could
  /// open a signed install's conversations without its identity or lock.
  static Directory defaultDir() {
    final name = PlatformInfo.isMacOS && const bool.fromEnvironment('UPLINK_REVIEW')
        ? 'Uplink Review'
        : _localMac
        ? 'Ghost Messaging Local'
        : 'Ghost Messaging';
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

  // The large snapshot rarely changes. Two atomic overlays hold only what
  // changed since that snapshot: one the long lists of activity, one the small
  // marks that nearly every message moves (Bookkeeping). Apart, a mark doesn't
  // write the lists again, and a version from before the marks' file starts:
  // it refuses a key it doesn't know in the other.
  // A new snapshot invalidates the old overlays *at the rename*, even if
  // the process dies before the obsolete files can be unlinked.
  static const _revisionKey = '__uplink_activity_base_v1';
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

  // A small change to a relay cursor can require a full checkpoint. Reuse the
  // UTF-8 for large unchanged values from the last successful checkpoint.
  // Keep the same JSON and key order, with both keys and values escaped by
  // the standard encoder. Never retain more than 4 MiB across writes.
  Map<String, List<int>> _encoded = const {};
  static final _jsonBytes = JsonUtf8Encoder();

  Uint8List _checkpoint(Map<String, String> values, Map<String, List<int>> keep) {
    final out = BytesBuilder(copy: false);
    final small = StringBuffer('{');
    var budget = 4 * 1024 * 1024;
    var first = true;
    for (final entry in values.entries) {
      if (!first) small.write(',');
      first = false;
      final key = entry.key, value = entry.value;
      assert(() {
        encoded += key.length + (value.length >= 4096 && _snapshot?[key] == value && _encoded[key] != null ? 0 : value.length);
        return true;
      }());
      small..write(jsonEncode(key))..write(':');
      if (value.length < 4096) {
        small.write(jsonEncode(value));
        continue;
      }
      out.add(utf8.encode(small.toString()));
      small.clear();
      final prior = _snapshot?[key] == value ? _encoded[key] : null;
      final bytes = prior ?? _jsonBytes.convert(value);
      if (bytes.length <= budget) {
        budget -= bytes.length;
        keep[key] = bytes;
      }
      out.add(bytes);
    }
    small.write('}');
    out.add(utf8.encode(small.toString()));
    return out.takeBytes();
  }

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
    final tmp = File('${target.path}.$pid.${_writes++}.tmp');
    await tmp.create(exclusive: true);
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
    if (!_torn && !(fold && _marked) && previous != null && previous.length == value.length &&
        value.keys.every((key) => previous[key] == value[key])) {
      return;
    }
    await closeFolder();

    final base = _snapshot;
    final revision = _revision;
    // Deletions and settings changes checkpoint the complete, newest map.
    if (!_torn && base != null && revision != null && previous != null) {
      final beside = Bookkeeping.beside(base: base, kept: previous, now: value);
      final overlays = beside?.map((name, changes) => MapEntry(name, _jsonBytes.convert({'base': revision, 'changes': changes})));
      final marks = overlays?['marks'];
      if (overlays != null && !(fold && (_marked || marks != null)) && !Bookkeeping.tooLong(marks?.length ?? 0, _size)) {
        _torn = true;
        for (final MapEntry(key: name, value: bytes) in overlays.entries) {
          await _replace(_overlay(name), bytes);
          if (name == 'marks') _marked = true;
        }
        _torn = false;
        _committed = value;
        return;
      }
    }

    final next = value.keys.any((key) => Bookkeeping.activity(key) || !fold && Bookkeeping.mark(key))
        ? '${DateTime.now().microsecondsSinceEpoch}-$pid-$_writes'
        : null;
    final encoded = <String, List<int>>{};
    final bytes = _checkpoint({...value, _revisionKey: ?next}, encoded);
    await _replace(_prefs, bytes);
    _encoded = encoded;
    _revision = next;
    _snapshot = _committed = value;
    _size = bytes.length;
    _marked = _torn = false;
    for (final overlay in [if (revision != null) _activity, _marks]) {
      try {
        await overlay.delete();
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
  static const _prefsEvery = Duration(milliseconds: 200);
  static const _bookkeepingEvery = Duration(milliseconds: 1500);
  static bool _bookkeeping(String? key) =>
      key == 'relay_host_activity' || key == 'analytics_queue' || (key?.startsWith('hub_room_at|') ?? false);

  Map<String, String>? _prefsNext;
  Completer<void>? _batch;
  Timer? _ordinary, _bookkeepingDeadline;

  @override
  Future<PairedPhone?> load() {
    final gen = _pairingGen;
    return _enqueuePairing(() async {
      try {
        if (!await _pairing.exists()) return null;
        final o = jsonDecode(await _pairing.readAsString()) as Map<String, dynamic>;
        final other = o['alternate'] == true;
        final key = (o['key'] as String?) ?? (keychain ? await MacPlatform.keyRead(other ? _otherAccount : _account) : null);
        if (key == null) {
          if (keychain && o['id'] is String) throw const KeychainUnavailable();
          return null;
        }
        // The key connections are made under now (D7), where the two have changed it: beside the pairing's.
        final link = (o['link'] as String?) ?? (keychain && o['linked'] == true ? await MacPlatform.keyRead(other ? _otherLinkAccount : _linkAccount) : null);
        if (keychain && o['linked'] == true && (link == null || link.isEmpty)) throw const KeychainUnavailable();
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
        if (keychain && (o['key'] != null || o['link'] != null)) {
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
    // Stage replacements in the inactive vault slots. Atomic metadata replacement is the commit point.
    // A second key failing to save, a disk error or an interrupted save leaves the previous pair usable.
    Map? prior;
    if (keychain && await _pairing.exists()) {
      try {
        prior = jsonDecode(await _pairing.readAsString()) as Map;
      } on FormatException {
        // A malformed file named no usable pairing.
      }
    }
    final replacing = prior != null && (prior['key'] == null || prior['linked'] == true);
    final other = replacing && prior['alternate'] != true;
    final account = other ? _otherAccount : _account;
    final linkAccount = other ? _otherLinkAccount : _linkAccount;
    try {
      if (keychain) {
        await VaultFiles.writeVerified(account, key);
        if (gen != _pairingGen) return;
        if (link != null) await VaultFiles.writeVerified(linkAccount, link);
        if (gen != _pairingGen) return;
      }
      final text = jsonEncode({
        'id': id,
        'name': name,
        'mode': mode,
        'relay': relay,
        'since': since,
        'host': host,
        'port': port,
        if (other) 'alternate': true,
        if (!keychain) 'key': key,
        if (keychain && link != null) 'linked': true,
        if (!keychain && link != null) 'link': link,
      });
      await PrivateFiles.write(_pairing, text);
    } catch (_) {
      if (keychain) {
        await MacPlatform.keyDelete(account);
        if (link != null) await MacPlatform.keyDelete(linkAccount);
      }
      rethrow;
    }
    if (replacing) {
      await MacPlatform.keyDelete(other ? _account : _otherAccount);
      await MacPlatform.keyDelete(other ? _linkAccount : _otherLinkAccount);
    }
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
    return _enqueuePairing(() => _saveLocked(gen: gen, id: id, name: name, mode: mode, relay: relay, since: since, host: host, port: port, key: key, link: link));
  }

  @override
  Future<void> clear() {
    // Invalidate all prior-generation saves immediately so queued or mid-flight saves cannot resurrect the pairing.
    _pairingGen++;
    return _enqueuePairing(() async {
      final errors = <Object>[];
      if (keychain) {
        for (final account in const [_account, _linkAccount, _otherAccount, _otherLinkAccount]) {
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
    final base = <String, String>{};
    final int size;
    try {
      if (!await _prefs.exists()) return {};
      final text = await _prefs.readAsString();
      final raw = jsonDecode(text) as Map;
      base.addAll({for (final e in raw.entries) '${e.key}': '${e.value}'});
      size = text.length;
    } catch (_) {
      return {};
    }
    final revision = base.remove(_revisionKey);
    final merged = Map.of(base);
    if (revision != null && await _activity.exists()) {
      final patch = jsonDecode(await _activity.readAsString());
      if (patch is! Map || patch['base'] is! String) throw const FormatException('Invalid activity snapshot');
      if (patch['base'] == revision) {
        final changes = Map<String, String>.from(patch['changes'] as Map);
        if (!changes.keys.every(Bookkeeping.activity)) throw const FormatException('Invalid activity keys');
        merged.addAll(changes);
      }
    }
    // Marks that can't be read are only older ones: the app starts without them.
    Map<String, String>? marks;
    if (revision != null) {
      try {
        marks = Bookkeeping.read(await _marks.readAsString(), revision, Bookkeeping.mark);
      } on FileSystemException {
        // None are kept beside this snapshot.
      }
    }
    merged.addAll(marks ?? const {});
    final newer = _prefsNext ?? _writing ?? _committed;
    if (newer != null) return Map.of(newer);
    _revision = revision;
    _snapshot = base;
    _committed = merged;
    _size = size;
    _marked = marks != null;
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
    if (PlatformInfo.isMacOS && _bookkeeping(changedKey)) {
      if (_ordinary == null) _bookkeepingDeadline ??= Timer(_bookkeepingEvery, _commitBatch);
    } else {
      _ordinary ??= Timer(_prefsEvery, _commitBatch);
    }
    return batch.future;
  }
}
