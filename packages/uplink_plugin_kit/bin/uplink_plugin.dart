import 'dart:io';

import 'package:uplink_plugin_kit/format.dart';
import 'package:uplink_plugin_kit/manifest.dart';

const usage = '''Usage
  dart run bin/uplink_plugin.dart check INPUT [--submission]
  dart run bin/uplink_plugin.dart build INPUT OUTPUT.uplinkplugin [--submission]

Check a pack or write canonical bytes. Submission mode requires publisher metadata.
This command never signs a package or contacts the Marketplace.''';

void main(List<String> args) {
  final submission = args.contains('--submission');
  final positional = args.where((value) => value != '--submission').toList();
  if (positional.length == 1 && positional.single == '--help') {
    stdout.writeln(usage);
    return;
  }
  final build = positional.length == 3 && positional.first == 'build';
  if (!(build || (positional.length == 2 && positional.first == 'check')) ||
      (build && !positional.last.endsWith('.uplinkplugin'))) {
    stderr.writeln(usage);
    exitCode = 64;
    return;
  }

  try {
    final input = File(positional[1]);
    final handle = input.openSync();
    late final List<int> bytes;
    try {
      bytes = handle.readSync(PackLimits.packageBytes + 1);
    } finally {
      handle.closeSync();
    }
    final result = parsePack(bytes, appVersion: '0.0.0', submission: submission, checkMinApp: false);
    for (final issue in result.issues) {
      stderr.writeln('${issue.severity.name} ${issue.code} ${issue.path} ${issue.message}');
    }
    final pack = result.pack;
    if (pack == null) {
      exitCode = 1;
      return;
    }
    stdout.writeln('${pack.name} ${pack.version} (${pack.json['format']})');
    if (pack.effects case final plan?) {
      for (final permission in plan.permissions) {
        stdout.writeln('  ${permission.wire}');
      }
      for (final effect in plan.effects) {
        stdout.writeln('  composer.typed -> window.content ${effect.operation.name} ${effect.durationMs} ms');
      }
    }
    if (build) {
      final output = File(positional.last);
      if (output.existsSync() && FileSystemEntity.identicalSync(input.path, output.path)) {
        stderr.writeln('Choose an output file different from the source.');
        exitCode = 64;
        return;
      }
      output.writeAsBytesSync(result.canonical!, flush: true);
    }
    stdout.writeln('SHA-256 ${result.sha256}');
  } on FileSystemException catch (e) {
    stderr.writeln(e);
    exitCode = 1;
  }
}
