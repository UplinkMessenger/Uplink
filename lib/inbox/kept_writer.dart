import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

import 'package:uplink_crypto/aside.dart';

/// Keeps something whole in a file without holding up the screen (docs/reports/performance-audit.md, finding 4): it is
/// handed to another isolate, which makes the JSON and writes the file. A run of changes is one write, [wait] after the
/// last (and no longer than [most] after the first, so a steady stream still reaches the file).
///
/// The file is written beside itself and moved into place, so it is whole or the one before. [flush] writes at once
/// on the calling thread, for the app going and for a test.
class KeptWriter {
  KeptWriter({required this.file, required this.snapshot, this.put = putWhole, this.done, this.wait, this.most});

  /// Where it is kept.
  final File Function() file;

  /// What is to be kept, as it stands when asked: maps, lists, strings, numbers, booleans and nulls only (JSON's, and
  /// what one isolate may hand another).
  final Object? Function() snapshot;

  /// Writes what [snapshot] gave, for the file at a path; how much that was, in characters. It goes to the other isolate
  /// with them, so it holds nothing.
  final int Function(String path, Object? data) put;

  /// Told how each write went: what [snapshot] gave for it, and how much was written, or null where it couldn't be.
  final void Function(Object? data, int? written)? done;

  /// How long after the last change it is written, and the longest a first change waits while more keep coming.
  final Duration? wait;
  final Duration? most;

  // The write to come, when the first change it holds was made, and the last write begun.
  Timer? _timer;
  DateTime? _since;
  Future<void> _last = Future<void>.value();

  /// Waited for by a write that has begun, its data taken, before it reaches the file: a test's alone, to hold one under
  /// way.
  static Future<void> Function()? holdForTest;

  /// Something changed: written soon.
  void save() {
    final now = DateTime.now();
    _since ??= now;
    _timer?.cancel();
    final delay = core.linkedWriteAfter(
      elapsed: now.difference(_since!).inMicroseconds, wait: wait?.inMicroseconds, most: most?.inMicroseconds,
    );
    _timer = Timer(Duration(microseconds: delay), _go);
  }

  /// The wait is over: what is to be kept is taken as it stands now, and written on another isolate.
  void _go() {
    _timer = null;
    _since = null;
    final path = file().path;
    final Object? data;
    try {
      // Held by a test, it has a copy of its own, as the other isolate does.
      data = holdForTest == null ? snapshot() : jsonDecode(jsonEncode(snapshot()));
    } catch (_) {
      return;
    }
    // One write after another: a later one never lands before an earlier.
    _last = _last.then((_) => _write(path, data)).then((n) {
      assert((written += n ?? 0) >= 0);
      done?.call(data, n);
    });
  }

  // A function of its own, so what is handed to the other isolate is the path and the data and nothing of this object.
  Future<int?> _write(String path, Object? data) async {
    var failures = 0;
    while (true) {
      final mode = core.linkedWriteMode(failures);
      try {
        switch (mode) {
          case .background:
            await holdForTest?.call();
            return await _elsewhere(put, path, data);
          case .inline:
            return put(path, data);
          case .stop:
            return null;
        }
      } catch (_) {
        failures++;
      }
    }
  }

  static Future<int> _elsewhere(int Function(String, Object?) put, String path, Object? data) => runAside(() => put(path, data));

  /// Writes [data] as JSON beside [path] and moves it into place; how long it is.
  static int putWhole(String path, Object? data) {
    File(path).parent.createSync(recursive: true);
    // A write at once can come while one is under way elsewhere: each has a file of its own.
    final beside = File(core.linkedWriteBeside(path, DateTime.now().microsecondsSinceEpoch))..createSync(exclusive: true);
    try {
      final sink = _FileSink(beside.openSync(mode: FileMode.write));
      try {
        JsonUtf8Encoder(null, null, 64 << 10).startChunkedConversion(sink).add(data);
      } finally {
        sink.file.closeSync();
      }
      beside.renameSync(path);
      return sink.length;
    } catch (_) {
      try {
        beside.deleteSync();
      } on FileSystemException {
        // What went wrong before it is what is told.
      }
      rethrow;
    }
  }

  /// How much has been written by every one of them, in characters, for a test that counts it; only where asserts run.
  static int written = 0;

  /// Whether a change waits to be written.
  bool get waiting => _timer?.isActive ?? false;

  /// Writes what waits now, here (the app going, a test's end). Nothing where nothing waits.
  void flush() {
    if (!waiting) return;
    _timer!.cancel();
    _timer = null;
    _since = null;
    try {
      final path = file().path, data = snapshot();
      int? n;
      try {
        n = put(path, data);
      } catch (_) {}
      assert((written += n ?? 0) >= 0);
      done?.call(data, n);
    } catch (_) {}
  }

  /// Once every write begun has ended (a test that reads the file after).
  Future<void> get settled => _last;

  /// Lets go of a change that waits, unwritten.
  void cancel() {
    _timer?.cancel();
    _timer = null;
    _since = null;
  }
}

/// Writes JSON as it is made, so all the messages are never held as one text too.
class _FileSink implements Sink<List<int>> {
  _FileSink(this.file);
  final RandomAccessFile file;

  /// How long it is as String.length counts, which is what KeptLog goes by.
  int length = 0;

  @override
  void add(List<int> data) {
    file.writeFromSync(data);
    length += core.linkedWriteUnits(data is Uint8List ? data : Uint8List.fromList(data));
  }

  @override
  void close() {}
}
