import 'dart:io' show File;

import 'package:uplink_core/uplink_core.dart' as core;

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

/// Parse the procfs file in the core like other platform readings.
MemorySample? parseProcMeminfo(String text) {
  final sample = core.memorySnapshot(text);
  return sample == null ? null : MemorySample(availableBytes: sample.available, totalBytes: sample.total);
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
