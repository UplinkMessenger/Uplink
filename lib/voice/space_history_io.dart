import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import 'package:uplink_crypto/aside.dart';
import '../net/kept_files.dart' show keptDir;

/// Where there are files (space_history.dart): a file for each space, `<room>.json`, in the folder [ready] finds. Read
/// when a space is first asked for, as its messages were from the choices; written a moment after it changes (the
/// newest only, where it changes again meanwhile), whole, to a file beside it and then moved over it, so a write cut
/// short leaves the one before.
///
/// **The tail.** What changes a few of a space's messages (one more has come, one's own has been signed) has those
/// alone written, at the end of `<room>.tail` beside the file ([writeChanges]): with all of it written for each, one
/// line in a full space was 1.7 MB, and every picture's thumbnail in it encoded again
/// (test/voice/perf_audit6_history_test.dart). The two are read as one ([_laid]). The tail goes into the file, and is gone,
/// once it is long, at once where words are taken back (they are to leave the disk), before the relay is told how far
/// this device has read ([checkpoint]) and as the app is put away ([putAway]). So a build from before this, which reads
/// the file alone, lacks only what the relay hands it again.
class SpaceHistory {
  SpaceHistory._();
  static final instance = SpaceHistory._();

  Directory? _dir;
  bool _ready = false;
  // ignore: unused_field
  AppLifecycleListener? _life;

  /// Whether a space's messages go to files here: once [ready] has found the folder.
  bool get on => _dir != null;

  /// Finds the folder, once, before any space is read: started with the app (lib/main.dart, lib/desktop/main.dart,
  /// lib/app/bubble.dart). Where none can be named, the choices go on holding them.
  Future<void> ready() async {
    if (_ready) return;
    _ready = true;
    try {
      final d = await keptDir('spaces');
      if (d == null) return;
      d.createSync(recursive: true);
      _dir = d;
      _life = AppLifecycleListener(onHide: () => unawaited(putAway()), onPause: () => unawaited(putAway()), onDetach: () => unawaited(putAway()));
    } catch (_) {
      _dir = null;
    }
  }

  /// A test's folder, or none.
  @visibleForTesting
  set dirForTest(Directory? d) {
    _dir = d;
    _ready = true;
    _waiting.clear();
    _going.clear();
    _failed.clear();
    _tails.clear();
    _ahead = null;
  }

  static final _name = RegExp(r'^[0-9a-f]{1,128}$');

  File? _file(String room) {
    final d = _dir;
    if (d == null || !_name.hasMatch(room)) return null;
    return File('${d.path}/$room.json');
  }

  static File _tailOf(File base) => File('${base.path.substring(0, base.path.length - 5)}.tail');

  /// What is waiting to be written, by space: all that changed since the last write.
  final Map<String, _Due> _waiting = {};

  /// What is being written now, by space: read from here until it is on the disk.
  final Map<String, _Due> _going = {};
  Timer? _timer;
  Future<void> _writing = Future.value();

  /// The spaces whose tail this app has added to and not put into the file yet, or couldn't delete then: [putAway]'s to
  /// do. Only its own: a conversation's bubble has an engine beside the app's (lib/app/bubble.dart), and would write under
  /// it.
  final _tails = <String>{};

  /// How long after a change it is written: one write for a burst of messages.
  static const settle = Duration(milliseconds: 600);

  /// The most messages added to a tail in one go: with more changed (a space's month handed over), all is written.
  static const lotMost = 200;

  /// How long a tail gets before it goes into the file: this, or an eighth of the file where that is more, so what is
  /// written of a space in all stays within a few times what was said in it, however much it holds.
  static const tailMost = 64 << 10;

  /// From how many messages, or bytes of them, a space is made into JSON aside, as a direct chat's history is
  /// (lib/standalone/chats.dart): handing a full space's over takes about a millisecond, making it here eighty.
  static const asideRows = 1000, asideBytes = 300 << 10;

  /// [room]'s messages as kept, each as its JSON reads, or null where none are in a file yet. What waits to be written
  /// is the newest.
  List<Object?>? rows(String room) {
    for (final due in [_waiting[room], _going[room]]) {
      try {
        if (due != null) return jsonDecode(due.all) as List;
      } catch (_) {
        // Still to be written ([flush]); what there was before it is read.
      }
    }
    final f = _file(room);
    if (f == null) return null;
    try {
      final (base, tail) = _both(f);
      return base == null ? null : _laid(base, tail);
    } catch (_) {
      // Its tail can't be read: the file alone, as a build from before has it, and the relay hands over again what the
      // tail says. Nothing at all would be written over the file with the next whole write.
      try {
        return jsonDecode(f.readAsStringSync()) as List;
      } catch (_) {
        return null;
      }
    }
  }

  /// What [readAhead] made of the spaces' files, by space; null for one that has had something to be written since. None
  /// before it was asked for, nor after [dropAhead].
  Map<String, _Ahead?>? _ahead;

  /// The files [readAhead] reads: none left as it is for longer than a space's month (no file is ever deleted, so those
  /// of spaces left long ago are here too), and no more than this in all, the newest first.
  static const aheadFor = Duration(days: 40), aheadMost = 8 << 20;

  /// Has the spaces' messages read, and made with [decode], aside, before they are asked for ([ahead]): the relay
  /// coming up joins every space in one turn, and each was read and made in it, where the app draws
  /// (test/voice/perf_audit6_start2_test.dart). Nothing waits for this: a space asked for before it is done, and any it
  /// couldn't read, is read as ever ([rows]). [decode] goes to the other isolate: a function of what it is given alone.
  Future<void> readAhead<M>(List<M> Function(List<Object?> rows) decode) async {
    final dir = _dir;
    if (dir == null || _ahead != null) return;
    final into = _ahead = {};
    try {
      final found = await _readAside(dir.path, decode);
      // Not where it was let go of meanwhile; and a space that had something to be written meanwhile stays null.
      if (identical(_ahead, into)) found.forEach((room, made) => into.putIfAbsent(room, () => made));
    } catch (_) {}
  }

  /// [room]'s messages as [readAhead] made them, while they are what [rows] would read: null where anything of the
  /// space waits to be written, or its file or its tail is another than was read. The same list however often it is
  /// asked for.
  List<M>? ahead<M>(String room) {
    final made = _ahead?[room], f = _file(room);
    if (made == null || f == null || _waiting.containsKey(room) || _going.containsKey(room) || made.mark != _markOf(f)) return null;
    final messages = made.messages;
    return messages is List<M> ? messages : null;
  }

  /// Lets go of what [readAhead] made, or is still making: the spaces have been joined.
  void dropAhead() => _ahead = null;

  /// [rows] as JSON.
  @visibleForTesting
  String? read(String room) {
    final kept = rows(room);
    return kept == null ? null : jsonEncode(kept);
  }

  /// Keeps [json] as [room]'s messages, a moment from now.
  void write(String room, String json) => _keep(room, _Due(() => json));

  /// Keeps what [make] gives as [room]'s messages, a moment from now, and makes it only then: a space's whole
  /// history was turned into JSON again at every message that came, to be thrown away at the next
  /// (docs/reports/performance-audit-2.md, finding 2). [rows] is how many they are: many are made aside ([asideRows]), so
  /// [make] holds nothing but the messages.
  void writeLater(String room, String Function() make, {int rows = 0}) => _keep(room, _Due(make, rows: rows));

  /// As [writeLater], where only the messages in [changes] are other than they were: by id, what makes the JSON of
  /// each, or null for one no longer held. Those alone are written, unless [now]: words were taken back.
  void writeChanges(String room, Map<String, Object Function()?> changes, String Function() make, {int rows = 0, bool now = false}) =>
      _keep(room, _Due(make, rows: rows, changes: changes, now: now));

  void _keep(String room, _Due due) {
    if (_file(room) == null) return;
    _ahead?[room] = null;
    final had = _waiting[room];
    had == null ? _waiting[room] = due : had.add(due);
    _timer ??= Timer(settle, () {
      _timer = null;
      unawaited(flush());
    });
  }

  final _failed = <String>{};

  /// How many files were written whole, and the bytes given to the disk in all, for a test that counts them.
  @visibleForTesting
  static int wholeWrites = 0, bytesWritten = 0;

  /// How many times a space's file was read on this isolate, for a test that counts them.
  @visibleForTesting
  static int reads = 0;

  static bool _counted(int bytes, {bool whole = false}) {
    if (whole) wholeWrites++;
    bytesWritten += bytes;
    return true;
  }

  /// Done once all of [room] is on the disk, in the file every build reads: the relay may then be told how far this
  /// device has read. Throws where it couldn't be written, or more came meanwhile.
  Future<void> checkpoint(String room) async {
    // Whole, rather than added to the tail and then the tail to the file.
    _waiting[room]?.now = true;
    await flush();
    if (_failed.contains(room) || _waiting.containsKey(room)) {
      throw StateError('History write pending');
    }
    if (_file(room) case final f?) await _turn(() => _fold(room, f));
  }

  /// Writes what waits now, not a moment later that may not come, and puts what tails there are into their files: as
  /// the app is put away or closed.
  Future<void> putAway() async {
    await _flush(aside: false);
    for (final room in _tails.toList()) {
      try {
        if (_file(room) case final f?) await _turn(() => _fold(room, f));
      } catch (_) {
        // Read with its file as it is, and tried again the next time.
      }
    }
  }

  Future<void> flush() => _flush(aside: true);

  Future<void> _flush({required bool aside}) {
    _timer?.cancel();
    _timer = null;
    return _turn(() async {
      for (final room in _waiting.keys.toList()) {
        final due = _waiting.remove(room), f = _file(room);
        if (due == null || f == null) continue;
        _going[room] = due;
        try {
          await _write(room, f, due, aside: aside);
          _failed.remove(room);
        } catch (_) {
          // The disk full or gone: what was there before stays, and the relay still keeps the month. A failed encoding
          // is pending just like a failed rename: this waits, under what came meanwhile, for the next write, which is
          // of all of it, and no replay cursor passes it.
          _failed.add(room);
          due.now = true;
          final newer = _waiting[room];
          if (newer != null) due.add(newer);
          _waiting[room] = due;
        }
        _going.remove(room);
      }
    });
  }

  /// [work] once what was begun before it is done: one at a time, so that no two write one file.
  Future<void> _turn(Future<void> Function() work) {
    final done = _writing.then((_) => work());
    _writing = done.catchError((Object _) {});
    return done;
  }

  /// Writes [due]: its changes at the end of the tail where they are few, there is a file they go with and the tail
  /// isn't long, else all of it. Where that is because words were taken back and there is a tail, it is said there
  /// too, first: stopped before the tail is deleted, those words are not in the space again.
  Future<void> _write(String room, File f, _Due due, {required bool aside}) async {
    final changes = due.changes, tail = _tailOf(f), base = await _lengthOf(f), added = await _lengthOf(tail);
    if (changes != null && changes.length <= lotMost && base > 0 && (due.now ? added > 0 : added < math.max(tailMost, base ~/ 8))) {
      try {
        final lot = utf8.encode(_lot(base, changes));
        await tail.writeAsBytes(lot, mode: FileMode.append, flush: true);
        _tails.add(room);
        assert(_counted(lot.length));
        if (!due.now) return;
      } catch (_) {
        if (!due.now) rethrow;
      }
    }
    int? bytes;
    if (aside && !due.made && (due.rows >= asideRows || base >= asideBytes)) {
      try {
        bytes = await _wholeAside(f, due.make);
      } on FileSystemException {
        rethrow;
      } catch (_) {
        // Something in it that can't be handed over: made here, as it always was.
      }
    }
    bytes ??= await _whole(f, due.all);
    tail.existsSync() ? _tails.add(room) : _tails.remove(room);
    assert(_counted(bytes, whole: true));
  }

  /// Puts [f]'s tail, where it has one, into it.
  Future<void> _fold(String room, File f) async {
    final tail = _tailOf(f), added = await _lengthOf(tail);
    if (added > 0) {
      final bytes = await (await _lengthOf(f) + added < asideBytes ? _folded(f) : _foldedAside(f));
      assert(bytes == 0 || _counted(bytes, whole: true));
    }
    tail.existsSync() ? _tails.add(room) : _tails.remove(room);
  }

  /// How long [f] is: nothing where it isn't there.
  static Future<int> _lengthOf(File f) => f.length().catchError((Object _) => 0);

  // --- what may be done aside: static, so that nothing of the app's goes with it

  static Future<int> _wholeAside(File f, String Function() make) => runAside(() => _whole(f, make()));

  static Future<int> _foldedAside(File f) => runAside(() => _folded(f));

  static Future<Map<String, _Ahead>> _readAside<M>(String dir, List<M> Function(List<Object?> rows) decode) => runAside(() => _aheadOf(dir, decode));

  /// What of [dir] is read ahead ([aheadFor], [aheadMost]), each space's messages as [decode] makes them. A file that
  /// can't be made out is left to [rows], and what that comes to.
  static Map<String, _Ahead> _aheadOf<M>(String dir, List<M> Function(List<Object?> rows) decode) {
    final since = DateTime.now().subtract(aheadFor);
    final files = <({File file, String room, _Mark mark, DateTime at})>[];
    for (final file in Directory(dir).listSync().whereType<File>()) {
      final name = file.uri.pathSegments.last;
      if (!name.endsWith('.json')) continue;
      final room = name.substring(0, name.length - 5);
      if (!_name.hasMatch(room)) continue;
      // Taken before it is read: one that changes meanwhile is another than this says.
      final mark = _markOf(file), at = mark.tailWritten.isAfter(mark.written) ? mark.tailWritten : mark.written;
      if (at.isAfter(since)) files.add((file: file, room: room, mark: mark, at: at));
    }
    files.sort((a, b) => b.at.compareTo(a.at));
    final out = <String, _Ahead>{};
    var left = aheadMost;
    for (final (:file, :room, :mark, at: _) in files) {
      final bytes = mark.size + math.max<int>(0, mark.tailSize);
      if (bytes > left) continue;
      left -= bytes;
      try {
        final (base, tail) = _both(file);
        if (base != null) out[room] = _Ahead(mark, decode(_laid(base, tail)));
      } catch (_) {}
    }
    return out;
  }

  static _Mark _markOf(File f) {
    final base = f.statSync(), tail = _tailOf(f).statSync();
    return (size: base.size, written: base.modified, changed: base.changed, tailSize: tail.size, tailWritten: tail.modified, tailChanged: tail.changed);
  }

  /// Has [json] for all of [f], and its tail, which is in it, gone. The bytes written.
  ///
  /// A tail that can't be deleted stays, and knows the file it was added to by how long that is ([_lot]), so [f] is
  /// never made as long as that again, nor, where the tail can't be read either, as long as it is or shorter: blanks go
  /// after it, which whoever reads JSON passes over. A message come and taken back left the file as it had been before
  /// both, and that tail had it in the space again.
  static Future<int> _whole(File f, String json) async {
    final tmp = File('${f.path}.new'), tail = _tailOf(f), had = _linesOf(tail), least = had == null ? await _lengthOf(f) + 1 : 0;
    var bytes = utf8.encode(json);
    while (bytes.length < least || had != null && had.contains(_on(bytes.length))) {
      bytes = utf8.encode(json += ' ' * math.max(1, least - bytes.length));
    }
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(f.path);
    try {
      if (tail.existsSync()) await tail.delete();
    } catch (_) {
      // It says nothing of this file any more ([_lot]), and goes with the next.
    }
    return bytes.length;
  }

  /// All that is in [tail], nothing where there is none; null for one that can't be read.
  static String? _linesOf(File tail) {
    try {
      return tail.existsSync() ? utf8.decode(tail.readAsBytesSync(), allowMalformed: true) : '';
    } catch (_) {
      return null;
    }
  }

  /// Has [f]'s tail in it. The bytes written: none where the system has cleared [f] away, and what is left of its
  /// tail counts for nothing ([rows]).
  static Future<int> _folded(File f) async {
    final (base, tail) = _both(f);
    return base == null || tail == null ? 0 : _whole(f, jsonEncode(_laid(base, tail, mend: true)));
  }

  /// [f] and its tail as they are on the disk; null for one that isn't there. The tail first: it goes once the file
  /// has it, so read after a file that didn't yet, it could be gone already.
  static (Uint8List?, Uint8List?) _both(File f) {
    assert(++reads > 0);
    Uint8List? bytes(File f) {
      try {
        return f.readAsBytesSync();
      } on PathNotFoundException {
        return null;
      }
    }

    final tail = bytes(_tailOf(f));
    return (bytes(f), tail);
  }

  /// [changes] as they are added to the tail of a file [base] bytes long: a line saying so, a line of JSON for each
  /// message new or other than it was, and one of the ids no longer held. It begins with a line's end, so that of a
  /// write cut short only the last line is lost, never the first of the next. What was added to a file of another
  /// length, and all before it, says nothing of this one: it has been written whole since, with that in it (stopped
  /// before the tail was deleted), or by a build from before, that knows no tail and may have had words taken back.
  static String _lot(int base, Map<String, Object Function()?> changes) {
    final out = StringBuffer('\n${_on(base)}\n'), gone = <String>[];
    for (final e in changes.entries) {
      final make = e.value;
      make == null ? gone.add(e.key) : out.writeln(jsonEncode(make()));
    }
    if (gone.isNotEmpty) out.writeln(jsonEncode({'gone': gone}));
    return '$out';
  }

  /// The line that says what follows was added to a file [base] bytes long.
  static String _on(int base) => jsonEncode({'on': base});

  /// The messages in [base], a space's file, with its [tail]'s lots ([_lot]) laid over them: the last word about each,
  /// oldest first as a space has them (HangoutRoom). A file that can't be made out is nothing kept, whatever its tail
  /// says, and throws, so that the relay is asked for all of it again; [mend] has what came since as all there is.
  static List<Object?> _laid(Uint8List base, Uint8List? tail, {bool mend = false}) {
    var held = const <Object?>[];
    try {
      held = jsonDecode(utf8.decode(base)) as List;
    } catch (_) {
      if (!mend) rethrow;
    }
    if (tail == null) return held;
    final said = <String, Map<Object?, Object?>?>{};
    var ours = true;
    for (final line in const LineSplitter().convert(utf8.decode(tail, allowMalformed: true))) {
      if (line.isEmpty) continue;
      Object? j;
      try {
        j = jsonDecode(line);
      } catch (_) {
        // Cut short as it was written.
      }
      if (j is! Map) continue;
      if (j['on'] case final int on) {
        ours = on == base.length;
        if (!ours) said.clear();
      } else if (ours) {
        if (j['id'] case final String id) said[id] = j;
        if (j['gone'] case final List<Object?> gone) said.addAll({for (final id in gone) '$id': null});
      }
    }
    if (said.isEmpty) return held;
    final had = <Object?>{};
    final all = <Object?>[];
    for (final m in held) {
      final id = m is Map ? m['id'] : null;
      had.add(id);
      if (said.containsKey(id)) {
        if (said[id] case final now?) all.add(now);
      } else {
        all.add(m);
      }
    }
    final more = [for (final e in said.entries) if (!had.contains(e.key)) ?e.value];
    if (more.isNotEmpty) all..addAll(more)..sort(_order);
    return all;
  }

  /// By when they were written, and two written in the same millisecond by id (HangoutRoom).
  static int _order(Object? a, Object? b) {
    int at(Object? m) => m is Map && m['at'] is int ? m['at'] as int : 0;
    String id(Object? m) => m is Map ? '${m['id']}' : '';
    final by = at(a).compareTo(at(b));
    return by != 0 ? by : id(a).compareTo(id(b));
  }
}

/// What tells a space's file and its tail from what they were: how long each is (-1 where there is none), when it was
/// written, and when anything of it last changed.
typedef _Mark = ({int size, DateTime written, DateTime changed, int tailSize, DateTime tailWritten, DateTime tailChanged});

/// A space's messages as they were made ahead ([SpaceHistory.readAhead]), and the mark of what they were read from.
class _Ahead {
  const _Ahead(this.mark, this.messages);
  final _Mark mark;
  final List<Object?> messages;
}

/// What is still to be written of a space.
class _Due {
  _Due(this.make, {this.rows = 0, this.changes, this.now = false});

  /// Makes all of it, [rows] messages where that is known.
  String Function() make;
  int rows;

  /// What changed since the last write, by message id ([SpaceHistory.writeChanges]); null where that isn't known.
  Map<String, Object Function()?>? changes;

  /// To be written whole.
  bool now;

  /// All of it: made once, whether it is read first or written.
  String get all => _all ??= make();
  String? _all;
  bool get made => _all != null;

  /// Has [newer] on top of it.
  void add(_Due newer) {
    make = newer.make;
    _all = newer._all;
    rows = newer.rows;
    now = now || newer.now;
    final more = newer.changes;
    more == null ? changes = null : changes?.addAll(more);
  }
}
