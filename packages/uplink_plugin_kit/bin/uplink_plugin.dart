// The command line for plugin authors: start a plugin, check it, build it and move an old one to the new format.
// It uses the same checks as the app and the Marketplace.
import 'dart:convert';
import 'dart:io';

import 'package:uplink_plugin_kit/sdk.dart';

const usage = '''
dart run uplink_plugin_kit:uplink_plugin init ID FILE [--template=tool|sounds|music]
                                        check FILE [--submission]
                                        build FILE OUT [--submission]
                                        migrate FILE OUT
Add --app-version=X.Y.Z to check compatibility. Use --force to replace OUT.''';

void main(List<String> args) {
  try {
    run(args);
  } on FileSystemException catch (e) {
    stderr.writeln(e);
    exitCode = 1;
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    exitCode = 64;
  }
}

void run(List<String> args) {
  if (args.length == 1 && args.single == '--help') {
    stdout.writeln(usage);
    return;
  }
  final flags = args.where((a) => a.startsWith('--')).toSet();
  final words = args.where((a) => !a.startsWith('--')).toList();
  final submission = flags.remove('--submission');
  final force = flags.remove('--force');
  final version = flags.where((s) => s.startsWith('--app-version=')).firstOrNull;
  if (version != null) flags.remove(version);
  final app = version?.split('=').last ?? '';
  final command = words.firstOrNull;
  final template = flags.where((s) => s.startsWith('--template=')).firstOrNull;
  if (command == 'init' && template != null) flags.remove(template);
  if (flags.isNotEmpty ||
      (version != null && !packVersionPattern.hasMatch(app)) ||
      !const {'init', 'migrate', 'build', 'check'}.contains(command) ||
      words.length != (command == 'check' ? 2 : 3)) {
    throw const FormatException(usage);
  }
  PackParse result;
  if (command == 'init') {
    final make = switch (template) {
      null || '--template=tool' => starterTool,
      '--template=sounds' => starterBoard,
      '--template=music' => starterMusic,
      _ => throw const FormatException(usage),
    };
    result = parsePackJson(make(words[1]), appVersion: app, submission: submission);
  } else {
    final file = File(words[1]);
    final handle = file.openSync();
    late final List<int> input;
    try {
      input = handle.readSync(PackLimits.packageBytes + 1);
    } finally {
      handle.closeSync();
    }
    result = parsePack(input, appVersion: app, submission: submission);
    if (command == 'migrate' && result.ok) {
      result = parsePackJson(migratePack(result.pack!), appVersion: app, submission: submission);
    }
  }
  for (final issue in result.issues) {
    stderr.writeln('${issue.severity.name} ${issue.code} ${issue.path} ${issue.message}');
  }
  if (!result.ok) {
    exitCode = 1;
    return;
  }
  if (command != 'check') {
    final target = File(words.last);
    if (command == 'build' && !target.path.endsWith('.uplinkplugin')) {
      throw const FormatException('Build output must end in .uplinkplugin.');
    }
    if (command != 'init' && target.existsSync() && FileSystemEntity.identicalSync(words[1], target.path)) {
      throw const FormatException('Choose an output file different from the source.');
    }
    if (!force && target.existsSync()) throw const FormatException('Output already exists. Choose another path or use --force.');
    final bytes = command == 'build'
        ? result.canonical!
        : utf8.encode('${const JsonEncoder.withIndent('  ').convert(result.pack!.json)}\n');
    if (bytes.length > PackLimits.packageBytes) throw const FormatException('Formatted output exceeds 256 KiB.');
    target.writeAsBytesSync(bytes);
  }
  if (result.pack!.effects case final plan?) {
    for (final permission in plan.permissions) {
      stdout.writeln('  ${permission.wire}');
    }
    for (final effect in plan.effects) {
      stdout.writeln('  composer.typed -> window.content ${effect.operation.name} ${effect.durationMs} ms');
    }
  }
  stdout.writeln('${result.pack!.id} ${result.pack!.version} · ${result.canonical!.length} bytes · SHA-256 ${result.sha256}');
}
