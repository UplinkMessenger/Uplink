import 'dart:async';
import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:io';

import 'disk_cache.dart';

export 'disk_cache.dart' show DiskGroup, DiskUsage;

/// Supported cache size limits in MiB; null means Off.
final fileCacheSizeChoices = List<int?>.unmodifiable(_choices.sizes);

/// Supported cache expiry windows in days since last written; null means Off.
final fileCacheExpiryChoices = List<int?>.unmodifiable(_choices.expiry);
final _choices = core.filesCacheChoices();

/// Whether changing from [current] to [next] enables or tightens eviction,
/// which may remove cached files immediately when applied.
bool cachePolicyTightens(CacheLimits current, CacheLimits next) {
  return core.filesCacheTighter(current._value, next._value);
}

/// Per-profile limits for files that can be downloaded again. Both are opt-in
/// so upgrading never silently removes previously available offline downloads.
class CacheLimits {
  const CacheLimits({this.limitMiB, this.days});

  final int? limitMiB;
  final int? days;
  bool get enabled => _schedule(running: true).every != null;

  core.FileCacheSchedule _schedule({required bool running, bool streams = false}) =>
      core.filesCacheSchedule(limits: _value, running: running, streams: streams);

  core.FilesLimits get _value => (mib: limitMiB, days: days);
}

/// Owns maintenance for one FilesStore. Never point this at the whole profile
/// cache, which also contains offline messages and non-cache state.
class FileCacheManager {
  FileCacheManager({
    required Directory Function() data,
    required Directory Function() cache,
    required bool Function(String id) busy,
    required void Function() changed,
    required bool browser,
  }) : _data = data,
       _cache = cache,
       _busy = busy,
       _changed = changed,
       _browser = browser;

  final Directory Function() _data;
  final Directory Function() _cache;
  final bool Function(String id) _busy;
  final void Function() _changed;
  final bool _browser;
  File get _file => File('${_data().path}/cache-limits.json');

  // Serialize scans and edits. A failed operation must not block later ones.
  Future<void> _tail = Future.value();
  Future<T> _queue<T>(Future<T> Function() work) {
    final result = _tail.then((_) => work());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  CacheLimits? _limits;
  Future<CacheLimits> limits() => _queue(_read);

  Future<CacheLimits> _read() async {
    if (_browser) return const CacheLimits();
    if (_limits != null) return _limits!;
    final file = _file;
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return _limits = const CacheLimits();
    if (type != FileSystemEntityType.file) throw const FormatException();
    final found = core.filesCacheRead(await file.readAsString());
    if (found == null) throw const FormatException();
    return _limits = CacheLimits(limitMiB: found.mib, days: found.days);
  }

  Future<DiskUsage> inspect() => _queue(() => _scan());
  Future<DiskUsage> clear(DiskGroup group) => _queue(() => _scan(clear: group));

  Future<DiskUsage> configure(CacheLimits limits) => _queue(() async {
    if (_browser) return const DiskUsage();
    final policy = core.filesCacheWrite(limits._value);
    if (policy == null) throw ArgumentError.value(limits);
    final file = _file;
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.new');
    // Keep an interrupted write separate from the last working policy.
    await tmp.create(exclusive: true);
    try {
      await tmp.writeAsString(policy, flush: true);
      await tmp.rename(file.path);
    } catch (_) {
      if (await tmp.exists()) await tmp.delete();
      rethrow;
    }
    final tighten = cachePolicyTightens(_limits ?? const CacheLimits(), limits);
    _limits = limits;
    _schedule();
    return tighten ? _scan(limits: limits) : _scan();
  });

  bool _running = false;
  Timer? _daily;
  Timer? _pending;

  /// Call after the upload queue has been restored. Until then its source
  /// files may look idle. Failed automatic checks can be retried from Settings.
  Future<void> start() async {
    if (_browser || _running) return;
    _running = true;
    await _maintain();
    _schedule();
  }

  void _schedule() {
    _daily?.cancel();
    final every = _limits?._schedule(running: _running).every;
    if (every != null) {
      _daily = Timer.periodic(Duration(milliseconds: every), (_) => unawaited(_maintain()));
    }
  }

  /// Coalesce bursts of transfers and give the caller time to use a newly
  /// returned path. A long transfer or live player stays protected by _busy.
  void added() {
    final quiet = _limits?._schedule(running: _running).quiet;
    if (quiet == null) return;
    _pending?.cancel();
    _pending = Timer(Duration(milliseconds: quiet), () {
      _pending = null;
      unawaited(_maintain());
    });
  }

  Future<void> _maintain() async {
    try {
      await _queue(() async {
        final limits = await _read();
        if (limits._schedule(running: _running).every != null) await _scan(limits: limits, automatic: true);
      });
    } catch (_) {
      // An unreadable policy must never default to destructive eviction.
    }
  }

  /// Partial streams have their own safety cap even without user limits.
  Future<void> trimStreams() async {
    if (_browser) return;
    await _queue(() => _scan(streamsOnly: true));
  }

  Future<DiskUsage> _scan({
    CacheLimits limits = const CacheLimits(),
    DiskGroup? clear,
    bool automatic = false,
    bool streamsOnly = false,
  }) async {
    if (_browser) return const DiskUsage();
    final policy = limits._schedule(running: _running, streams: streamsOnly);
    final result = await sweepDiskCache(
      _cache(),
      busy: (id) => (automatic && !_running) || _busy(id),
      clear: clear,
      limitBytes: policy.bytes,
      maxAge: policy.age == null ? null : Duration(milliseconds: policy.age!),
      streamsOnly: streamsOnly,
    );
    if (result.removed > 0) _changed();
    return result;
  }

  Future<void> stop() {
    _running = false;
    _daily?.cancel();
    _pending?.cancel();
    _pending = null;
    return _queue(() async {
      _limits = null;
    });
  }
}
