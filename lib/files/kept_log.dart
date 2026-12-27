import 'dart:convert';
import 'dart:io';

import 'package:uplink_core/uplink_core.dart' as core;
import 'files_model.dart';

/// Reads and writes the two files of a space. The core joins the log and prepares the bytes to keep.
class KeptLog {
  static int get tailFrom => core.fileTailFrom();

  static File _tailOf(String path) => File(core.filesTailPath(path));

  static core.FileRead? read(File file, String room, String owner, FilesRules rules) {
    // A new whole takes the place of both files, so read the tail first.
    final at = _tailOf(file.path);
    String? tail;
    try {
      tail = at.existsSync() ? utf8.decode(at.readAsBytesSync(), allowMalformed: true) : '';
    } on FileSystemException {
      // The whole can still be read.
    }
    if (!file.existsSync()) return null;
    return core.filesLoad(whole: file.readAsStringSync(), tail: tail, room: room, owner: owner, id: rules.ownerId, roster: rules.encoded);
  }

  core.FileJournal? _journal;
  String? _whole;
  final _lines = StringBuffer();

  core.FileJournal _step(core.FileJournalEvent event, [core.FileBatch? batch]) =>
      _journal = core.filesJournal(previous: _journal, event: event, batch: batch);

  void add(core.FileWrite write) {
    final step = _step(core.FileJournalEvent.add, (mark: write.mark, whole: write.whole != null, tail: write.tail.isNotEmpty));
    if (step.reset) {
      _whole = write.whole;
      _lines.clear();
    }
    _lines.write(write.tail);
  }

  Map<String, Object?> take(String Function() held, String path) {
    final step = _step(core.FileJournalEvent.flush);
    final whole = step.rebuild ? core.filesRepair(held(), step.mark)! : _whole;
    // The writer isolate has no native bindings.
    final data = {'n': step.mark, 'whole': whole, 'tail': step.rebuild ? '' : _lines.toString(), 'beside': core.filesTailPath(path)};
    _whole = null;
    _lines.clear();
    return data;
  }

  /// Only the mark and shape of a completed write need to cross back.
  bool done(Object? data, int? written) {
    final write = data as Map;
    final event = written == null ? core.FileJournalEvent.failed : core.FileJournalEvent.saved;
    return _step(event, (mark: write['n'] as int, whole: write['whole'] != null, tail: (write['tail'] as String).isNotEmpty)).retry;
  }

  static int put(String path, Object? data) {
    final write = data as Map;
    final whole = write['whole'] as String?, lines = write['tail'] as String;
    final file = File(path), tail = File(write['beside'] as String);
    if (whole != null) {
      file.parent.createSync(recursive: true);
      final beside = File('$path.${DateTime.now().microsecondsSinceEpoch}.tmp')..createSync(exclusive: true);
      try {
        beside.writeAsStringSync(whole, flush: true);
        beside.renameSync(path);
      } finally {
        if (beside.existsSync()) beside.deleteSync();
      }
      try {
        if (tail.existsSync()) tail.deleteSync();
      } on FileSystemException {
        // Its mark belongs to the previous whole.
      }
    }
    if (lines.isNotEmpty) {
      if (!file.existsSync()) throw FileSystemException('Nothing to add to', path);
      tail.writeAsStringSync(lines, mode: FileMode.append, flush: true);
    }
    return (whole?.length ?? 0) + lines.length;
  }
}
