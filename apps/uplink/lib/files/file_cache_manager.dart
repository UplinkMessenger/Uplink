import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'disk_cache.dart';

export 'disk_cache.dart' show DiskGroup, DiskUsage;

/// Supported cache size limits in MiB; null means Off.
const fileCacheSizeChoices = <int?>[null, 256, 1024, 2048, 5120];

/// Supported cache expiry windows in days since last written; null means Off.
const fileCacheExpiryChoices = <int?>[null, 7, 14, 30, 90];

/// Whether changing from [current] to [next] enables or tightens eviction,
/// which may remove cached files immediately when applied.
bool cachePolicyTightens(CacheLimits current, CacheLimits next) {
  final tighterLimit = next.limitMiB != null && (current.limitMiB == null || next.limitMiB! < current.limitMiB!);
  final tighterDays = next.days != null && (current.days == null || next.days! < current.days!);
  return tighterLimit || tighterDays;
}

/// Per-profile limits for files that can be downloaded again. Both are opt-in
/// so upgrading never silently removes previously available offline downloads.
class CacheLimits {
  const CacheLimits({this.limitMiB, this.days});

  final int? limitMiB;
  final int? days;
  bool get enabled => limitMiB != null || days != null;
  int? get _bytes => limitMiB == null ? null : limitMiB! << 20;
  Duration? get _age => days == null ? null : Duration(days: days!);

  bool get _valid => fileCacheSizeChoices.contains(limitMiB) && fileCacheExpiryChoices.contains(days);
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
    final json = jsonDecode(await file.readAsString());
    if (json case {'version': 1, 'limitMiB': final int? limit, 'days': final int? days}) {
      final limits = CacheLimits(limitMiB: limit, days: days);
      if (limits._valid) return _limits = limits;
    }
    throw const FormatException();
  }

  Future<DiskUsage> inspect() => _queue(() => _scan());
  Future<DiskUsage> clear(DiskGroup group) => _queue(() => _scan(clear: group));

  Future<DiskUsage> configure(CacheLimits limits) => _queue(() async {
    if (_browser) return const DiskUsage();
    if (!limits._valid) throw ArgumentError.value(limits);
    final file = _file;
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.new');
    // Keep an interrupted write separate from the last working policy.
    await tmp.create(exclusive: true);
    try {
      await tmp.writeAsString(jsonEncode({'version': 1, 'limitMiB': limits.limitMiB, 'days': limits.days}), flush: true);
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
    if (_running && _limits?.enabled == true) {
      _daily = Timer.periodic(const Duration(days: 1), (_) => unawaited(_maintain()));
    }
  }

  /// Coalesce bursts of transfers and give the caller time to use a newly
  /// returned path. A long transfer or live player stays protected by _busy.
  void added() {
    if (!_running || _limits?.enabled != true) return;
    _pending?.cancel();
    _pending = Timer(const Duration(minutes: 1), () {
      _pending = null;
      unawaited(_maintain());
    });
  }

  Future<void> _maintain() async {
    try {
      await _queue(() async {
        final limits = await _read();
        if (_running && limits.enabled) await _scan(limits: limits, automatic: true);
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
    final result = await sweepDiskCache(
      _cache(),
      busy: (id) => (automatic && !_running) || _busy(id),
      clear: clear,
      limitBytes: streamsOnly ? 1 << 30 : limits._bytes,
      maxAge: streamsOnly ? const Duration(days: 14) : limits._age,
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
