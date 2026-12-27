import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:io';
import '../platform_info.dart';

/// Opens [url] in a private window of a browser on this computer: Firefox, Chrome, Edge, Brave or Vivaldi, the first
/// found, by its own switch. Safari has no such switch
/// (its private window is File › New Private Window), so on a Mac without the others nothing opens and false is said.
Future<bool> openPrivately(String url) async {
  try {
    final env = PlatformInfo.environment;
    final candidates = core.deskPrivateWindows(
      system: PlatformInfo.operatingSystem,
      url: url,
      home: env['HOME'],
      local: env['LOCALAPPDATA'],
      programs: env['ProgramFiles'],
      other: env['ProgramFiles(x86)'],
    );
    for (final candidate in candidates) {
      final command = candidate.command;
      if (candidate.bundles.isNotEmpty) {
        if (!candidate.bundles.any((path) => Directory(path).existsSync())) continue;
        final result = await Process.run(command.program, command.args);
        if (result.exitCode == 0) return true;
      } else if (File(command.program).existsSync()) {
        await Process.start(command.program, command.args, mode: ProcessStartMode.detached);
        return true;
      }
    }
  } catch (_) {}
  return false;
}
