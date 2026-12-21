// Use the same inventory as Chrome and the release report. Never run a live
// suite or pass browser-only files to the VM, which silently omits them.
import 'dart:io';

import '../test_status.dart' show unitPaths;
import 'browser_tests.dart' show browserOnly;

List<String> selectShard(List<String> files, int index, int count) {
  if (index < 0 || index >= count || count > files.length) {
    throw ArgumentError('Invalid shard $index/$count for ${files.length} files');
  }
  return [for (var i = index; i < files.length; i += count) files[i]];
}

Future<void> main(List<String> args) async {
  if (args.length != 2) throw ArgumentError('Expected zero-based shard and shard count');
  final index = int.parse(args.first), count = int.parse(args.last);
  final files = unitPaths(Directory.current.path).where((f) => !browserOnly(f)).toList();
  final shard = selectShard(files, index, count);
  final reports = Directory('build/qa/reports')..createSync(recursive: true);
  File('${reports.path}/vm$index.txt').writeAsStringSync('${shard.join('\n')}\n');
  stdout.writeln('Running ${shard.length} of ${files.length} offline VM files, shard $index/$count');
  final test = await Process.start(
    'flutter',
    [
      'test', '--no-pub', '--coverage', '--coverage-path=${reports.path}/vm$index.info',
      '--dart-define=CHECK_ADAPTER_BINARIES=true', ...shard,
    ],
    environment: {'UPLINK_LIVE': '0'},
    mode: ProcessStartMode.inheritStdio,
  );
  exitCode = await test.exitCode;
}
