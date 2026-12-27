import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:io';

import 'package:uplink_crypto/aside.dart';
import '../platform_info.dart';

/// The allowlisted cache groups managed inside a `FilesStore` cache directory.
enum DiskGroup { downloads, streams }

/// Snapshot of allowlisted cache bytes after a [sweepDiskCache] pass:
/// remaining bytes per group, actual deleted bytes, and I/O failure count.
class DiskUsage {
  const DiskUsage({this.downloads = 0, this.streams = 0, this.removed = 0, this.errors = 0});

  final int downloads, streams, removed, errors;

  int get total => downloads + streams;

  @override
  bool operator ==(Object other) =>
      other is DiskUsage && other.downloads == downloads && other.streams == streams && other.removed == removed && other.errors == errors;

  @override
  int get hashCode => Object.hash(downloads, streams, removed, errors);

  @override
  String toString() => 'DiskUsage(downloads: $downloads, streams: $streams, removed: $removed, errors: $errors)';
}

/// A completed download is one file in a directory. A stream is a pair of
/// siblings, with the index deleted first so a partial failure is recoverable.
class _Entry {
  _Entry(this.id, this.group, this.parts);

  final String id;
  final DiskGroup group;
  final List<core.FileCachePart> parts;

  late final int modified;
  core.FilesCacheEntry snapshot(bool busy) => (id: id, stream: group == DiskGroup.streams, parts: parts.length, modified: modified, busy: busy);
}

FileSystemEntityType _type(String path) => FileSystemEntity.typeSync(path, followLinks: false);

bool _safeRoot(Directory root) {
  for (final path in [root.parent.path, root.path]) {
    final type = _type(path);
    if (type == FileSystemEntityType.notFound) return false;
    if (type != FileSystemEntityType.directory) throw FileSystemException('Invalid file cache', path);
  }
  return true;
}

/// Use the same allowlist for inventory and for the final pre-delete check.
/// A link or unexpected second child disqualifies the entire entry.
_Entry? _inspect(Directory root, String id, DiskGroup group) {
  final base = '${root.path}/$id';
  final stream = group == DiskGroup.streams;
  List<FileSystemEntity> children = const [];
  if (!stream) {
    if (_type(base) != FileSystemEntityType.directory) return null;
    children = Directory(base).listSync(followLinks: false);
  }
  final probe = core.filesCacheInspect(base: base, stream: stream, children: children.length, first: children.firstOrNull?.path);
  if (probe == null) return null;
  final paths = stream ? [for (final path in probe) if (_type(path) != FileSystemEntityType.notFound) path] : probe;
  if (stream && paths.isEmpty) return null;
  final parts = <core.FileCachePart>[];
  for (final path in paths) {
    if (_type(path) != FileSystemEntityType.file) return null;
    final stat = File(path).statSync();
    if (stat.type != FileSystemEntityType.file || stat.size < 0) return null;
    parts.add((path: path, bytes: stat.size, modified: stat.modified.microsecondsSinceEpoch));
  }
  return _Entry(id, group, parts);
}

class _Inventory {
  final entries = <_Entry>[];
  core.FileCacheTally tally = (downloads: 0, streams: 0, removed: 0);
  int errors = 0;

  void add(_Entry entry) {
    final found = core.filesCacheObserve(tally: tally, stream: entry.group == DiskGroup.streams, parts: entry.parts);
    entry.modified = found.modified;
    tally = found.tally;
  }

  void adjust(DiskGroup group, {int delta = 0, int removed = 0}) {
    tally = core.filesCacheAdjust(tally: tally, stream: group == DiskGroup.streams, delta: delta, removed: removed);
  }

  DiskUsage get usage => DiskUsage(downloads: tally.downloads, streams: tally.streams, removed: tally.removed, errors: errors);
}

// Scanning and sorting can take time on a large profile. Pass only the path
// and flags to the worker, never the callbacks that retain the FilesStore.
Future<_Inventory> _inventory(String path, bool streamsOnly, bool sweep) => runAside(() {
  final root = Directory(path);
  final result = _Inventory();
  if (!_safeRoot(root)) return result;
  final names = root.listSync(followLinks: false).map((entity) {
    final segments = entity.uri.pathSegments;
    return segments.last.isEmpty ? segments[segments.length - 2] : segments.last;
  }).toList();
  for (final slot in core.filesCacheSlots(names, streamsOnly)) {
    final group = slot.stream ? DiskGroup.streams : DiskGroup.downloads;
    try {
      final entry = _inspect(root, slot.id, group);
      if (entry == null) continue;
      result.add(entry);
      if (sweep) result.entries.add(entry);
    } on IOException {
      result.errors++;
    }
  }
  return result;
});

/// With no cleanup options this only counts bytes. A manual clear affects
/// one group. Automatic maintenance removes orphans first, then the oldest
/// entries until both the age and combined size limits are satisfied.
Future<DiskUsage> sweepDiskCache(
  Directory root, {
  required bool Function(String id) busy,
  int? limitBytes,
  Duration? maxAge,
  DiskGroup? clear,
  DateTime? now,
  bool streamsOnly = false,
}) async {
  final streams = clear == null ? null : clear == DiskGroup.streams;
  final plan = core.filesCacheRoot(
    path: root.path, windows: PlatformInfo.isWindows, clear: streams, limit: limitBytes, age: maxAge?.inMicroseconds,
  );
  final path = plan.path;
  if (path.isEmpty) return DiskUsage(errors: plan.errors);
  root = Directory(path);
  final _Inventory inventory;
  try {
    inventory = await _inventory(path, streamsOnly, plan.sweep);
  } on IOException {
    return const DiskUsage(errors: 1);
  }
  if (!plan.sweep) return inventory.usage;

  final cutoff = core.filesCacheCutoff((now ?? DateTime.now()).microsecondsSinceEpoch, maxAge?.inMicroseconds);
  final entries = [for (final entry in inventory.entries) entry.snapshot(busy(entry.id))];
  final candidates = await core.filesCacheOrder(entries, streams);
  var batch = 0;
  for (final index in candidates) {
    final entry = inventory.entries[index];
    final group = entry.group;
    if (!core.filesCacheRemove(stream: entries[index].stream, parts: entries[index].parts, modified: entries[index].modified,
        clear: streams, cutoff: cutoff, limit: limitBytes, total: inventory.usage.total)) {
      break;
    }
    if (++batch % plan.batch == 0) await Future<void>.delayed(Duration.zero);
    // No await from here until this entry is complete. A transfer on this
    // isolate cannot start between the final check and deleting its files.
    if (busy(entry.id)) continue;
    try {
      if (!_safeRoot(root)) break;
    } on IOException {
      inventory.errors++;
      break;
    }
    try {
      final fresh = _inspect(root, entry.id, group);
      // A replacement or a resumed stream belongs to a later sweep.
      final check = core.filesCacheCheck(entry.parts, fresh?.parts);
      inventory.adjust(group, delta: check.delta);
      if (fresh == null || !check.unchanged) continue;
      for (final part in fresh.parts) {
        File(part.path).deleteSync();
        inventory.adjust(group, removed: part.bytes);
      }
      if (group == DiskGroup.downloads) Directory('$path/${entry.id}').deleteSync();
    } on IOException {
      inventory.errors++;
    }
  }
  return inventory.usage;
}
