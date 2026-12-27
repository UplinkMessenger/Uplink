import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:uplink_core/uplink_core.dart' as core;

import '../desktop/private_file_writer.dart';
import '../platform_info.dart';

/// Which of the two runs a relay hosted on this computer: Uplink itself (Settings › Host Relay), or Uplink Relay, the
/// relay with a window of its own (UplinkMessenger/relay-app; docs/network/circle-relays.md, section 7).
enum RelaySide {
  app,
  window;

  /// The program's name, as the person is told which one runs it.
  String get words => this == app ? 'Uplink' : 'Uplink Relay';

  RelaySide get other => RelaySide.values.byName(core.hostingSide(name, true)!);

  static RelaySide? parse(Object? s) => switch (s is String ? core.hostingSide(s, false) : null) {
    final name? => RelaySide.values.byName(name),
    _ => null,
  };
}

/// What one side hands the other as the relay moves: the relay's choices (the local network's door, its port, the
/// public relay it stays linked to, the link helpers, its name) and its pass phrase. Its key and what it keeps are in
/// the folder both use, so nothing else moves.
class Handed {
  const Handed({required this.from, required this.settings, this.pass, required this.at});

  final RelaySide from;
  final Map<String, String> settings;
  final String? pass;
  final DateTime at;
}

/// How Uplink and Uplink Relay share one relay (docs/network/circle-relays.md, section 7): the same key and folder, so moving
/// it from one to the other changes nothing for its circles, and only one of them runs it at a time.
///
/// Four files in the relay's folder (`relay/` in the folder Uplink keeps everything in, DeskStore.defaultDir), closed
/// to every other account on the computer with it:
///
/// - `run.lock`: held, with the system's own lock, by whichever runs the relay now. The system lets it go when that
///   program ends, however it ends, so a crash never leaves it held. Taken before the hub starts, let go after it has
///   stopped and written what it keeps.
/// - `runner.json`: `{"v":1,"by":"app"|"window","pid":…,"at":…}`, who holds the lock, written by the holder; only
///   believed while the lock is held.
/// - `home.json`: `{"v":1,"home":"app"|"window","at":…}`, which of the two the person wants it run by. Uplink when
///   there is none. Only the home side starts the relay; the other, holding it, hands it over at its next look.
/// - `handover.json`: `{"v":1,"from":…,"to":…,"at":…,"settings":{…},"pass":…}`, what the side giving the relay up
///   hands the other, written after its relay has stopped and before it lets the lock go. The side it is for reads it
///   and deletes it before its relay starts. A side that isn't running the relay when it sees home has moved hands its
///   choices over too, once for each move.
///
/// A move, from either window: the person chooses where it runs (setHome). The side giving it up sees it at its next
/// look (RelayHost.lookEvery), stops its relay, writes handover.json and lets the lock go. The side taking it waits for
/// the lock ([takeWithin]), reads handover.json and starts the relay with the same key, folder and choices.
///
/// The system's lock is a process's own on the Mac and Linux (fcntl): two holders in one program would both be let in,
/// and closing either file lets go of both. So locks held in this program are also kept here ([_held]), and a lock this
/// program holds is never opened a second time.
class RelayHandover {
  RelayHandover({required this.folder, required this.side, DateTime Function()? now}) : _now = now ?? DateTime.now;

  /// The relay's folder; null where it keeps nothing on disk (under a test, or where the app has no folder): then
  /// there is nothing to share, and this side may always run it.
  final Future<Directory?> Function() folder;
  final RelaySide side;
  final DateTime Function() _now;

  /// Locks held in this program, by the lock file's path.
  static final Map<String, RandomAccessFile> _held = {};

  static const lockName = 'run.lock', runnerName = 'runner.json', homeName = 'home.json', handedName = 'handover.json';

  Directory? _dir;

  /// The folder, asked until there is one (Uplink knows its own only once it has opened), then kept: a lock is let go
  /// in the folder it was taken in.
  Future<Directory?> _folder() async => _dir ??= await folder();

  Future<File?> _file(String name) async {
    final d = await _folder();
    return d == null ? null : File('${d.path}${PlatformInfo.pathSeparator}$name');
  }

  /// Whether this side holds the lock now.
  bool holding = false;

  /// Takes the lock where nobody holds it, without waiting: true where this side holds it now. Where there is no
  /// folder, always true.
  Future<bool> take() async {
    if (holding) return true;
    final f = await _file(lockName);
    if (f == null) return holding = true;
    await f.parent.create(recursive: true);
    if (_held.containsKey(f.absolute.path)) return false;
    RandomAccessFile? raf;
    try {
      raf = await f.open(mode: FileMode.append);
      await raf.lock(FileLock.exclusive);
    } catch (_) {
      await _close(raf);
      return false;
    }
    _held[f.absolute.path] = raf;
    holding = true;
    await _writeJson(runnerName, core.hostingWriteRunner(side: side.name, pid: pid, at: _now().millisecondsSinceEpoch));
    return true;
  }

  /// Takes the lock, waiting up to [wait] for the side that holds it to let it go.
  Future<bool> takeWithin(Duration wait, {Duration? every}) async {
    final end = _now().add(wait);
    while (true) {
      if (await take()) return true;
      final delay = core.hostingLockRetry(deadline: end.microsecondsSinceEpoch, at: _now().microsecondsSinceEpoch, interval: every?.inMicroseconds);
      if (delay == null) return false;
      await Future<void>.delayed(Duration(microseconds: delay));
    }
  }

  /// Lets the lock go, where this side holds it: runner.json first, so nobody reads it as this side's a moment after.
  Future<void> release() async {
    if (!holding) return;
    holding = false;
    final f = await _file(lockName);
    if (f == null) return;
    await _delete(runnerName);
    final raf = _held.remove(f.absolute.path);
    if (raf == null) return;
    try {
      await raf.unlock();
    } catch (_) {}
    await _close(raf);
  }

  /// Whether nobody holds the lock (this side included).
  Future<bool> free() async {
    if (holding) return false;
    final f = await _file(lockName);
    if (f == null) return true;
    if (_held.containsKey(f.absolute.path)) return false;
    if (!await f.exists()) return true;
    RandomAccessFile? raf;
    try {
      raf = await f.open(mode: FileMode.append);
      await raf.lock(FileLock.exclusive);
      await raf.unlock();
      return true;
    } catch (_) {
      return false;
    } finally {
      await _close(raf);
    }
  }

  /// Which side runs the relay now: null where nobody holds the lock. A holder that wrote no runner.json yet (it is
  /// a moment from it) is the other side.
  Future<RelaySide?> runner() async {
    if (holding) return side;
    if (await free()) return null;
    return RelaySide.values.byName(core.hostingRunner(await _readRecord(runnerName), side.name));
  }

  /// Which side the person wants the relay run by: Uplink, until they choose.
  Future<RelaySide> home() async => RelaySide.values.byName((await _seat(homeName)).home);

  /// When the person last chose where it runs: what a side that has handed its choices over remembers, so it hands
  /// them over once for each move.
  Future<int> homeAt() async => (await _seat(homeName)).at ?? (throw const FormatException('Invalid relay handover time'));

  Future<void> setHome(RelaySide home) => _writeJson(homeName, core.hostingWriteHome(home.name, _now().millisecondsSinceEpoch));

  /// Hands [settings] and [pass] to the other side (handover.json), replacing anything handed before that it hasn't
  /// read.
  Future<void> give(Map<String, String> settings, String? pass) {
    final payload = core.hostingGive(side: side.name, at: _now().millisecondsSinceEpoch, settings: jsonEncode(settings), pass: pass)!;
    return _writeJson(handedName, payload);
  }

  /// Keep the transfer until the receiver has durably saved it. Invalid data
  /// must never be interpreted as an intentional absence of a pass phrase.
  Future<Handed?> receive({required Future<void> Function(Handed) commit, bool choicesOnly = false}) async {
    final file = await _file(handedName);
    if (file == null) return null;
    late final String text;
    try {
      if (await FileSystemEntity.isLink(file.path)) throw const FileSystemException('Unexpected relay handover link');
      text = await file.readAsString();
    } on PathNotFoundException {
      return null;
    }
    late final Handed handed;
    try {
      final transfer = core.hostingReceive(raw: text, side: side.name, choicesOnly: choicesOnly);
      if (transfer == null) throw const FormatException();
      if (!transfer.mine) return null;
      handed = Handed(from: side.other, settings: Map<String, String>.from(jsonDecode(transfer.settings) as Map), pass: transfer.pass, at: DateTime.fromMillisecondsSinceEpoch(transfer.at));
    } catch (_) {
      throw StateError('Restore the damaged relay handover file and retry.');
    }
    await commit(handed);
    if (await file.readAsString() != text) throw StateError('Relay handover changed. Retry the transfer.');
    await file.delete();
    return handed;
  }

  static Future<void> _close(RandomAccessFile? raf) async {
    try {
      await raf?.close();
    } catch (_) {}
  }

  // --- files -------------------------------------------------------------------------------------------------------

  Future<core.HostSeatRecord> _seat(String name) async => core.hostingSeat(await _readRecord(name));

  Future<String> _readRecord(String name) async {
    final f = await _file(name);
    String? raw;
    try {
      raw = await f?.readAsString();
    } catch (_) {}
    return raw ?? '';
  }

  int _writes = 0;

  /// Written whole beside it and moved into place: the other side never reads half of one.
  Future<void> _writeJson(String name, String value) async {
    final f = await _file(name);
    if (f == null) return;
    if (name == handedName) {
      await const PrivateFileWriter().writePrivateFile(f, value);
      return;
    }
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.$pid.${_writes++}.tmp');
    await tmp.writeAsString(value, flush: true);
    await tmp.rename(f.path);
  }

  Future<void> _delete(String name) async {
    final f = await _file(name);
    try {
      await f?.delete();
    } catch (_) {}
  }
}
