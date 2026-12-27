/// Choosing files on Linux:
/// there is no panel of the app's own there, so the desktop's standard chooser is asked for, GNOME's zenity or KDE's
/// kdialog, whichever is installed. None installed: nothing is chosen, as when a panel is put away.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:io';
import '../platform_info.dart';

/// The paths chosen (at most [most]); [pictures] limits the chooser to pictures and videos.
Future<List<String>> linuxPick({
  int most = 50,
  bool pictures = false,
  Future<ProcessResult> Function(String, List<String>) run = Process.run,
}) async {
  final choices = core.deskPicker(most: most, pictures: pictures, home: PlatformInfo.environment['HOME']);
  for (final command in choices) {
    try {
      final result = await run(command.program, command.args);
      return core.deskSelection(result.exitCode, '${result.stdout}').where((path) => File(path).existsSync()).take(most).toList();
    } on ProcessException {
      // Not installed: the next.
      continue;
    }
  }
  return const [];
}
