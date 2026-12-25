import 'dart:io' show File;

import '../platform_info.dart';

/// A point-in-time snapshot of system memory availability.
class MemorySample {
  const MemorySample({required this.availableBytes, this.totalBytes});

  final int availableBytes;
  final int? totalBytes;

  double? get availableRatio {
    final total = totalBytes;
    if (total == null || total <= 0) return null;
    return availableBytes / total;
  }

  @override
  bool operator ==(Object other) =>
      other is MemorySample && other.availableBytes == availableBytes && other.totalBytes == totalBytes;

  @override
  int get hashCode => Object.hash(availableBytes, totalBytes);

  @override
  String toString() => 'MemorySample(availableBytes: $availableBytes, totalBytes: $totalBytes)';
}

/// Asynchronous source of system memory availability snapshots.
typedef MemorySampleReader = Future<MemorySample?> Function();

final _meminfoLine = RegExp(r'^([A-Za-z0-9_()]+):\s+(\d+)(?:\s+([A-Za-z]+))?\s*$');

/// Parses Linux `/proc/meminfo` text into a [MemorySample].
///
/// Prefers `MemAvailable` when present (Linux 3.14+), falling back to
/// `MemFree + Buffers + Cached` when `MemAvailable` is absent.
MemorySample? parseProcMeminfo(String text) {
  int? memAvailable;
  int? memTotal;
  int? memFree;
  var buffers = 0;
  var cached = 0;

  for (final rawLine in text.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final match = _meminfoLine.firstMatch(line);
    if (match == null) continue;
    final key = match.group(1)!;
    final value = int.tryParse(match.group(2)!);
    if (value == null || value < 0) continue;
    final bytes = _toBytes(value, match.group(3));
    if (bytes == null) continue;
    switch (key) {
      case 'MemAvailable':
        memAvailable = bytes;
      case 'MemTotal':
        memTotal = bytes;
      case 'MemFree':
        memFree = bytes;
      case 'Buffers':
        buffers = bytes;
      case 'Cached':
        cached = bytes;
    }
  }

  final available = memAvailable ?? (memFree != null ? memFree + buffers + cached : null);
  if (available == null) return null;
  return MemorySample(availableBytes: available, totalBytes: memTotal);
}

int? _toBytes(int value, String? unit) {
  switch (unit?.toLowerCase()) {
    case null:
    case 'kb':
    case 'kib':
      return value * 1024;
    case 'b':
      return value;
    case 'mb':
    case 'mib':
      return value * 1024 * 1024;
    default:
      return null;
  }
}

/// Reads available system memory from Linux `/proc/meminfo` asynchronously.
///
/// Safe to import in web builds: returns `null` immediately on non-Linux
/// platforms without touching `dart:io`.
Future<MemorySample?> readLinuxProcMeminfo({String path = '/proc/meminfo'}) async {
  if (!PlatformInfo.isLinux) return null;
  try {
    final text = await File(path).readAsString();
    return parseProcMeminfo(text);
  } catch (_) {
    return null;
  }
}
