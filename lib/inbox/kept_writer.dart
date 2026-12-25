import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:uplink_crypto/aside.dart';
import '../compute/native_compute.dart' show nativeEncodedUnits, useNativeCompute;

/// How many characters of what a network keeps have been made back into maps by this isolate ([readKept]), counted in a
/// test (test/inbox/perf_audit6_inbox4_test.dart).
int debugKeptRead = 0;

/// What a network keeps in [file], read here and now; null where there is none.
Map? readKept(File file) {
  if (!file.existsSync()) return null;
  final text = file.readAsStringSync();
  assert(() {
    debugKeptRead += text.length;
    return true;
  }());
  return jsonDecode(text) as Map;
}

/// What a network keeps, read on another isolate while its helper is found: making megabytes of it back into maps is a
/// pause of tens of milliseconds, and the networks start just as the app appears. A network begins this as it starts,
/// waits for [done] before its helper is started, and fills itself from [take] where it would read the file.
class KeptAhead {
  KeptAhead._(this._file, this._was) {
    done = _elsewhere(_file.path).then((all) => _all = all, onError: (_) => null);
  }

  /// Files smaller than this are read in place ([readKept]): that is quicker than having another isolate.
  static const least = 64 * 1024;

  /// Begins to read [file]; null where it is small or not there, for it to be read in place.
  static KeptAhead? begin(File file) {
    try {
      final now = file.statSync();
      return now.size < least ? null : KeptAhead._(file, now);
    } catch (_) {
      // A browser has no files.
      return null;
    }
  }

  final File _file;
  final FileStat _was;
  Map? _all;

  /// Once it has been read, or could not be. Never an error.
  late final Future<void> done;

  /// What was read, where the file is still as it was then: a sign-out meanwhile has emptied it, and nothing of before
  /// may come back. Null where it is not, or could not be read, for it to be read in place.
  Map? take() {
    final now = _file.statSync();
    return now.size == _was.size && now.modified == _was.modified ? _all : null;
  }

  // A function of its own, so what is handed to the other isolate is the path alone.
  static Future<Map?> _elsewhere(String path) => runAside(() => readKept(File(path)));
}

/// Keeps a network's chats in its file without holding up the screen (docs/reports/performance-audit.md, finding 4).
///
/// Signal, WhatsApp and Matrix each keep every chat and every message in one file, and each used to write the whole
/// of it, as JSON, on the thread that draws, 400 ms after every message, receipt, reaction or name: a pause that
/// grew with the history, several times a second while chatting. Here what is to be kept is handed to another
/// isolate, which makes the JSON and writes the file; a run of changes is one write, [wait] after the last (and no
/// longer than [most] after the first, so a steady stream still reaches the file).
///
/// The file is written beside itself and moved into place, so it is whole or the one before. [flush] writes at once
/// on the calling thread, for the app going and for a test.
class KeptWriter {
  KeptWriter({required this.file, required this.snapshot, this.put = putWhole, this.done, this.wait = const Duration(seconds: 2), this.most = const Duration(seconds: 10)});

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
  final Duration wait;
  final Duration most;

  // The write to come, when the first change it holds was made, and the last write begun.
  Timer? _timer;
  DateTime? _since;
  Future<void> _last = Future<void>.value();

  /// Waited for by a write that has begun, its data taken, before it reaches the file: a test's alone, to hold one under
  /// way (the shared helper's writes too, account_helper.dart).
  static Future<void> Function()? holdForTest;

  /// How often a network has asked for what it keeps to be written (the shared helper's `_save` too), counted in a test
  /// (test/inbox/perf_audit6_inbox4_test.dart).
  static int debugSaves = 0;

  /// Something changed: written soon.
  void save() {
    assert(() {
      debugSaves++;
      return true;
    }());
    final now = DateTime.now();
    _since ??= now;
    _timer?.cancel();
    final left = most - now.difference(_since!);
    _timer = Timer(left < wait ? (left.isNegative ? Duration.zero : left) : wait, _go);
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
    _last = _last.then((_) => holdForTest?.call()).then<int?>((_) => _elsewhere(put, path, data)).catchError((_) {
      // The other isolate could not be had (or the data not handed over): written here, as it always was.
      try {
        return put(path, data);
      } catch (_) {
        return null;
      }
    }).then((n) {
      assert((written += n ?? 0) >= 0);
      done?.call(data, n);
    });
  }

  // A function of its own, so what is handed to the other isolate is the path and the data and nothing of this object.
  static Future<int> _elsewhere(int Function(String, Object?) put, String path, Object? data) => runAside(() => put(path, data));

  /// Writes [data] as JSON beside [path] and moves it into place; how long it is.
  static int putWhole(String path, Object? data) {
    final at = File(path);
    at.parent.createSync(recursive: true);
    if (useNativeCompute) return _SnapshotSink.write(path, data);
    final tmp = File('$path.tmp'), text = jsonEncode(data);
    tmp.writeAsStringSync(text);
    tmp.renameSync(path);
    return text.length;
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

/// Write JSON in bounded UTF-8 chunks, without a second full copy of all the
/// messages as one Dart String. KeptLog's thresholds still use String.length.
class _SnapshotSink implements Sink<List<int>> {
  _SnapshotSink(this.out);
  final RandomAccessFile out;
  int units = 0;

  static int write(String path, Object? data) {
    // A synchronous flush can overlap a worker. Give each encoder its own file.
    final temp = File('$path.${DateTime.now().microsecondsSinceEpoch}.tmp')..createSync(exclusive: true);
    try {
      final sink = _SnapshotSink(temp.openSync(mode: FileMode.write));
      try {
        JsonUtf8Encoder(null, null, 64 << 10).startChunkedConversion(sink).add(data);
      } finally {
        sink.out.closeSync();
      }
      temp.renameSync(path);
      return sink.units;
    } catch (_) {
      try {
        temp.deleteSync();
      } on FileSystemException {
        // Preserve the original encoding or I/O error.
      }
      rethrow;
    }
  }

  @override
  void add(List<int> data) {
    out.writeFromSync(data);
    final counted = data is Uint8List ? nativeEncodedUnits(data) : null;
    if (counted != null) {
      units += counted;
    } else {
      for (final b in data) {
        if (b < 0x80 || b >= 0xc0) units++;
        if (b >= 0xf0) units++;
      }
    }
  }

  @override
  void close() {}
}
