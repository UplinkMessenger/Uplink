import 'dart:convert';
import 'dart:io';

import 'package:uplink_core/uplink_core.dart' as core;
import 'files_model.dart';

/// Reads and writes the two files of a space. The core joins the log and prepares the bytes to keep.
class KeptLog {
  static int get tailFrom => core.fileTailFrom();

  static File _tailOf(String path) => File('${path.substring(0, path.length - '.json'.length)}.tail');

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

  int _mark = 0;
  String? _whole;
  final _lines = StringBuffer();
  bool _repair = false;

  void add(core.FileWrite write) {
    _mark = write.mark;
    if (write.whole != null) {
      _whole = write.whole;
      _lines.clear();
      _repair = false;
    }
    _lines.write(write.tail);
  }

  Map<String, Object?> take(String Function() held) {
    final whole = _repair ? core.filesRepair(held(), _mark)! : _whole;
    final data = {'n': _mark, 'whole': whole, 'tail': _repair ? '' : _lines.toString()};
    _whole = null;
    _lines.clear();
    _repair = false;
    return data;
  }

  /// A line cannot stand on its own. Recover with the full log after a failed append.
  bool done(Object? data, int? written) {
    final write = data as Map;
    if (written != null || write['n'] != _mark) return false;
    _repair = true;
    return write['whole'] == null || (write['tail'] as String).isNotEmpty;
  }

  static int put(String path, Object? data) {
    final write = data as Map;
    final whole = write['whole'] as String?, lines = write['tail'] as String;
    final file = File(path), tail = _tailOf(path);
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
