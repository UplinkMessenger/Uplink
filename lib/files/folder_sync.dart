/// A folder on a computer kept in step with My files, or with a Files space (GMFB-38: "Sync a folder on your computer
/// with a drive"; done looks like "Pick a local folder on desktop to keep in two-way sync with a Files space or the
/// personal drive"). One folder for My files and one for each Files space this device may add files to, each with a
/// choice and a state file of its own, and no folder in, around or the same as another's: what is in My files would
/// else go up into a space for everyone in it.
///
/// What a pass does, and what it never does. This touches people's own folders, so the rules are few and one-way safe:
///
/// - **Adds, changes and removals.** A file new or changed in the folder goes up to the drive under the same path; a
///   file new or changed in the drive comes down into the folder. Which side changed is told from a small state file
///   kept in the app's own folder ([SyncState]): for each path, the local size and modified time and the drive's file
///   id, SHA-256 and time when the two were last in step.
/// - **A changed file replaces the older one** (GMFB-38, "the files log has no replace"): the newer goes up, and then
///   the drive's file the sync last had at that path is removed with the log's own `del` entry, which every build
///   reads. So a build from before sees the newer file alone, or both for the moment between the two entries; never a
///   broken list, and the relay is not changed. Where the older one can't be removed (someone else's, in a space), both
///   stay. A copy of the same path older than the one the sync last had (left by a build from before) is never brought
///   down over what is newer.
/// - **A removal is followed only for a file the sync itself had in step** (it has a record of it): removed from the
///   folder, its file in the drive is removed, where the drive's is still the one recorded; removed from the drive, the
///   local file is moved into the hidden folder ".ghost-deleted" inside the synced folder (never deleted), where its
///   size, time and SHA-256 are still the ones recorded. A file on one side the sync never had in step is never
///   removed, and one changed meanwhile goes the other way instead. More than [FolderSyncEngine.holdOver] files gone
///   at once, or more than half of those in step, wait for the person to say ([SyncReport.heldHere], a drive unplugged
///   or a folder moved), and nothing is done to them meanwhile.
/// - **A local file is replaced only where its content is one the sync itself recorded**: its size and time are as
///   recorded AND its SHA-256 is the recorded one. Anything else (both sides changed, or no record) keeps both: the
///   drive's is written beside it as "name (from My files).ext" and the local one goes up.
/// - **What comes down is written under a temporary name in the same folder** (".ghost-sync-….part") and renamed when
///   whole and checked, so a half-written file never has the real name.
/// - **Left out**: hidden files and folders (a dot first, desktop.ini, Thumbs.db), links (never followed), files
///   changed in the last few seconds (still being written), files over the drive's limit or its room, and names
///   another system can't hold. A pass never walks or writes outside the folder: a path from the drive is refused
///   where it has a name of dots, a slash, or goes through a link.
/// - **Never synced**: the home folder itself or anything above it, a disk's top, and the app's own folders.
///
/// The folder chosen is this computer's alone: a file in the app's folder, never the account's synced preferences.
library;

import 'dart:async';
import 'dart:io';

import 'package:uplink_core/uplink_core.dart' as core;
import '../app_core.dart';
import 'package:flutter/foundation.dart';

import '../desktop/profile.dart' show DeskProfile;
import '../analytics/analytics.dart';
import 'package:uplink_crypto/aside.dart';
import 'package:uplink_crypto/file_seal.dart';
import '../platform_info.dart';
import '../voice/channels.dart' show Voice;
import '../voice/voice.dart' show SpaceKind, VoiceChannel;
import 'drive.dart';
import 'files_store.dart';

/// A file in the drive, as a pass sees it: its path from the drive's top ("Papers/lease.pdf").
class DriveFile {
  const DriveFile({required this.id, required this.path, required this.size, required this.sha, required this.at});
  final String id, path, sha;
  final int size, at;
}

/// One file can't go this pass, for a reason said in a few words ("too big"); the rest carry on.
class SyncSkip implements Exception {
  const SyncSkip(this.why);
  final String why;
}

/// The pass can't go on (the drive is out of reach); said in the state line, tried again next time.
class SyncStop implements Exception {
  const SyncStop(this.why);
  final String why;
}

/// The drive, as much of it as a pass needs. [StoreDrive] is the app's; a test gives its own.
abstract class SyncDrive {
  /// Which drive this is, for the state file's name (never its seed).
  String get id;

  /// Every file in the drive; null where it can't be reached now.
  Future<List<DriveFile>?> list();

  /// The most one file may be, and the room left; 0 and null where not known.
  int get maxFile;
  int? get free;

  /// Adds the file at [local] as [name] in [folder] (null for the top): the drive's file, or null where it went up but
  /// can't be told which it is. Throws [SyncSkip] or [SyncStop].
  Future<DriveFile?> upload(String local, String? folder, String name);

  /// [f] whole and checked, at a path on this device the pass copies from. Throws [SyncSkip] or [SyncStop].
  Future<String> fetch(DriveFile f);

  /// Removes [f] from the drive: true where it is gone (or already was), false where this device may not remove it.
  /// Throws [SyncSkip] or [SyncStop].
  Future<bool> delete(DriveFile f);
}

/// The two files for a folder. A pass gives the bytes to write before its next operation.
class SyncState {
  SyncState(this.file);
  final File file;
  File get journal => File('${file.path}.log');

  void write(core.RecordWrite write) {
    switch (write.step) {
      case core.RecordStep.record:
        file.parent.createSync(recursive: true);
        final tmp = File('${file.path}.tmp')..writeAsStringSync(write.text, flush: true);
        tmp.renameSync(file.path);
        try {
          if (journal.existsSync()) journal.deleteSync();
        } on FileSystemException {
          // The old mark no longer matches.
        }
      case core.RecordStep.journal:
      case core.RecordStep.more:
        journal.writeAsStringSync(write.text, mode: write.step == core.RecordStep.more ? FileMode.append : FileMode.write, flush: true);
    }
  }
}

/// What a pass came to.
class SyncReport {
  int up = 0, down = 0, both = 0;

  /// Files removed from the drive because they were removed from the folder, and moved aside here because they were
  /// removed from the drive.
  int deletedThere = 0, removedHere = 0;

  /// Paths gone from the folder whose removal from the drive waits for the person to say, and paths gone from the drive
  /// whose removal here waits: too many at once ([FolderSyncEngine.holdOver]).
  final List<String> heldHere = [], heldThere = [];

  /// Why files were left out, and how many of each.
  final Map<String, int> skipped = {};

  /// More to move than one pass takes, or more files than one pass walks.
  bool capped = false;

  /// Why the pass did not finish; null where it did.
  String? stopped;

  int get moved => up + down + deletedThere + removedHere;
  void skip(String why) => skipped[why] = (skipped[why] ?? 0) + 1;

  /// The state line once a pass is done.
  String get line {
    if (stopped != null) return 'Stopped: $stopped';
    final held = heldHere.length + heldThere.length;
    if (held > 0) return 'Waiting for you: $held ${held == 1 ? 'file is' : 'files are'} gone.';
    final left = [for (final e in skipped.entries) '${e.value} ${e.key}'].join(', ');
    final more = capped ? ' More next time.' : '';
    if (left.isEmpty) return 'In step.$more';
    final n = skipped.values.fold(0, (a, b) => a + b);
    return 'In step, but for $n left out ($left).$more';
  }
}

final _defaults = core.folderDefaults();

/// One pass over one folder ([run]); and what may be synced at all ([whyNot]).
class FolderSyncEngine {
  FolderSyncEngine({required this.root, required this.drive, required this.state, DateTime Function()? now, int? most, int? walkMost, Duration? quiet, this.stopped, this.progress, this.driveName = Drive.name, this.allow = const {}, this.forget = const {}, int? holdOver})
      : now = now ?? DateTime.now,
        most = most ?? _defaults.most,
        walkMost = walkMost ?? _defaults.walkMost,
        quiet = quiet ?? Duration(milliseconds: _defaults.quiet),
        holdOver = holdOver ?? _defaults.holdOver;

  /// Paths whose removal the person said yes to: followed however many there are.
  final Set<String> allow;

  /// Paths whose record is dropped before the pass (the person said keep them): they go up, or come down, again.
  final Set<String> forget;

  /// More removals than this in one pass (or more than half the files in step, past three) wait for the person.
  final int holdOver;

  /// The hidden folder, inside the synced one, where a file removed from the drive is moved: never deleted.
  static const binName = '.ghost-deleted';

  /// What the drive is called in what a pass says, and in a second copy's name: My files, or a Files space's name.
  final String driveName;

  /// The folder, as [resolve] gave it.
  final String root;
  final SyncDrive drive;
  final SyncState state;
  final DateTime Function() now;

  /// The most files one pass moves, and the most it looks at.
  final int most, walkMost;

  /// A file changed more recently than this is taken to be still being written.
  final Duration quiet;

  /// Asked between files: true stops the pass (Stop syncing, signed out).
  final bool Function()? stopped;

  /// Told as it goes: how many files are still to move.
  final void Function(int left)? progress;

  static final String _sep = PlatformInfo.pathSeparator;

  /// The start of a temporary file's name: hidden, so no pass takes one for a file.
  static const partStart = '.ghost-sync-';

  /// How many times a file's name here was compared with the drive's, for test/files/perf_audit6_foldersync_test.dart.
  @visibleForTesting
  static int debugNamesCompared = 0;

  /// [path] with links and dots worked out; null where it is no folder.
  static String? resolve(String path) {
    try {
      final d = Directory(path);
      if (!d.existsSync()) return null;
      return core.folderResolved(d.resolveSymbolicLinksSync());
    } catch (_) {
      return null;
    }
  }

  /// Why the folder at [path] (as [resolve] gave it) can't be synced, in words; null where it can. [home] is the
  /// person's home folder and [own] the app's own folders.
  static String? whyNot(String path, {String? home, List<String> own = const []}) {
    final why = core.filesFolderProblem(
      path: path,
      home: home == null ? null : resolve(home) ?? home,
      own: [for (final entry in own) resolve(entry) ?? entry],
      others: const [],
      folds: PlatformInfo.isWindows || PlatformInfo.isMacOS,
    );
    return switch (why) {
      null => null,
      'WholeDisk' => "A whole disk can't be synced. Choose a folder in it.",
      'Home' => "Your home folder can't be synced. Choose a folder in it.",
      'Own' => 'That is where Uplink keeps its own files. Choose another folder.',
      'Hidden' => "A hidden folder can't be synced.",
      _ => "This folder can't be synced.",
    };
  }

  /// What a pass reads before it plans, on another isolate, since a folder of thousands of files or one on a slow disk
  /// held the window still each time: the state at [state]; the files here ([_walk]) and what was left out; and of the
  /// drive's paths ([listed]) those that can't be written here (core.folderProbe), and those where there is something the walk
  /// left out.
  static Future<({String? record, Uint8List? journal, Map<String, ({int size, int modified})> local, SyncReport walked, Set<String> taken})> _read(String state, String root, List<String> listed, {required int soon, required int walkMost, required String driveName}) =>
      runAside(() {
        final walked = SyncReport();
        final local = _walk(walked, root, soon: soon, walkMost: walkMost, driveName: driveName);
        String? record;
        Uint8List? journal;
        try {
          if (File(state).existsSync()) record = File(state).readAsStringSync();
          if (File('$state.log').existsSync()) journal = File('$state.log').readAsBytesSync();
        } catch (_) {
          record = null;
        }
        final taken = <String>{};
        for (final path in core.folderProbe(listed)) {
          if (local.containsKey(path)) continue;
          if (!_parents(root, path) || FileSystemEntity.typeSync(_at(root, path), followLinks: false) != FileSystemEntityType.notFound) taken.add(path);
        }
        return (record: record, journal: journal, local: local, walked: walked, taken: taken);
      });

  /// The local files, by path with forward slashes: size and modified time. One changed after [soon] is taken to be still
  /// being written.
  static Map<String, ({int size, int modified})> _walk(SyncReport r, String root, {required int soon, required int walkMost, required String driveName}) {
    final out = <String, ({int size, int modified})>{};
    void into(Directory d, String? rel, int depth) {
      List<FileSystemEntity> list;
      try {
        list = d.listSync(followLinks: false);
      } catch (_) {
        r.skip('can\'t be read');
        return;
      }
      final names = [for (final e in list) e.path.substring(e.path.lastIndexOf(_sep) + 1)];
      for (final entry in core.folderOrder(names)) {
        if (out.length >= walkMost) {
          r.capped = true;
          return;
        }
        if (entry.hidden) continue;
        final e = list[entry.index], name = names[entry.index];
        final type = FileSystemEntity.typeSync(e.path, followLinks: false);
        FileStat? stat;
        if (type == FileSystemEntityType.file) {
          try {
            stat = File(e.path).statSync();
          } catch (_) {
            r.skip("can't be read");
            continue;
          }
        } else if (type != FileSystemEntityType.directory && type != FileSystemEntityType.link) {
          continue;
        }
        final why = core.filesWalk(
          name: name, deep: depth, link: type == FileSystemEntityType.link,
          modified: stat?.modified.millisecondsSinceEpoch, latest: soon,
        );
        if (why != null) {
          r.skip(switch (why) {
            'Link' => 'a link',
            'TooDeep' => 'too deep in folders',
            'StillWritten' => 'still being written',
            _ => "with a name $driveName can't hold",
          });
          continue;
        }
        final path = rel == null ? name : '$rel/$name';
        if (stat != null) {
          out[path] = (size: stat.size, modified: stat.modified.millisecondsSinceEpoch);
        } else {
          into(Directory(e.path), path, depth + 1);
        }
      }
    }

    into(Directory(root), null, 0);
    return out;
  }

  static String _at(String root, String path) => '$root$_sep${path.replaceAll('/', _sep)}';
  String _local(String path) => _at(root, path);

  /// Makes the folders [path] lies in, refusing where one of them is a link or a file: never written through a link.
  bool _makeParents(String path) {
    if (FileSystemEntity.typeSync(root, followLinks: false) != FileSystemEntityType.directory) return false;
    final names = path.split('/')..removeLast();
    var at = root;
    for (final n in names) {
      at = '$at$_sep$n';
      final type = FileSystemEntity.typeSync(at, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        Directory(at).createSync();
      } else if (type != FileSystemEntityType.directory) {
        return false;
      }
    }
    return true;
  }

  ({int size, int modified})? _stat(String path) {
    try {
      if (FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.file) return null;
      final s = File(path).statSync();
      return (size: s.size, modified: s.modified.millisecondsSinceEpoch);
    } catch (_) {
      return null;
    }
  }

  int _n = 0;

  /// Brings [f] down to [to] (a full local path): copied to a temporary name beside it, checked, then renamed. Where
  /// [replacing] is given, the file there must still be exactly that, or nothing is written. Where it is null, there
  /// must be no file there.
  Future<({int size, int modified})> _bring(DriveFile f, String to, {({int size, int modified})? replacing}) async {
    final from = await drive.fetch(f);
    final relative = to.substring(root.length + 1).replaceAll(_sep, '/');
    if (!_parents(root, relative)) throw const SyncSkip('under a link');
    final part = File('${File(to).parent.path}$_sep$partStart${now().microsecondsSinceEpoch}-${_n++}.part');
    part.createSync(exclusive: true);
    try {
      await File(from).copy(part.path);
      if (part.lengthSync() != f.size) throw const SyncSkip('didn\'t come down whole');
      if (f.sha.isNotEmpty && (await shaOfFile(part.path)) != f.sha.toLowerCase()) throw const SyncSkip('didn\'t come down whole');
      if (!_parents(root, relative)) throw const SyncSkip('under a link');
      final there = _stat(to);
      final type = FileSystemEntity.typeSync(to, followLinks: false);
      if (replacing == null ? type != FileSystemEntityType.notFound : (there == null || there.size != replacing.size || there.modified != replacing.modified)) {
        throw const SyncSkip('changed while syncing');
      }
      try {
        part.renameSync(to);
      } on FileSystemException {
        throw const SyncSkip('in use');
      }
      return _stat(to)!;
    } finally {
      // Only ever the pass's own temporary file.
      try {
        if (_parents(root, relative) && part.existsSync()) part.deleteSync();
      } catch (_) {}
    }
  }

  /// One pass. Never throws.
  Future<SyncReport> run() async {
    final r = SyncReport();
    try {
      await _run(r);
    } on SyncStop catch (e) {
      r.stopped = e.why;
    } catch (e) {
      r.stopped = 'something went wrong ($e)';
    }
    return r;
  }

  Future<void> _run(SyncReport r) async {
    if (FileSystemEntity.typeSync(root, followLinks: false) != FileSystemEntityType.directory) throw const SyncStop('the folder isn\'t there any more.');
    final listed = await drive.list();
    if (listed == null) throw SyncStop('$driveName can\'t be reached right now.');
    final read = await _read(state.file.path, root, [for (final f in listed) f.path], soon: now().subtract(quiet).millisecondsSinceEpoch, walkMost: walkMost, driveName: driveName);
    // Stop syncing, or out of the account, while it was read.
    if (stopped?.call() ?? false) throw const SyncStop('stopped.');
    assert(() {
      debugNamesCompared += read.local.length;
      return true;
    }());
    final byId = {for (final entry in listed) entry.id: entry};
    r.skipped.addAll(read.walked.skipped);
    final input = (
      name: driveName, root: root, record: read.record, journal: read.journal,
      here: [for (final entry in read.local.entries) (path: entry.key, stamp: entry.value)],
      there: listed.map(_there).toList(), blocked: read.taken.toList(),
      unreadable: r.skipped.containsKey("can't be read"), capped: read.walked.capped,
      largest: drive.maxFile == 0 ? null : drive.maxFile, free: drive.free,
      allow: allow.toList(), keep: forget.toList(), most: most, hold: holdOver,
    );
    await AppCore.use((seat) async {
      final handle = seat.fileHandle(), running = seat.running;
      try {
        var job = await running.folderBegin(handle, input);
        String? stoppedWhy;
        while (true) {
          for (final write in job.writes) {
            try {
              state.write(write);
            } on FileSystemException {
              if (write.step == core.RecordStep.record) rethrow;
              final whole = await running.folderWhole(handle);
              if (whole == null) rethrow;
              state.write(whole);
              break;
            }
          }
          if (job.report case final report?) {
            r..up = report.up..down = report.down..both = report.both..deletedThere = report.removedThere..removedHere = report.removedHere..capped = report.capped;
            r.heldHere.addAll(report.heldHere);
            r.heldThere.addAll(report.heldThere);
            if (report.stopped) r.stopped = stoppedWhy ?? 'stopped.';
            for (final why in report.skipped) {
              r.skip(_why(why));
            }
            progress?.call(0);
            return;
          }
          progress?.call(job.left);
          var step = job.step;
          core.LocalStamp? stamp;
          String? sha;
          core.DriveEntry? found;
          var removed = false;
          core.FolderFault? fault;
          try {
            if (stopped?.call() ?? false) {
              step = core.FolderStep.over;
            } else {
              final path = job.path;
              switch (step) {
                case core.FolderStep.hash:
                  _check(path);
                  sha = await shaOfFile(_local(path));
                case core.FolderStep.send:
                  _check(path);
                  final sent = await drive.upload(_local(path), job.folder, job.name);
                  _check(path);
                  if (sent != null) found = _there(sent);
                  sha = sent != null && sent.sha.isNotEmpty ? sent.sha.toLowerCase() : await shaOfFile(_local(path));
                  stamp = _stat(_local(path));
                case core.FolderStep.bring:
                  final file = byId[job.id]!;
                  final to = job.over == null ? _free(job.to) : job.to.single;
                  if (to == null) {
                    fault = core.FolderFault.taken;
                  } else {
                    if (!_makeParents(to)) throw const SyncSkip('under a link');
                    stamp = await _bring(file, _local(to), replacing: job.over);
                    sha = file.sha.isNotEmpty ? file.sha.toLowerCase() : await shaOfFile(_local(to));
                  }
                case core.FolderStep.remove:
                  removed = await drive.delete(byId[job.id]!);
                case core.FolderStep.aside:
                  final to = _free(job.to);
                  if (to == null) {
                    fault = core.FolderFault.taken;
                  } else {
                    if (!_makeParents(to)) throw const SyncSkip('under a link');
                    _check(path);
                    if (_stat(_local(path)) != job.over || FileSystemEntity.typeSync(_local(to), followLinks: false) != FileSystemEntityType.notFound) {
                      throw const SyncSkip('changed while syncing');
                    }
                    try {
                      File(_local(path)).renameSync(_local(to));
                    } on FileSystemException {
                      throw const SyncSkip('in use');
                    }
                  }
                case core.FolderStep.over:
                  break;
              }
            }
          } on SyncSkip catch (e) {
            r.skip(e.why);
            fault = core.FolderFault.skip;
          } on FileSystemException {
            r.skip("can't be read or written");
            fault = core.FolderFault.skip;
          } on SyncStop catch (e) {
            stoppedWhy = e.why;
            fault = core.FolderFault.stop;
          }
          final next = await running.folderNext(handle, (step: step, stamp: stamp, sha: sha, found: found, removed: removed, fault: fault));
          if (next == null) throw const SyncStop('stopped.');
          job = next;
        }
      } finally {
        await running.folderEnd(handle);
      }
    });
  }

  static core.DriveEntry _there(DriveFile f) => (path: f.path, id: f.id, size: f.size, sha: f.sha, at: f.at);

  void _check(String path) {
    if (!_parents(root, path) || _stat(_local(path)) == null) throw const SyncSkip('changed while syncing');
  }

  static bool _parents(String root, String path) {
    var at = root;
    if (FileSystemEntity.typeSync(at, followLinks: false) != FileSystemEntityType.directory) return false;
    for (final name in path.split('/')..removeLast()) {
      at = '$at$_sep$name';
      final type = FileSystemEntity.typeSync(at, followLinks: false);
      if (type == FileSystemEntityType.notFound) return true;
      if (type != FileSystemEntityType.directory) return false;
    }
    return true;
  }

  String? _free(List<String> paths) {
    for (final path in paths) {
      if (!_parents(root, path)) throw const SyncSkip('under a link');
      if (FileSystemEntity.typeSync(_local(path), followLinks: false) == FileSystemEntityType.notFound) return path;
    }
    return null;
  }

  String _why(String reason) => switch (reason) {
    'Capitals' => 'with a name that differs only by capitals',
    'NameHere' => "with a name $driveName can't hold",
    'NameThere' => "with a name this computer can't hold",
    'TooBig' => 'too big (over ${fileSize(drive.maxFile)})',
    'NoRoom' => 'with no room left in $driveName',
    'Changed' => 'changed while syncing',
    'TooManyCopies' => 'with too many copies beside it',
    'TooManyRemoved' => 'with too many removed copies kept',
    'OlderNotYours' => "whose older copy in $driveName isn't yours to remove",
    'OlderNotRemoved' => "whose older copy in $driveName couldn't be removed yet",
    'NotYours' => "that aren't yours to remove from $driveName, so they come back",
    _ => "can't be read or written",
  };
}

/// The app's drive behind [SyncDrive]: My files in the files store, or a Files space in it ([name] says which).
class StoreDrive implements SyncDrive {
  StoreDrive(this.store, this.channel, {this.tick = const Duration(seconds: 5), this.name = Drive.name});
  final FilesStore store;
  final VoiceChannel channel;
  final String name;

  /// How often an upload is looked at besides each time the store says something changed ([upload]).
  final Duration tick;

  static final Stopwatch _clock = Stopwatch()..start();

  Future<int> _pause({required bool deleting}) => store.folderCore.folderPause(
    drive: Drive.isDrive(channel) ? id : null, deleting: deleting, now: _clock.elapsedMicroseconds,
  );

  final Map<String, SpaceFile> _files = {};

  @override
  String get id => FileSeal.filesRoom(channel.seed);

  static String _pathOf(SpaceFile f) => f.folder == null ? f.name : '${f.folder}/${f.name}';
  DriveFile _of(SpaceFile f) {
    _files[f.id] = f;
    return DriveFile(id: f.id, path: _pathOf(f), size: f.size, sha: f.sha.toLowerCase(), at: f.at);
  }

  @override
  Future<List<DriveFile>?> list() async {
    final s = store.of(channel);
    try {
      await s.refresh();
    } catch (_) {
      return null;
    }
    if (s.error != null) return null;
    return [for (final f in s.files.values) _of(f)];
  }

  @override
  int get maxFile => core.folderAvailable(store.of(channel).info?.maxFile ?? 0, 0) ?? 0;

  @override
  int? get free {
    final i = store.of(channel).info;
    return core.folderAvailable(i?.quota ?? 0, i?.used ?? 0);
  }

  @override
  Future<DriveFile?> upload(String local, String? folder, String name) async {
    // Its turn is waited for first, and nothing once it has ended. What was put off is soon sent again by the store,
    // and would be stopped half way as if it had failed; and a file changed after it was read would be kept twice.
    final early = Duration(microseconds: await _pause(deleting: false));
    if (early > Duration.zero) await Future<void>.delayed(early);
    // One already going up from before (the store keeps its queue over a restart) is waited for, not sent twice.
    final pending = core.folderPending(
      queue: [
        for (final t in store.transfers)
          (up: t.up, chat: t.chat, path: t.path, seed: t.space.seed, state: core.UploadState.values[t.state.index]),
      ],
      path: local, seed: channel.seed,
    );
    final Transfer t;
    if (pending == null) {
      final before = store.transfers.length;
      store.upload(channel, [local], folder: folder, synced: true);
      if (store.transfers.length == before) throw const SyncSkip("can't be read or written");
      t = store.transfers.last;
    } else {
      t = store.transfers[pending];
    }
    core.FolderOutcome outcome() => core.folderOutcome(
      state: core.UploadState.values[t.state.index], present: store.transfers.contains(t), error: t.error, name: name,
    );
    final ended = Completer<void>();
    void look() {
      if (!ended.isCompleted && !outcome().wait) ended.complete();
    }

    store.addListener(look);
    final again = Timer.periodic(tick, (_) => look());
    try {
      look();
      await ended.future;
    } finally {
      again.cancel();
      store.removeListener(look);
    }
    final result = outcome();
    if (result.error case final why?) {
      await store.cancel(t);
      if (result.stop) throw SyncStop(why);
      throw SyncSkip(why);
    }
    SpaceFile? find() {
      final files = store.of(channel).files.values.toList(growable: false);
      final index = core.folderUploaded(
        files: [for (final f in files) (folder: f.folder, name: f.name, sha: f.sha, at: f.at)],
        name: name, folder: folder, sha: t.sha,
      );
      return index == null ? null : files[index];
    }

    var f = find();
    if (f == null) {
      try {
        await store.of(channel).refresh();
      } catch (_) {}
      f = find();
    }
    return f == null ? null : _of(f);
  }

  @override
  Future<String> fetch(DriveFile f) async {
    final file = _files[f.id];
    if (file == null) throw const SyncSkip('that didn\'t come down');
    try {
      return await store.fetch(channel, file);
    } catch (_) {
      throw const SyncSkip('that didn\'t come down');
    }
  }

  /// With the log's own `del` entry (FilesStore.delete), which every build reads, and the blob let go.
  @override
  Future<bool> delete(DriveFile f) async {
    final file = store.of(channel).files[f.id] ?? _files[f.id];
    // Gone already (removed elsewhere meanwhile): what was wanted.
    if (file == null || !store.of(channel).files.containsKey(f.id)) return true;
    if (!store.canChange(channel, file)) return false;
    // Not waited for, so counted while there is room for it: an upload after a great many has its turn as soon as ever.
    await _pause(deleting: true);
    if (await store.delete(channel, file)) return true;
    throw SyncSkip('that couldn\'t be removed from $name right now');
  }
}

/// Watches a drive for files added or removed from somewhere else, telling [changed] each time, until what it answers
/// is called; null where there is nothing to watch yet (no account, a space not on this computer).
typedef DriveWatch = Future<void Function()?> Function(void Function() changed);

/// One of this computer's synced folders, My files' or a Files space's: which it is, what its state line says, and
/// when a pass runs (on choosing, when its page is opened, every few minutes while the app is open, and as soon as the
/// drive's files change elsewhere: GMFB-74, @kevin, "When a file is added to the server, for it to sync with the folder
/// on my desktop I have to open the folder in the server to nudge the app to sync it").
class FolderSync extends ChangeNotifier {
  FolderSync({DeskProfile? profile, Directory Function()? data, Future<SyncDrive?> Function()? drive, String? Function()? home, List<String> Function()? own, DriveWatch? watch, Duration? every, Duration? quiet, Duration? settle, this.space, this.driveName = Drive.name})
      : assert(space == null || core.folderChoiceFile(space) != null),
        every = every ?? Duration(milliseconds: _defaults.every),
        quiet = quiet ?? Duration(milliseconds: _defaults.quiet),
        settle = settle ?? Duration(milliseconds: _defaults.settle),
        _profile = profile,
        _data = data ?? (() => (profile ?? DeskProfile.current).folderSyncDir),
        // The app's own drives are watched in the app's own store; a drive given (a test's) only where a watch is too.
        _watch = watch ?? (drive != null ? null : (changed) => _storeWatch(space == null ? Drive.mine : () async => _spaceChannel(space), changed)),
        _drive = drive ?? (space == null ? _appDrive : () => _spaceDrive(space)),
        _home = home ?? (() => PlatformInfo.environment['USERPROFILE'] ?? PlatformInfo.environment['HOME']),
        _own = own;

  /// Off hides the entry and runs nothing (GMFB-38 shipped without a device test: one switch to take it out).
  static const enabled = true;

  /// Whether folders are synced here at all: a computer's app, never a phone or a browser.
  static bool get here => enabled && !kIsWeb && (PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isLinux);

  static DeskProfile? _activeProfile;
  static FolderSync _instance = FolderSync();

  /// My files' own.
  static FolderSync get instance => _instance;

  /// Binds [instance] and per-space [FolderSync] stores created by [forSpace] to [profile].
  static void useProfile(DeskProfile? profile) {
    _activeProfile = profile;
    _instance.dispose();
    _instance = FolderSync(profile: profile);
    for (final s in _spaces.values) {
      s.dispose();
    }
    _spaces.clear();
  }

  /// Which Files space this is the folder of, as the relay names its files' room (never its seed: this is a file's
  /// name, [_choice]); null for My files, whose choice stays where it was before spaces had folders.
  final String? space;

  /// What the drive is called in the words: My files, or the space's name.
  final String driveName;

  static final Map<String, FolderSync> _spaces = {};

  /// The folder of the Files space [c] (GMFB-38: "a Files space or the personal drive"): one for each space, kept
  /// apart from My files' and from every other space's.
  static FolderSync forSpace(VoiceChannel c, {DeskProfile? profile}) {
    final room = FileSeal.filesRoom(c.seed);
    if (profile != null && profile != _activeProfile) {
      return FolderSync(profile: profile, space: room, driveName: c.name);
    }
    return _spaces.putIfAbsent(room, () => FolderSync(profile: _activeProfile, space: room, driveName: c.name));
  }

  static Future<SyncDrive?> _appDrive() async {
    final c = await Drive.mine();
    return c == null ? null : StoreDrive(FilesStore.instance, c);
  }

  /// The Files space the relay calls [space], where this device still has it; and only while it may add files there,
  /// since a pass sends up what is new in the folder.
  static Future<SyncDrive?> _spaceDrive(String space) async {
    final c = _spaceChannel(space);
    if (c == null) return null;
    if (!FilesStore.instance.canUpload(c)) throw const SyncStop('your role in this space can\'t add files.');
    return StoreDrive(FilesStore.instance, c, name: c.name);
  }

  /// The Files space the relay calls [space], where this device has it.
  static VoiceChannel? _spaceChannel(String space) => Voice.instance.channels.where((c) => c.kind == SpaceKind.files && FileSeal.filesRoom(c.seed) == space).firstOrNull;

  /// Watches the app's own store for [channel]'s list growing: the space is held open there, so it hears others say
  /// its log has grown and reads it again now and then (FilesStore.open), as its page does while it is shown.
  static Future<void Function()?> _storeWatch(Future<VoiceChannel?> Function() channel, void Function() changed) async {
    final c = await channel();
    if (c == null) return null;
    final store = FilesStore.instance;
    var seen = store.of(c).seq;
    void heard() {
      final now = store.of(c).seq;
      if (now == seen) return;
      seen = now;
      changed();
    }

    store.addListener(heard);
    unawaited(store.open(c).catchError((_) {}));
    return () {
      store.removeListener(heard);
      store.close(c);
    };
  }

  /// Every space's folder chosen on this computer before this run, from the choices kept ([_choice]).
  void _loadSpaces() {
    try {
      final dir = _data();
      if (!dir.existsSync()) return;
      for (final e in dir.listSync(followLinks: false)) {
        if (e is! File) continue;
        final id = core.folderChoiceSpace(e.path.substring(e.path.lastIndexOf(PlatformInfo.pathSeparator) + 1));
        if (id == null) continue;
        final choice = _readChoice(e);
        _spaces.putIfAbsent(id, () => FolderSync(profile: _profile ?? _activeProfile, space: id, driveName: choice?.name ?? 'the space')).load();
      }
    } catch (_) {}
  }

  final DeskProfile? _profile;
  final Directory Function() _data;
  final Future<SyncDrive?> Function() _drive;
  final String? Function() _home;
  final List<String> Function()? _own;
  final DriveWatch? _watch;
  final Duration every, quiet;

  /// How long after the drive changes elsewhere a pass begins: several changes close together are one pass.
  final Duration settle;

  /// The app's own folders: where it keeps things, and where it keeps what came down.
  List<String> _ownFolders() {
    final own = _own;
    if (own != null) return own();
    final profile = _profile ?? DeskProfile.current;
    return <String>{
      ...profile.protectedFolders(),
      _data().path,
    }.toList(growable: false);
  }

  File get _choice => File('${_data().path}${PlatformInfo.pathSeparator}${core.folderChoiceFile(space)!}');

  core.FolderChoice? _readChoice(File file) {
    try {
      return core.folderChoiceRead(file.readAsStringSync());
    } catch (_) {
      return null;
    }
  }

  /// The folders the other drives are synced with on this computer (My files' and each space's), from their choices.
  List<String> _others() {
    final out = <String>[];
    try {
      final dir = _data();
      if (!dir.existsSync()) return out;
      final mine = _choice.path;
      for (final e in dir.listSync(followLinks: false)) {
        final name = e.path.substring(e.path.lastIndexOf(PlatformInfo.pathSeparator) + 1);
        if (e is! File || e.path == mine || !core.folderOtherChoice(name)) continue;
        if (_readChoice(e)?.root case final root?) out.add(root);
      }
    } catch (_) {}
    return out;
  }

  /// Why the folder at [at] can't be this drive's because of another's; null where it can.
  String? _taken(String at) {
    if (core.folderTaken(path: at, others: _others(), folds: PlatformInfo.isWindows || PlatformInfo.isMacOS)) {
      return 'That folder, or one in or around it, is already synced with My files or another space. Choose another folder.';
    }
    return null;
  }

  /// The folder synced; null where none is.
  String? get root => _root;
  String? _root;

  /// The state line: "In step.", "Syncing 3 files", "Stopped: why".
  String get line => _line;
  String _line = '';

  bool get running => _trigger?.running ?? false;
  core.FolderTrigger? _trigger;
  bool _loaded = false;
  Timer? _timer;
  int _gen = 0;

  /// What ends the watching of the drive, while it is watched; whether a watch is being set up; the pass a change
  /// waits for; and whether the drive changed while a pass ran, which then runs again.
  void Function()? _unwatch;
  bool _watching = false;

  /// Counted up each time the drive goes ([driveGone]): a watch still being set up then is not kept.
  int _left = 0;
  Timer? _soon;

  /// Watches the drive while a folder is chosen. Tried again at each pass until there is something to watch (the
  /// account signed in, the space come to this computer).
  Future<void> _ensureWatch() async {
    final watch = _watch;
    if (watch == null || _root == null || _unwatch != null || _watching) return;
    _watching = true;
    final left = _left;
    void Function()? end;
    try {
      end = await watch(_driveChanged);
    } catch (_) {
    } finally {
      _watching = false;
    }
    // Stopped, or watched already, while it was being set up.
    // Or the drive gone ([driveGone]): what was set up is of before.
    if (_root == null || _unwatch != null || left != _left) return end?.call();
    _unwatch = end;
  }

  bool _event(core.FolderEvent event) {
    final step = _trigger = core.folderTrigger(
      wake: _trigger?.wake ?? core.FolderWake.ready, event: event, chosen: _root != null, settle: settle.inMicroseconds,
    );
    if (step.cancel) {
      _soon?.cancel();
      _soon = null;
    }
    if (step.after case final us?) _soon = Timer(Duration(microseconds: us), () => unawaited(pass()));
    return step.start;
  }

  void _stopWatch() {
    _event(core.FolderEvent.stop);
    _unwatch?.call();
    _unwatch = null;
  }

  void _driveChanged() => _event(core.FolderEvent.changed);

  /// The last pass's report, for a test.
  SyncReport? last;

  /// Files gone from the folder whose removal from the drive waits for the person, and files gone from the drive whose
  /// removal here waits ([FolderSyncEngine.holdOver]): asked in the entry, answered with [removeHeld] or [keepHeld].
  List<String> get heldHere => _heldHere;
  List<String> get heldThere => _heldThere;
  List<String> _heldHere = const [], _heldThere = const [];

  // A handle belongs to one account, one space and one root. A late answer
  // to an old dialog cannot free another folder's pending removals.
  static int _nextReview = 0;
  int? _review;
  String? _record;
  core.Core? _reviewCore;

  void _clearHeld() {
    _heldHere = const [];
    _heldThere = const [];
    if (_review case final handle?) _reviewCore?.filesSyncLeave(handle).ignore();
    _review = null;
    _record = null;
    _reviewCore = null;
  }

  Future<void> _answer(bool remove) async {
    final handle = _review;
    if (handle == null || running) return;
    final accepted = await _reviewCore!.filesSyncDecide(
      handle: handle, here: _heldHere, there: _heldThere, remove: remove,
    );
    if (!accepted || handle != _review) return;
    _heldHere = const [];
    _heldThere = const [];
    notifyListeners();
    await pass();
  }

  Future<void> removeHeld() => _answer(true);
  Future<void> keepHeld() => _answer(false);

  void load() {
    if (_loaded) return;
    _loaded = true;
    _root = _readChoice(_choice)?.root;
  }

  void _save() {
    try {
      _choice.parent.createSync(recursive: true);
      _choice.writeAsStringSync(core.folderChoiceWrite(_root, space == null ? null : driveName), flush: true);
    } catch (_) {}
  }

  /// Reads the choice and runs a pass every few minutes while the app is open. Asked of My files' own, it does the
  /// same for every space's folder, one after another.
  void start() {
    if (!here) return;
    load();
    if (identical(this, instance)) _loadSpaces();
    // Watched from the start, so what changed while the app was closed, and what changes from now, is a pass at once.
    unawaited(_ensureWatch());
    if (identical(this, instance)) {
      for (final s in _spaces.values.toList()) {
        unawaited(s._ensureWatch());
      }
    }
    _timer ??= Timer.periodic(every, (_) => unawaited(() async {
          await pass();
          if (!identical(this, instance)) return;
          for (final s in _spaces.values.toList()) {
            await s.pass();
          }
        }()));
  }

  /// Syncs the folder at [path] from now on: why not, in words, or null where it is taken (and a pass begins).
  String? choose(String path) {
    load();
    final at = FolderSyncEngine.resolve(path);
    if (at == null) return 'That folder isn\'t there.';
    final why = FolderSyncEngine.whyNot(at, home: _home(), own: _ownFolders());
    if (why != null) return why;
    final taken = _taken(at);
    if (taken != null) return taken;
    _gen++;
    _root = at;
    _line = '';
    _clearHeld();
    _save();
    notifyListeners();
    // That a folder is synced, and with what: never which folder.
    Analytics.instance.capture(UsageEvent.folderSynced, {'with': space == null ? 'own_files' : 'space'});
    unawaited(pass());
    return null;
  }

  /// The drive is no longer this device's to read (out of its account: Account._forgetHere): it is not watched any
  /// more and a pass under way stops. The folder stays chosen, and nothing is removed from it; a pass finds no drive
  /// until an account is signed in to again.
  void driveGone() {
    _gen++;
    _clearHeld();
    _left++;
    _stopWatch();
  }

  /// Stops syncing. Nothing is removed from the folder or from the drive.
  void stop() {
    _gen++;
    _stopWatch();
    _root = null;
    _line = '';
    _clearHeld();
    _save();
    notifyListeners();
  }

  void _say(String line) {
    if (_line == line) return;
    _line = line;
    notifyListeners();
  }

  /// One pass, where a folder is chosen and none is running. Quiet where no account is signed in.
  Future<void> pass() async {
    load();
    final root = _root;
    if (!_event(core.FolderEvent.begin) || root == null) return;
    final gen = _gen;
    notifyListeners();
    unawaited(_ensureWatch());
    try {
      // Looked at again each pass: what was fine to sync when chosen may have been moved or become the home folder.
      if (FolderSyncEngine.resolve(root) != root) return _say('Stopped: the folder isn\'t there any more.');
      if (FolderSyncEngine.whyNot(root, home: _home(), own: _ownFolders()) != null) return _say('Stopped: this folder can\'t be synced.');
      // Two drives never share a folder, however the choices came to be (a file put there by hand).
      if (_taken(root) != null) return _say('Stopped: this folder is synced with My files or another space too.');
      final SyncDrive? drive;
      try {
        drive = await _drive();
      } on SyncStop catch (e) {
        return _say('Stopped: ${e.why}');
      } catch (_) {
        return _say('Stopped: $driveName can\'t be reached right now.');
      }
      if (drive == null) return _say(space == null ? 'Stopped: sign in to your Uplink account on this computer.' : 'Stopped: this space isn\'t on this computer any more.');
      final key = core.folderRecord(drive.id, root);
      if (gen != _gen) return;
      final running = FilesStore.instance.folderCore;
      if (_record != key || !identical(_reviewCore, running)) _clearHeld();
      _record = key;
      _reviewCore = running;
      final handle = _review ??= ++_nextReview;
      final decision = await running.filesSyncStart(handle);
      if (decision == null || gen != _gen || handle != _review) return;
      // The exact paths just confirmed apply to this pass alone.
      final engine = FolderSyncEngine(
        root: root,
        drive: drive,
        state: SyncState(File('${_data().path}${PlatformInfo.pathSeparator}$key.json')),
        quiet: quiet,
        driveName: driveName,
        allow: decision.allow.toSet(),
        forget: decision.keep.toSet(),
        stopped: () => _gen != gen,
        progress: (left) {
          if (_gen == gen && left > 0) _say('Syncing $left ${left == 1 ? 'file' : 'files'}');
        },
      );
      final SyncReport r;
      try {
        r = await engine.run();
      } catch (_) {
        if (handle == _review) _clearHeld();
        rethrow;
      }
      last = r;
      if (_gen == gen && handle == _review) {
        await running.filesSyncOver(handle: handle, here: r.heldHere, there: r.heldThere, stopped: r.stopped != null);
        if (gen != _gen || handle != _review) return;
        if (r.stopped == null && (r.heldHere.isNotEmpty || r.heldThere.isNotEmpty)) {
          final report = await running.filesSyncReview(handle).first;
          if (gen != _gen || handle != _review) return;
          _heldHere = List.unmodifiable(report?.here ?? const <String>[]);
          _heldThere = List.unmodifiable(report?.there ?? const <String>[]);
        } else {
          _clearHeld();
        }
        _say(r.line);
      }
    } finally {
      _event(core.FolderEvent.over);
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _gen++;
    _clearHeld();
    _timer?.cancel();
    _stopWatch();
    super.dispose();
  }
}
