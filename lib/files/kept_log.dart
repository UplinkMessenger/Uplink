import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../inbox/kept_writer.dart';
import 'files_model.dart';

/// A Files space's log as this device keeps it between runs: `<room>.json`, all of it, and beside it, where that is
/// long, `<room>.tail`, a line for each write since: the entries that had come by then, and the relay's last word (a
/// chat space's history is kept so too: lib/voice/space_history_io.dart). All of it was written for each entry that
/// came: 6 MB for one more picture in a space of 300 (test/files/perf_audit6_files2_test.dart).
///
/// A line counts only with the whole that has its mark (`n`), and what follows a missing entry doesn't
/// ([FilesSpace._load]). So wherever a write is cut short, what is read is the log up to some entry with none missing
/// before it, and the relay hands over the rest (`?after=`), as it does to a build from before this, which reads the
/// whole alone. What such a build writes has no mark, and whatever tail there is counts for nothing from then on.
class KeptLog {
  // What the files hold once the lines under way are in them: null where that isn't known, or where the log is short, and
  // the next write is the whole. And the last whole given.
  _Files? _held, _coming;

  /// From how many characters on a log has a tail, and how long one gets at least before it goes into the whole: this,
  /// or half as long as the whole where that is more, so what is written in all stays within a few times what came.
  static const tailFrom = 64 << 10;

  static File _tailOf(String path) => File('${path.substring(0, path.length - '.json'.length)}.tail');

  /// What is kept in [file] and its tail, as the whole would say it; null where nothing is.
  Map? read(File file) {
    _held = null;
    // The tail first: it goes once the whole has it, so read after a whole that didn't yet, it could be gone already.
    final at = _tailOf(file.path);
    String? tail;
    try {
      tail = at.existsSync() ? utf8.decode(at.readAsBytesSync(), allowMalformed: true) : '';
    } catch (_) {
      // Gone at this very moment, or it can't be read: the whole says what it says alone, and is what is written next.
    }
    if (!file.existsSync()) return null;
    final text = file.readAsStringSync(), j = jsonDecode(text) as Map, mark = j['n'];
    if (mark is! int) return j;
    final log = [...j['log'] as List], came = <Map>[];
    var info = j['info'];
    for (final line in const LineSplitter().convert(tail ?? '')) {
      try {
        final m = jsonDecode(line) as Map;
        if (m['n'] != mark) continue;
        came.addAll((m['log'] as List).cast());
        info = m['info'];
      } catch (_) {
        // Cut short as it was written, or empty.
      }
    }
    // A line may stand before an earlier one, which was under way ([KeptWriter.flush]), and twice, where it had landed but
    // was taken for one that failed and written once more ([KeptWriter]): each entry counts once.
    came.sort((a, b) => (a['s'] as int).compareTo(b['s'] as int));
    final has = {for (final e in log) if (e is Map) e['s']};
    log.addAll([for (final e in came) if (has.add(e['s'])) e]);
    if (tail != null && text.length >= tailFrom) {
      _held = _Files(mark, (j['sa'] as num?)?.toInt())
        ..whole = text.length
        ..tail = tail.length
        ..count = log.length;
    }
    return {...j, 'log': log, 'info': info};
  }

  /// [log] is what was made of what was [read]. Where that is less, for something missing in it, the next write is the
  /// whole.
  void loaded(List<LoggedOp> log) => _held?.count == log.length ? _held!.last = log.lastOrNull : _held = null;

  /// What [put] is to write for the files to hold [log] and the rest as they stand: what came since the last write, or
  /// the whole.
  Map<String, Object?> next(List<LoggedOp> log, {required int seq, int? strict, Map<String, Object?>? info}) {
    final held = _held;
    // A log is only ever added to, or begun again: with the last entry written still in its place, all before it is.
    if (held != null &&
        held.strict == strict &&
        held.count > 0 &&
        held.count <= log.length &&
        identical(log[held.count - 1], held.last) &&
        held.tail <= math.max(tailFrom, held.whole ~/ 2)) {
      final came = [for (final e in log.skip(held.count)) e.toJson()];
      held
        ..count = log.length
        ..last = log.last;
      return {'n': held.mark, 'log': came, 'info': info};
    }
    _held = null;
    _coming = _Files(DateTime.now().microsecondsSinceEpoch, strict)
      ..count = log.length
      ..last = log.lastOrNull;
    return {'seq': seq, 'log': [for (final e in log) e.toJson()], 'sa': ?strict, 'info': ?info, 'n': _coming!.mark};
  }

  /// Whether [next] gave the whole.
  static bool _isWhole(Map data) => data.containsKey('seq');

  /// Writes what [next] gave for the file at [path]; how much, in characters. On another isolate (KeptWriter).
  static int put(String path, Object? data) {
    final m = data as Map, tail = _tailOf(path);
    if (_isWhole(m)) {
      final n = KeptWriter.putWhole(path, m);
      try {
        if (tail.existsSync()) tail.deleteSync();
      } catch (_) {
        // It says nothing of this whole, and goes with the next.
      }
      return n;
    }
    // Beside no whole it would say nothing: that is written again ([done]).
    if (!File(path).existsSync()) throw FileSystemException('Nothing to add to', path);
    // A line's end before it too: of a write cut short, that line alone is lost, not the one after.
    final line = '\n${jsonEncode(m)}\n';
    tail.writeAsStringSync(line, mode: FileMode.append);
    return line.length;
  }

  /// What [next] gave is written, [written] characters of it, or null where it couldn't be. True where that is to be made
  /// good with the whole: what comes after entries that are missing counts for nothing.
  bool done(Object? data, int? written) {
    final m = data as Map, whole = _isWhole(m), mark = m['n'];
    if (written != null && whole && mark == _coming?.mark) {
      _held = written < tailFrom ? null : (_coming!..whole = written);
      return false;
    }
    if (written != null && !whole && mark == _held?.mark) {
      _held!.tail += written;
      return false;
    }
    // It failed, or it isn't the last whole given, or a line to that one.
    _held = null;
    return !whole;
  }
}

/// What a log's files hold: the whole that has [mark], with the `sa` in it, and its tail.
class _Files {
  _Files(this.mark, this.strict);
  final int mark;
  final int? strict;

  /// How long each is, in characters.
  int whole = 0, tail = 0;

  /// How many entries there are in both, and the last of them.
  int count = 0;
  LoggedOp? last;
}
