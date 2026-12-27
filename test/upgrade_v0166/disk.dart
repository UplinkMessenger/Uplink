// Opt-in only. tool/upgrade_v0166/full_disk.py provides the mount, a
// disposable copy and the handshake. Only this flutter_tester can be killed.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final class DiskCut extends IOOverrides {
  DiskCut(this.folder, this.point);

  final Directory folder;
  final String point;

  File get _signal => super.createFile('${folder.path}/reached');

  // The parent renames the request only after verifying ENOSPC on the image.
  void reached(String step) {
    if (point != step) return;
    final signal = _signal;
    signal.writeAsStringSync(step, flush: true);
    final limit = Stopwatch()..start();
    while (signal.existsSync() && limit.elapsed < const Duration(seconds: 45)) {
      sleep(const Duration(milliseconds: 20));
    }
    if (super.createFile('${folder.path}/full').readAsStringSync() != step) fail('Missing disk confirmation');
    if (point == 'full-header') return;
    Process.killPid(pid, ProcessSignal.sigkill);
    fail('Worker survived SIGKILL');
  }

  @override
  File createFile(String path) {
    final file = super.createFile(path);
    return path == '${folder.path}/maya/standalone.json.new' ? _Header(file, this) : file;
  }
}

// Intercept just the temporary file used by StandaloneFiles, keeping
// the actual flush and rename on the volume. Split one write to test a tear.
class _Header extends Fake implements File {
  _Header(this.file, this.cut);
  final File file;
  final DiskCut cut;

  @override
  Future<File> writeAsBytes(List<int> bytes, {FileMode mode = FileMode.write, bool flush = false}) async {
    cut.reached('before-header');
    cut.reached('full-header');
    if (cut.point == 'full-header') return file.writeAsBytes(bytes, mode: mode, flush: flush);
    final out = await file.open(mode: mode);
    try {
      cut.reached('header-created');
      final mid = bytes.length ~/ 2;
      await out.writeFrom(bytes, 0, mid);
      cut.reached('header-half');
      await out.writeFrom(bytes, mid);
      cut.reached('header-written');
      if (flush) await out.flush();
      cut.reached('header-flushed');
    } finally {
      await out.close();
    }
    return this;
  }

  @override
  Future<File> rename(String newPath) async {
    final saved = await file.rename(newPath);
    cut.reached('header-published');
    return saved;
  }
}
