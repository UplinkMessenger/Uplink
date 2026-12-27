import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../voice/roles.dart' show Roster;
import 'file_kinds.dart';

/// One file in a Files space, as its description says (sealed in the space's log with the space's files key): what it
/// is called, how big, its type and the plain file's SHA-256, the key it is sealed with and the relay's name for its
/// blob, who added it and when, the folder it is in, and a small picture of it where it is a picture.
@immutable
class SpaceFile {
  const SpaceFile({
    required this.id,
    required this.name,
    required this.size,
    required this.mime,
    required this.sha,
    required this.key,
    required this.prefix,
    required this.by,
    required this.byName,
    required this.at,
    this.chunk = 256 * 1024,
    this.folder,
    this.thumb,
    this.width = 0,
    this.height = 0,
    this.verified = false,
  });

  /// Whether who added it is known from their own signature on the entry ([OpTrust.signed]), not only the relay's
  /// word: false for a file 0.9.2 added.
  final bool verified;

  /// The blob's id on the relay (32 hex digits): also what each sealed chunk is bound to.
  final String id;
  final String name;

  /// The plain file's size in bytes.
  final int size;
  final String mime;

  /// The plain file's SHA-256 in hex: a download is checked against it.
  final String sha;

  /// The file's own key (32 bytes) and its chunks' nonce prefix (8 bytes).
  final Uint8List key;
  final Uint8List prefix;

  /// How many plain bytes each sealed chunk holds: a power of two from 4 KB to 4 MB, 256 KB unless the entry says.
  final int chunk;

  /// What the core seals and opens it by.
  core.SealedFile get sealed => (key: key, prefix: prefix, id: id, size: size, chunk: chunk);

  /// Who added it: their hub id (as the relay signed it, not as they said), and the name they gave.
  final String by;
  final String byName;

  /// When it was added, ms since 1970.
  final int at;

  /// The folder it is in, as its path from the space's top ("Trip/Day 2"); null for the top itself. A file from before
  /// folders nested (one level, a name with no slashes) is in a folder whose path is that one name.
  final String? folder;

  /// A small PNG of it, for a picture; null for anything else.
  final Uint8List? thumb;

  /// The picture's own size in pixels, where whoever added it knew; 0 where not.
  final int width, height;

  FileKind get kind => FileKind.of(name, mime);
  DateTime get when => DateTime.fromMillisecondsSinceEpoch(at);

  core.FileDescriptor _descriptor({String? name, String? folder, bool clearFolder = false, bool includeThumb = true}) => (
    id: id, name: name ?? this.name, size: size, mime: mime, sha: sha, key: key, prefix: prefix,
    chunk: chunk, author: byName, at: at, folder: clearFolder ? null : folder ?? this.folder,
    thumb: includeThumb ? thumb : null, width: width, height: height,
  );

  /// A rename or move keeps the original picture buffer and signing identity.
  SpaceFile copyWith({String? name, String? folder, bool clearFolder = false}) => SpaceFile.fromDescriptor(
    _descriptor(name: name, folder: folder, clearFolder: clearFolder), by: by, verified: verified,
  );

  /// A message fitted into a single chat packet may omit its small picture.
  SpaceFile withoutThumb() => SpaceFile.fromDescriptor(_descriptor(includeThumb: false), by: by, verified: verified);

  /// What the log's add carries. The author comes from the relay.
  String encoded({bool includeThumb = true}) => core.filesWriteDescriptor(_descriptor(includeThumb: includeThumb));
  Map<String, Object?> toJson() => jsonDecode(encoded()) as Map<String, Object?>;

  @visibleForTesting
  static int reads = 0;

  /// The file a log's `add` describes, added by [by] (the relay's word) and at [at] where it doesn't say; null where
  /// anything in it doesn't hold.
  static SpaceFile? fromJson(Object? j, {required String by, int? at, bool verified = false}) {
    assert(++reads > 0);
    if (j is! Map) return null;
    try {
      final f = core.filesReadDescriptor(jsonEncode(j), at ?? 0);
      if (f == null) return null;
      return SpaceFile.fromDescriptor(f, by: by, verified: verified);
    } catch (_) {
      return null;
    }
  }

  factory SpaceFile.fromDescriptor(core.FileDescriptor f, {required String by, required bool verified}) => SpaceFile(
        id: f.id, name: f.name, size: f.size, mime: f.mime, sha: f.sha,
        key: f.key, prefix: f.prefix, chunk: f.chunk, by: by, byName: f.author, at: f.at,
        folder: f.folder, thumb: f.thumb, width: f.width, height: f.height, verified: verified,
      );

  /// The largest file a space's list believes, and the largest small picture. Above the relay's own limit (50 GB a
  /// file by default since 2026-11-17, 2 GB on Uplink's relays since 2026-12-06, services/relay/lib/files.dart `FilesConfig.maxFile`) with room to grow: at 4 GiB, left from when
  /// the relay kept about 2 GB, a 26 GB film went up whole and was listed, and every device then passed over its entry.
  /// 2^40 (a tebibyte), written out: `1 << 40` is 0 in a browser, where a shift keeps 32 bits, and every file would be
  /// over it (test/source_guards_test.dart).
  static const maxSize = 0x10000000000;
  static const maxThumb = 18 * 1024;

  /// A name as a file may have it, on every system it may be saved to: no slashes, no characters Windows refuses
  /// (`: < > " | ? *`), no control characters and no invisible ones (direction marks that make "invoice\u202Efdp.exe"
  /// show as "invoiceexe.pdf", zero-width spaces), no trailing dots or spaces, not a name of only dots (which would
  /// be the folder itself or the one above it), not one of Windows' device names (CON, NUL, COM1...); at most 200
  /// characters. A name with nothing left is "file".
  static String cleanName(String name) => core.fileCleanName(name);

  /// A folder's path, or null for the space's top: its names from the top down joined with slashes ("Trip/Day 2"),
  /// each one cleaned as a file's name is ([cleanName]) and cut to 80 characters, with no empty names and none of only
  /// dots (no "..", which would climb out of the space), and at most [maxDepth] of them. A one-level name from before
  /// is a path of one name, as it was; 0.9.6 and older, which took the slashes out ("Trip_Day 2"), list a nested
  /// folder's files in a folder
  /// of that name.
  static String? cleanFolder(Object? folder) => folder is String ? core.fileCleanFolder(folder) : null;

  /// How deep folders go.
  static const maxDepth = 8;

  /// [path]'s names from the top down; none for the top.
  static List<String> folderNames(String? path) => core.fileFolderNames(path);

  /// The folder [path] is in; null for one at the top.
  static String? folderParent(String path) => core.fileFolderParent(path);

  /// [path]'s own name, its last.
  static String folderName(String path) => core.fileFolderName(path);

  /// [path] with every folder it is in, from the top down: "a/b/c" is "a", "a/b" and "a/b/c".
  static List<String> folderLine(String path) => core.fileFolderLine(path);

  /// Whether [folder] is [path] or anywhere inside it.
  static bool inFolder(String? folder, String path) => core.fileInFolder(folder, path);

  /// The folder [name] (which may be a path itself) in [parent] (null for the top), cleaned.
  static String? joinFolder(String? parent, String name) => core.fileJoinFolder(parent, name);
}

/// How far an entry of the log is believed ([FileOp.check]).
///
/// - [signed]: its author signed it (over the space, the entry they had read last, the roster revision they held and
///   what it says), the relay's word on who wrote it is that signature's key, and it sits right after the entry its
///   author had read: who wrote it and where are known, not taken from the relay.
/// - [unsigned]: written by 0.9.2, or before entries were signed: who wrote it is the relay's word, as it always was.
/// - [moved]: signed, but later in the log than its author put it (a relay from before `?after=`, two written at once):
///   believed as far as an unsigned one.
/// - [bad]: says it was signed and isn't, or names another space, another author, or a place before its author's own.
/// - [unchecked]: kept on this device by 0.9.2, which kept entries without checking them: checked as it is loaded.
enum OpTrust {
  unsigned,
  signed,
  moved,
  bad,
  unchecked;

  /// Its letter in the log kept on disk; a letter this build doesn't know reads as [unchecked].
  String get wire => core.fileTrustLetter(index);
  static OpTrust of(Object? wire) => values[core.fileTrustIndex(wire is String ? wire : null)];
}

/// One entry of a space's log as the relay keeps it: its number, who wrote it, when, and what it says once opened with
/// the files key ([FileOp.open]); a sealed entry that does not open is kept as null and skipped. [by] is the relay's
/// word, from the request's signature, and for a [OpTrust.signed] entry the entry's own signature's key besides.
@immutable
class LoggedOp {
  LoggedOp({required this.seq, required this.by, required this.at, required this.op, this.trust = OpTrust.unsigned, this.rv, this.relayRv, this.sh, this.cas = false});
  final int seq;
  final String by;
  final int at;
  final Map<String, Object?>? op;

  /// How far it is believed, and the roster revision its author signed it under (signed entries only).
  final OpTrust trust;
  final int? rv;

  /// The newest roster revision the relay had believed for the space when the entry came (services/relay/lib/files.dart): the
  /// entry is judged by one no older.
  final int? relayRv;

  /// The first 16 bytes of the SHA-256 of the entry as the relay keeps it, sealed ([FileOp.sealedHash]), in hex: the
  /// next signed entry names it (`g.ph`), so what came before an entry can't be swapped or forked under it. Null for
  /// one kept by 0.9.2, which kept only what it said.
  final String? sh;

  /// Whether the relay that wrote it says it was one that takes `?after=` (the line's `c`): then a signed entry out of
  /// its place was moved by the relay, not by two writing at once, and is not believed ([FilesList.read]).
  final bool cas;

  final _Read _read = _Read();

  /// The file its `add` was read as, as it is kept with the entry; null where it makes none or none was read yet.
  @visibleForTesting
  SpaceFile? get kept => _read.file;

  /// This entry, checked: its signature, author and place ([FileOp.check]) for the space the relay calls [space].
  LoggedOp checked(String space) {
    final o = op;
    return _believed(o == null ? (trust: OpTrust.unsigned, rv: null) : FileOp.check(o, space: space, seq: seq, by: by));
  }

  LoggedOp _believed(({OpTrust trust, int? rv}) c) => LoggedOp(seq: seq, by: by, at: at, op: op, trust: c.trust, rv: c.rv, relayRv: relayRv, sh: sh, cas: cas);

  core.FileLogEntry get inCore => (
    seq: seq, by: by, at: at, op: op == null ? null : jsonEncode(op),
    trust: trust.index, revision: rv, relayRevision: relayRv, hash: sh, exact: cas,
  );

  factory LoggedOp.fromCore(core.FileLogEntry e) => LoggedOp(
    seq: e.seq, by: e.by, at: e.at, op: e.op == null ? null : jsonDecode(e.op!) as Map<String, Object?>,
    trust: OpTrust.values[e.trust], rv: e.revision, relayRv: e.relayRevision, sh: e.hash, cas: e.exact,
  );

  /// As kept on this device between runs, including logs predating signature checks.
  Map<String, Object?> toJson() => jsonDecode(core.filesLogLines([inCore])!.single) as Map<String, Object?>;
  static LoggedOp? fromJson(Object? j) {
    if (j is! Map) return null;
    final row = core.fileReadLog(jsonEncode(j));
    return row == null ? null : LoggedOp.fromCore(row);
  }
}

/// A small picture stays with its entry only while the file is shown.
class _Read {
  SpaceFile? file;
  bool bare = false;

  /// The file [e] adds, read with its small picture.
  SpaceFile? whole(LoggedOp e) {
    bare = false;
    return file = SpaceFile.fromJson(e.op!['f'], by: e.by, at: e.at, verified: e.trust == OpTrust.signed);
  }

  /// Lets go of the small picture, the one big thing here, where [listed] doesn't show it (a file deleted, most often).
  void letGo(Map<String, SpaceFile> listed) {
    final f = file;
    if (f == null || f.thumb == null || identical(listed[f.id]?.thumb, f.thumb)) return;
    file = f.withoutThumb();
    bare = true;
  }
}

/// [log]'s entries checked for [space], in their order, each as [LoggedOp.checked] would: the signatures' arithmetic by
/// the core, a lot at a time, since a log may be thousands long.
Future<List<LoggedOp>> checkAll(List<LoggedOp> log, String space) async {
  final out = <LoggedOp>[];
  final window = core.fileCheckWindow();
  final lot = <core.FileOpCheck>[];
  while (out.length < log.length) {
    for (final e in log.skip(out.length + lot.length).take(window - lot.length)) {
      lot.add((entry: jsonEncode(e.op), seq: e.seq, by: e.by));
    }
    final count = core.fileCheckCount([for (final e in lot) e.entry.length]);
    for (final result in await core.fileBeliefs(space, lot.sublist(0, count))) {
      out.add(log[out.length]._believed((trust: OpTrust.values[result.trust], rv: result.revision)));
    }
    lot.removeRange(0, count);
  }
  return out;
}

/// The operations a space's log holds, each sealed with the files key: a file added (`add`), renamed (`ren`), moved to
/// a folder (`mv`), removed (`del`), and a folder made (`dir`), let go (`rmdir`) or renamed or moved with all it holds
/// (`mvdir`). An older build reading a newer kind skips it.
///
/// **Nested folders**. A
/// folder is a path ([SpaceFile.cleanFolder]) wherever one was a name: a file's `d`, a `mv`'s, a `dir`'s, a `rmdir`'s.
/// A folder is kept from its `dir` (empty or not) until a `rmdir` lets it go, and a `rmdir` lets go of everything in it
/// when it holds no file. `mvdir` (`d` to `to`; no `to` empties it into the folder it is in) is one entry, so a folder
/// of many files moves at once, and it is let through only whole: by someone who may make folders and may move every
/// file in it, and only where nothing would end up deeper than [SpaceFile.maxDepth]. 0.9.6 and older skip `mvdir`, and
/// show a moved folder's files where they were.
///
/// **Signed** (Matt, 2026-11-17: "Finish the missing pieces that went unfinished" (of Circles and Files spaces,
/// released in 0.9.2)). Who wrote an entry was the relay's word, and nothing in the sealed entry tied it to its
/// space or its place, so a relay could have put a moderator's name on a `del`, played an old entry again or moved one.
/// Now each carries, beside what it says and in the same sealed body, `g`: the space's relay name (`sp`), the number of
/// the last entry its author had read (`pr`), the roster revision they held (`rv`) and their public key (`k`); and
/// `gs`, their signature over all of it ([sign], [check]). 0.9.2 reads such an entry as it reads any (it ignores the
/// two fields), and its own entries, unsigned, are still read, as [OpTrust.unsigned].
///
/// **A roster** (`roster`): the space's roster as its owner or an admin signed it (lib/voice/roles.dart), put in the
/// log by the first device to write under a newer one, so every device judges each entry by the roster its author
/// wrote under, from the log itself ([FilesList.read]).
class FileOp {
  FileOp._();

  // What each kind of entry says, before it is signed ([sign]) and sealed ([seal]).
  static Map<String, Object?> _op(core.FileOpKind kind, String target, [String? value]) =>
      jsonDecode(core.fileOperation(kind: kind, target: target, value: value)!) as Map<String, Object?>;

  static Map<String, Object?> add(SpaceFile f) => _op(core.FileOpKind.add, f.encoded());
  static Map<String, Object?> rename(String id, String name) => _op(core.FileOpKind.rename, id, name);
  static Map<String, Object?> move(String id, String? folder) => _op(core.FileOpKind.move, id, folder);
  static Map<String, Object?> delete(String id) => _op(core.FileOpKind.delete, id);
  static Map<String, Object?> folder(String name) => _op(core.FileOpKind.folder, name);
  static Map<String, Object?> unfolder(String name) => _op(core.FileOpKind.unfolder, name);
  static Map<String, Object?> moveFolder(String from, String? to) => _op(core.FileOpKind.moveFolder, from, to);
  static Map<String, Object?> roster(Map<String, Object?> signedRoster) => _op(core.FileOpKind.roster, jsonEncode(signedRoster));

  /// What an entry's signature covers starts with these words.
  static const signedWords = 'ghost-files op v2|';

  /// [op] signed by the holder of [publicKey] (with [sign]): for the space the relay calls [space], written after
  /// entry [prev], whose sealed bytes hash to [prevHash] ([sealedHash]; empty where this device doesn't know it), under
  /// roster revision [rv].
  ///
  /// `pr` alone is a number the relay hands out, so a relay could have shown different devices different entries
  /// before it, or put one in ahead of it and numbered the rest again; `ph` ties the entry to the very bytes before it.
  static Future<Map<String, Object?>> sign(Map<String, Object?> op, {required String space, required int prev, String prevHash = '', required int rv, required Uint8List publicKey, required Future<Uint8List> Function(List<int>) sign}) async {
    final job = core.fileOpWords(entry: jsonEncode(op), room: space, after: prev, hash: prevHash, revision: rv, key: publicKey);
    final sig = await sign(job.words);
    return jsonDecode(core.fileSigned(job.unsigned, sig)!) as Map<String, Object?>;
  }

  /// How far [op], at [seq] in the log of the space the relay calls [space] and written by [by] as the relay says, is
  /// believed, and the roster revision it says it was written under.
  static ({OpTrust trust, int? rv}) check(Map<String, Object?> op, {required String space, required int seq, required String by}) {
    final result = core.fileBelief(space, (entry: jsonEncode(op), seq: seq, by: by));
    return (trust: OpTrust.values[result.trust], rv: result.revision);
  }

  /// What names a sealed entry for the one after it (`g.ph`): the first 16 bytes of its SHA-256, in hex.
  static String sealedHash(List<int> sealed) => core.fileSealedName(sealed is Uint8List ? sealed : Uint8List.fromList(sealed));

  /// [op] sealed with the space's files key, as the relay keeps it; and one opened again, null where the key is not
  /// the one or what is inside isn't an entry.
  static Uint8List seal(Uint8List filesKey, Map<String, Object?> op) => NetCrypto.seal(filesKey, utf8.encode(jsonEncode(op)));

  static Map<String, Object?>? open(Uint8List filesKey, List<int> sealed) => read(NetCrypto.open(filesKey, sealed));

  /// The entry [clear] is, once opened; null for none, or where it isn't one.
  static Map<String, Object?>? read(Uint8List? clear) {
    final text = core.fileClear(clear);
    return text == null ? null : jsonDecode(text) as Map<String, Object?>;
  }
}

/// The room's roster or, for a room without one, its owner.
sealed class FilesRules {
  const FilesRules();

  String? get ownerId => null;
  Roster? get roster => null;
  String? get encoded => roster == null ? null : jsonEncode(roster!.toJson());

  bool mayAdd(String by) => core.filesPermits(id: ownerId, roster: encoded, by: by);
  bool mayChange(String by, SpaceFile file) => core.filesPermits(id: ownerId, roster: encoded, by: by, adder: file.by);
  bool mayFolder(String by) => mayAdd(by);
}

class OwnerRules extends FilesRules {
  const OwnerRules(this.ownerId);
  @override
  final String? ownerId;
}

class RosterRules extends FilesRules {
  const RosterRules(this.roster);
  @override
  final Roster roster;
}

/// A space's visible files and folders, in the order given by the core.
class FilesList {
  FilesList._(this.files, this.folders, this.rosterVersion);
  FilesList.empty() : this._(const {}, const {}, 0);

  /// Apply one batch. Moving a file retains its thumbnail and all its other bytes.
  FilesList changed(core.FileChanges change, List<LoggedOp> log) {
    // A metadata refresh alone must not redraw the list.
    final update = core.filesListUpdate((
      after: change.after, entries: log.length, files: files.length, folders: folders.length,
      rows: change.rows.length, removed: change.removed.length, added: change.folders.length,
      lost: change.lost.length, revision: change.revision, previous: rosterVersion,
    ));
    if (update.unchanged) return this;
    final next = update.reset ? <String, SpaceFile>{} : {...files};
    for (final id in change.removed) {
      next.remove(id);
    }
    for (final row in change.rows) {
      final added = log[row.entry];
      final read = added._read;
      final file = read.bare ? read.whole(added) : read.file ?? read.whole(added);
      if (file != null) next[row.id] = file.copyWith(name: row.name, folder: row.folder, clearFolder: row.folder == null);
    }
    if (update.trim) {
      for (final entry in log) {
        entry._read.letGo(next);
      }
    }
    final paths = (update.reset ? <String>{} : {...folders})..removeAll(change.lost)..addAll(change.folders);
    return FilesList._(next, paths, change.revision);
  }

  /// By id, in the order they were added.
  final Map<String, SpaceFile> files;

  /// Folders, by path: those made, with those files are in and every folder those are in besides.
  final Set<String> folders;

  /// The folders right inside [parent] (null for the top), by path, in order of their names.
  List<String> subfolders(String? parent) => core.filesSubfolders(folders.toList(), parent);

  Iterable<SpaceFile> filesIn(String? folder) sync* {
    final rows = files.values.toList();
    for (final i in core.filesDirect([for (final f in rows) f.folder], folder)) {
      yield rows[i];
    }
  }

  Iterable<SpaceFile> filesUnder(String path) sync* {
    final rows = files.values.toList();
    final order = core.filesUnder(folders: [for (final f in rows) f.folder], path: path, directories: false);
    for (final i in order) {
      yield rows[i];
    }
  }

  /// The folders inside [path], at any depth (not [path] itself).
  Iterable<String> foldersUnder(String path) sync* {
    final rows = folders.toList();
    for (final i in core.filesUnder(folders: rows, path: path, directories: true)) {
      yield rows[i];
    }
  }

  /// The newest roster revision the log holds.
  final int rosterVersion;

  /// Show an already opened log under today's roster, including while offline.
  static FilesList read(List<LoggedOp> log, FilesRules rules, {String? owner, int? strictAfter}) {
    if (log.isEmpty) return FilesList.empty();
    final change = core.filesReplay(
      entries: [for (final entry in log) entry.inCore],
      owner: owner ?? rules.roster?.owner ?? '',
      id: rules.ownerId,
      roster: rules.encoded,
      strict: strictAfter,
    );
    return FilesList.empty().changed(change!, log);
  }

  /// The plain size of every file listed, in bytes.
  late final core.FileTotals _totals = core.filesTotals(
    [for (final file in files.values) (folder: file.folder, size: file.size)], folders.toList(),
  );

  int get bytes => _totals.bytes;

  late final _counts = {for (final entry in _totals.counts) entry.path: (entry.files, entry.folders)};

  (int, int) countsUnder(String path) => _counts[path] ?? (0, 0);
}

enum FilesSort {
  newest('Newest'),
  oldest('Oldest'),
  name('Name'),
  size('Size'),
  type('Type');

  const FilesSort(this.label);
  final String label;

  /// The sort called [name], as a choice is kept; newest for none or one unknown.
  static FilesSort of(String? name) => values[core.fileSortIndex(name)];

  /// [files] in this order: size is biggest first, type is by kind, and names settle a tie in either.
  List<SpaceFile> apply(Iterable<SpaceFile> files) {
    final list = files.toList();
    final indexes = core.filesOrder(
      [for (final f in list) (name: f.name, mime: f.mime, size: f.size, at: f.at)],
      this.name,
    );
    return [for (final index in indexes) list[index]];
  }
}
