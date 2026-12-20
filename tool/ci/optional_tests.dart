// Tests which can appear green on an ordinary VM run even when native
// libraries, the model or the published helper downloads were never tried.
// See docs/TESTING.md for the macOS prerequisites.
import 'dart:convert';
import 'dart:io';

import 'live_e2e.dart' show readLog;

const optionalSuites = [
  'test/adapter_delivery_test.dart',
  'test/files_stream_ffmpeg_test.dart',
  'test/gm_web_test.dart',
  'test/helper_release_test.dart',
  'test/inbox_telegram_test.dart',
  'test/ml_kem_native_test.dart',
  'test/p2p_node_ffi_test.dart',
  'test/performance_real_test.dart',
  'test/qwen_real_test.dart',
];

List<String> checkOptional(List<String> lines, {required String root}) {
  final results = readLog(lines, root: root);
  final passed = {
    for (final result in results)
      if (result.outcome == 'passed') result.file,
  };
  final complete = lines.any((line) {
    if (!line.startsWith('{')) return false;
    try {
      final event = jsonDecode(line) as Map;
      return event['type'] == 'done' && event['success'] == true;
    } on FormatException {
      return false;
    }
  });
  return [
    if (!complete) 'The runner did not report a successful finish.',
    for (final path in optionalSuites)
      if (!passed.contains(path)) 'Missing passing suite $path',
    for (final r in results)
      if (r.outcome != 'passed') '${r.outcome} ${r.file} ${r.name} ${r.error}',
  ];
}

Future<void> main(List<String> args) async {
  if (args.length != 1 || args.first != '--with-published-helpers') {
    throw ArgumentError('Usage: dart tool/ci/optional_tests.dart --with-published-helpers');
  }
  final env = Platform.environment;
  final value = env['UPLINK_TEST_OLLAMA_PORT'];
  final port = value == null ? null : int.tryParse(value);
  if (value != null && (port == null || port < 1 || port > 65535)) {
    throw ArgumentError('UPLINK_TEST_OLLAMA_PORT must be a local TCP port.');
  }
  final bin = env['GHOST_GMSIDECAR_LIVE'] ?? File('build/gmsidecar/mac/gmsidecar').absolute.path;
  final missing = [
    for (final name in ['QWEN_GGUF', 'STREAM_FFMPEG'])
      if (!File(env[name] ?? '').existsSync()) name,
    for (final path in [
      bin,
      'build/tdlib/mac/libtdjson.dylib',
      'build/release-helpers/pins.json',
      'build/adapters/teams-sidecar',
      'build/adapters/googlechat-sidecar',
    ])
      if (!File(path).existsSync()) path,
  ];
  if (!Platform.isMacOS || missing.isNotEmpty) {
    throw StateError('Requires macOS with the native fixtures in docs/TESTING.md. Missing ${missing.join(', ')}');
  }
  final out = Directory(env['UPLINK_QA_OUT'] ?? 'build/qa')..createSync(recursive: true);
  final log = File('${out.path}/optional-native.jsonl');
  final proc = await Process.start(
    'flutter',
    [
      'test',
      '--machine',
      '--no-pub',
      '-j',
      '1',
      '--dart-define=CHECK_ADAPTER_BINARIES=true',
      if (port != null) '--dart-define=UPLINK_TEST_OLLAMA_PORT=$port',
      '--coverage',
      '--coverage-path=${out.path}/optional-native.info',
      ...optionalSuites,
    ],
    environment: {
      'UPLINK_LIVE': '0',
      'UPLINK_HELPERS_LIVE': '1',
      'GHOST_GMSIDECAR_LIVE': bin,
      'GHOST_MLKEM_BENCH': '1',
      'UPLINK_TEST_OLLAMA_27B': '1',
    },
  );
  final errors = stderr.addStream(proc.stderr);
  await proc.stdout.pipe(log.openWrite());
  await errors;
  final status = await proc.exitCode;
  final problems = checkOptional(log.readAsLinesSync(), root: Directory.current.path);
  for (final problem in problems) {
    stderr.writeln(problem);
  }
  stdout.writeln('Native and published helper test log at ${log.path}');
  if (status != 0 || problems.isNotEmpty) exitCode = 1;
}
