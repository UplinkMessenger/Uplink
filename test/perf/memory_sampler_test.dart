// Reading how much memory is free from Linux's /proc/meminfo (lib/perf/memory_sampler.dart), the reading that
// lib/perf/memory_policy.dart acts on.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/perf/memory_sampler.dart';
import 'package:ghost_messaging/platform_info.dart';

void main() {
  group('parseProcMeminfo', () {
    test('reads MemAvailable and MemTotal in kB', () {
      const text = '''
MemTotal:       16384000 kB
MemFree:         1024000 kB
MemAvailable:    3145728 kB
Buffers:          512000 kB
Cached:          2048000 kB
''';
      final sample = parseProcMeminfo(text);
      expect(sample, isNotNull);
      expect(sample!.availableBytes, 3145728 * 1024);
      expect(sample.totalBytes, 16384000 * 1024);
      expect(sample.availableRatio, closeTo(3145728 / 16384000, 1e-9));
    });

    test('falls back to MemFree + Buffers + Cached when MemAvailable is absent', () {
      const text = '''
MemTotal:        8000000 kB
MemFree:          400000 kB
Buffers:          100000 kB
Cached:           500000 kB
''';
      final sample = parseProcMeminfo(text);
      expect(sample, const MemorySample(availableBytes: 1000000 * 1024, totalBytes: 8000000 * 1024));
    });

    test('preserves zero MemAvailable instead of falling back to MemFree', () {
      const text = '''
MemTotal:        4000000 kB
MemFree:          200000 kB
MemAvailable:          0 kB
Buffers:           50000 kB
Cached:           100000 kB
''';
      final sample = parseProcMeminfo(text);
      expect(sample, const MemorySample(availableBytes: 0, totalBytes: 4000000 * 1024));
    });

    test('handles CRLF, extra units, and ignores malformed lines', () {
      const text = 'MemTotal: 2048 mB\r\n'
          'BogusLineWithoutColon\r\n'
          'MemAvailable: 524288 B\r\n'
          'WeirdUnit: 123 foo\r\n';
      final sample = parseProcMeminfo(text);
      expect(sample, const MemorySample(availableBytes: 524288, totalBytes: 2048 * 1024 * 1024));
    });

    test('returns null for empty or unparseable input', () {
      expect(parseProcMeminfo(''), isNull);
      expect(parseProcMeminfo('SwapTotal: 1024 kB\n'), isNull);
      expect(parseProcMeminfo('MemAvailable: -50 kB\n'), isNull);
    });

    test('availableRatio is null when totalBytes is absent or zero', () {
      expect(const MemorySample(availableBytes: 1024).availableRatio, isNull);
      expect(const MemorySample(availableBytes: 1024, totalBytes: 0).availableRatio, isNull);
    });
  });

  group('readLinuxProcMeminfo', () {
    test('reads a meminfo file asynchronously and returns null on missing file', () async {
      final dir = Directory.systemTemp.createTempSync('uplink-meminfo-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/meminfo')
        ..writeAsStringSync('MemTotal: 4096000 kB\nMemAvailable: 1048576 kB\n');

      final sample = await readLinuxProcMeminfo(path: file.path);
      if (PlatformInfo.isLinux) {
        expect(sample, const MemorySample(availableBytes: 1048576 * 1024, totalBytes: 4096000 * 1024));
      } else {
        expect(sample, isNull);
      }

      expect(await readLinuxProcMeminfo(path: '${dir.path}/does-not-exist'), isNull);
    });

    test('reads host /proc/meminfo on Linux', () async {
      final sample = await readLinuxProcMeminfo();
      expect(sample, isNotNull);
      expect(sample!.availableBytes, greaterThan(0));
      expect(sample.totalBytes, isNotNull);
      expect(sample.totalBytes!, greaterThanOrEqualTo(sample.availableBytes));
    }, skip: PlatformInfo.isLinux ? false : 'Linux /proc/meminfo only');
  });
}
