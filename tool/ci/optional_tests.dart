// Tests which can appear green on an ordinary VM run even when native
// libraries, the model or the published helper downloads were never tried.
// See docs/development/testing.md for the macOS prerequisites.
import 'dart:convert';
import 'dart:io';

import 'live_e2e.dart' show readLog;

const optionalSuites = [
  'test/inbox/adapter_delivery_test.dart',
  'test/files/files_stream_ffmpeg_test.dart',
  'test/gm/gm_web_test.dart',
  'test/inbox/helper_release_test.dart',
  'test/inbox/inbox_telegram_test.dart',
  'test/ml_kem_native_test.dart',
  'test/net/p2p_node_ffi_test.dart',
  'test/plugins/performance_real_test.dart',
  'test/ai/qwen_real_test.dart',
];

const macSuites = [
  'test/ui/chat/chat_media_actions_test.dart',
  'test/ui/look/custom_theme_actions_test.dart',
  'test/drop/drop_interactions_test.dart',
  'test/files/file_platform_test.dart',
  'test/files/files_space_actions_test.dart',
  'test/files/files_space_share_in_test.dart',
  'test/desktop/desk_voice_test.dart',
  'test/desktop/desktop_services_test.dart',
  'test/ui/network/host_relay_screens_test.dart',
  'test/voice/recording_actions_test.dart',
  'test/ui/calls/recording_timeline_actions_test.dart',
  // Rewind playback executes on Mac. Linux covers the unsupported layout.
  'test/ui/tldr/tldr_visuals_test.dart',
  'test/tldr/perf_audit6_tldr2_test.dart',
  'test/inbox/inbox_telegram_test.dart',
  'test/inbox/td_shutdown_test.dart',
  'test/web/web_no_ffi_test.dart',
  'test/files/media_player_test.dart',
  'test/plugins/messaging_tool_actions_test.dart',
  'test/ui/chat/paste_images_test.dart',
  'test/ai/settings_summary_actions_test.dart',
];

List<String> checkOptional(List<String> lines, {required String root, List<String> expected = optionalSuites}) {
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
    for (final path in expected)
      if (!passed.contains(path)) 'Missing passing suite $path',
    for (final r in results)
      if (r.outcome != 'passed') '${r.outcome} ${r.file} ${r.name} ${r.error}',
  ];
}

const launchSuites = [
  'test/ui/shell/phone_launch_test.dart',
  'test/desktop/desktop_launch_test.dart',
  'test/ui/inbox/discord_profile_check_test.dart',
];

// Keep the ordinary Mac build as well as both opt-in launch paths in the
// combined coverage report. A failure or skip in either run fails this job.
Future<void> _runMac(String name, List<String> suites, {List<String> flags = const []}) async {
  final folder = Directory('build/qa/reports')..createSync(recursive: true);
  final log = File('${folder.path}/$name.jsonl');
  final proc = await Process.start(
    'flutter',
    ['test', '--no-pub', '--machine', '--coverage', ...flags, '--coverage-path=${folder.path}/$name.info', ...suites],
    environment: {'UPLINK_LIVE': '0'},
  );
  final errors = stderr.addStream(proc.stderr);
  await proc.stdout.pipe(log.openWrite());
  await errors;
  final lines = log.readAsLinesSync();
  final problems = checkOptional(lines, root: Directory.current.path, expected: suites);
  for (final problem in problems) {
    stderr.writeln(problem);
  }
  stdout.writeln('${readLog(lines, root: Directory.current.path).length} $name cases, ${problems.length} issues');
  if (await proc.exitCode != 0 || problems.isNotEmpty) exitCode = 1;
}

Future<void> main(List<String> args) async {
  if (args.length == 1 && args.first == '--mac-ci') {
    if (!Platform.isMacOS || !File('build/tdlib/mac/libtdjson.dylib').existsSync()) {
      throw StateError('Run tool/ci/prepare_tdlib_test.dart on macOS first.');
    }
    await _runMac('mac', macSuites);
    await _runMac('mac-launch', launchSuites, flags: const [
      '--dart-define=GHOST_FRAME_LOG=true',
      '--dart-define=UPLINK_REVIEW=true',
      // Only the build-time availability check uses this dummy ID. The
      // profile test supplies its own approval UI and platform channel.
      '--dart-define=UPLINK_DISCORD_CLIENT_ID=mock-profile',
    ]);
    return;
  }
  if (args.length != 1 || args.first != '--with-published-helpers') {
    throw ArgumentError('Usage: dart tool/ci/optional_tests.dart --mac-ci or --with-published-helpers');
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
    throw StateError('Requires macOS with the native fixtures in docs/development/testing.md. Missing ${missing.join(', ')}');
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
