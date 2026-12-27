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

typedef _Part = ({String path, int bytes, DateTime modified});

/// A completed download is one file in a directory. A stream is a pair of
/// siblings, with the index deleted first so a partial failure is recoverable.
class _Entry {
  _Entry(this.id, this.group, this.parts);

  final String id;
  final DiskGroup group;
  final List<_Part> parts;

  int get bytes => parts.fold(0, (total, part) => total + part.bytes);
  int get modified => parts.isEmpty ? 0 :
      (parts.length == 2 && parts.last.modified.isAfter(parts.first.modified) ? parts.last.modified : parts.first.modified).microsecondsSinceEpoch;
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
  final paths = <String>[];
  if (group == DiskGroup.downloads) {
    if (_type(base) != FileSystemEntityType.directory) return null;
    final children = Directory(base).listSync(followLinks: false);
    if (children.length > 1) return null;
    if (children.isNotEmpty) paths.add(children.single.path);
  } else {
    for (final path in ['$base.chunks', '$base.stream']) {
      if (_type(path) != FileSystemEntityType.notFound) paths.add(path);
    }
    if (paths.isEmpty) return null;
  }
  final parts = <_Part>[];
  for (final path in paths) {
    if (_type(path) != FileSystemEntityType.file) return null;
    final stat = File(path).statSync();
    if (stat.type != FileSystemEntityType.file || stat.size < 0) return null;
    parts.add((path: path, bytes: stat.size, modified: stat.modified));
  }
  return _Entry(id, group, parts);
}

class _Inventory {
  final entries = <_Entry>[];
  int downloads = 0, streams = 0, removed = 0, errors = 0;

  void count(DiskGroup group, int bytes) {
    if (group == DiskGroup.downloads) {
      downloads += bytes;
    } else {
      streams += bytes;
    }
  }

  DiskUsage get usage => DiskUsage(downloads: downloads, streams: streams, removed: removed, errors: errors);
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
  for (final name in core.filesCacheNames(names, streamsOnly)) {
    final id = name.split('.').first;
    final group = id == name ? DiskGroup.downloads : DiskGroup.streams;
    try {
      final entry = _inspect(root, id, group);
      if (entry == null) continue;
      result.count(group, entry.bytes);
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
  if (root.path.isEmpty) return const DiskUsage();
  // A trailing separator can make lstat follow a directory link.
  final separators = PlatformInfo.isWindows ? RegExp(r'[/\\]+$') : RegExp(r'/+$');
  final path = root.path.replaceFirst(separators, '');
  if (path.isEmpty) return const DiskUsage(errors: 1);
  root = Directory(path);
  final sweep = clear != null || limitBytes != null || maxAge != null;
  final _Inventory inventory;
  try {
    inventory = await _inventory(path, streamsOnly, sweep);
  } on IOException {
    return const DiskUsage(errors: 1);
  }
  if (!sweep) return inventory.usage;

  final cutoff = maxAge == null ? null : (now ?? DateTime.now()).subtract(maxAge);
  final streams = clear == null ? null : clear == DiskGroup.streams;
  final entries = [for (final entry in inventory.entries) entry.snapshot(busy(entry.id))];
  final candidates = await core.filesCacheOrder(entries, streams);
  var batch = 0;
  for (final index in candidates) {
    final entry = inventory.entries[index];
    final group = entry.group;
    if (!core.filesCacheRemove(stream: entries[index].stream, parts: entries[index].parts, modified: entries[index].modified,
        clear: streams, cutoff: cutoff?.microsecondsSinceEpoch, limit: limitBytes, total: inventory.downloads + inventory.streams)) {
      break;
    }
    if (++batch % 16 == 0) await Future<void>.delayed(Duration.zero);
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
      inventory.count(group, (fresh?.bytes ?? 0) - entry.bytes);
      // A replacement or a resumed stream belongs to a later sweep.
      if (fresh == null || fresh.parts.length != entry.parts.length || fresh.parts.indexed.any((part) => part.$2 != entry.parts[part.$1])) {
        continue;
      }
      for (final part in fresh.parts) {
        File(part.path).deleteSync();
        inventory.count(group, -part.bytes);
        inventory.removed += part.bytes;
      }
      if (group == DiskGroup.downloads) Directory('$path/${entry.id}').deleteSync();
    } on IOException {
      inventory.errors++;
    }
  }
  return inventory.usage;
}
