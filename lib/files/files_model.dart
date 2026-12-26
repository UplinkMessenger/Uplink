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

  /// The same file under another name or in another folder ([clearFolder]: at the top).
  SpaceFile copyWith({String? name, String? folder, bool clearFolder = false}) => SpaceFile(
        id: id,
        name: name ?? this.name,
        size: size,
        mime: mime,
        sha: sha,
        key: key,
        prefix: prefix,
        by: by,
        byName: byName,
        at: at,
        chunk: chunk,
        folder: clearFolder ? null : (folder ?? this.folder),
        thumb: thumb,
        width: width,
        height: height,
        verified: verified,
      );

  /// The same file with no small picture: a message in a space's chat that would not go in one packet with it
  /// (HangoutRoom.fitted).
  SpaceFile withoutThumb() => _withThumb(null);
  SpaceFile _withThumb(Uint8List? thumb) =>
      SpaceFile(id: id, name: name, size: size, mime: mime, sha: sha, key: key, prefix: prefix, by: by, byName: byName, at: at, chunk: chunk, folder: folder, thumb: thumb, width: width, height: height, verified: verified);

  /// What the log's `add` carries (the [by] is the relay's, so it is not in here).
  Map<String, Object?> toJson() => {
        'id': id,
        'n': name,
        'z': size,
        'm': mime,
        'h': sha,
        'k': base64Encode(key),
        'p': base64Encode(prefix),
        if (chunk != 256 * 1024) 'c': chunk,
        'u': byName,
        'at': at,
        if (folder != null) 'd': folder,
        if (thumb != null) 'th': base64Encode(thumb!),
        if (width > 0) 'w': width,
        if (height > 0) 'ht': height,
      };

  /// How many times a file was read from what an entry says ([fromJson]), for a test that counts them; only where asserts
  /// run.
  @visibleForTesting
  static int reads = 0;

  /// The file a log's `add` describes, added by [by] (the relay's word) and at [at] where it doesn't say; null where
  /// anything in it doesn't hold.
  static SpaceFile? fromJson(Object? j, {required String by, int? at, bool verified = false}) {
    assert(++reads > 0);
    if (j is! Map) return null;
    try {
      final id = j['id'] as String;
      if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(id)) return null;
      final key = base64Decode(j['k'] as String);
      final prefix = base64Decode(j['p'] as String);
      if (key.length != 32 || prefix.length != 8) return null;
      final name = cleanName(j['n'] as String);
      if (name.isEmpty) return null;
      // What any member writes is checked before it is believed: a chunk size of 0, a negative one or one of gigabytes
      // (which would have the whole file held in memory before anything opens), a size past what the relay keeps, a
      // picture claiming to be 30000 px across. One that fails is no file.
      final size = (j['z'] as num).toInt();
      final chunk = (j['c'] as num?)?.toInt() ?? 256 * 1024;
      if (size < 0 || size > maxSize) return null;
      if (chunk < 4096 || chunk > 4 << 20 || chunk & (chunk - 1) != 0) return null;
      final sha = j['h'] is String ? j['h'] as String : '';
      if (sha.isNotEmpty && !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) return null;
      final w = (j['w'] as num?)?.toInt() ?? 0, h = (j['ht'] as num?)?.toInt() ?? 0;
      final thumb = j['th'] is String ? base64Decode(j['th'] as String) : null;
      return SpaceFile(
        id: id,
        name: name,
        size: size,
        mime: j['m'] is String ? j['m'] as String : FileKind.mimeOf(name),
        sha: sha,
        key: key,
        prefix: prefix,
        chunk: chunk,
        by: by,
        byName: j['u'] is String ? j['u'] as String : '',
        at: (j['at'] as num?)?.toInt() ?? at ?? 0,
        folder: cleanFolder(j['d']),
        // A small picture only: one bigger than a thumbnail is is left out (the file still lists, with its mark).
        thumb: thumb != null && thumb.length <= maxThumb ? thumb : null,
        width: w >= 0 && w <= 16384 ? w : 0,
        height: h >= 0 && h <= 16384 ? h : 0,
        verified: verified,
      );
    } catch (_) {
      return null;
    }
  }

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
  static List<String> folderNames(String? path) => path == null || path.isEmpty ? const [] : path.split('/');

  /// The folder [path] is in; null for one at the top.
  static String? folderParent(String path) {
    final i = path.lastIndexOf('/');
    return i < 0 ? null : path.substring(0, i);
  }

  /// [path]'s own name, its last.
  static String folderName(String path) => path.substring(path.lastIndexOf('/') + 1);

  /// [path] with every folder it is in, from the top down: "a/b/c" is "a", "a/b" and "a/b/c".
  static List<String> folderLine(String path) {
    final names = folderNames(path);
    return [for (var i = 1; i <= names.length; i++) names.take(i).join('/')];
  }

  /// Whether [folder] is [path] or anywhere inside it.
  static bool inFolder(String? folder, String path) => folder != null && (folder == path || folder.startsWith('$path/'));

  /// The folder [name] (which may be a path itself) in [parent] (null for the top), cleaned.
  static String? joinFolder(String? parent, String name) => cleanFolder(parent == null ? name : '$parent/$name');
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
  unsigned('u'),
  signed('s'),
  moved('m'),
  bad('x'),
  unchecked('?');

  const OpTrust(this.wire);

  /// Its letter in the log kept on disk; a letter this build doesn't know reads as [unchecked].
  final String wire;
  static OpTrust of(Object? wire) => values.where((t) => t.wire == wire).firstOrNull ?? unchecked;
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

  /// As kept on this device between runs, with how far it was believed.
  Map<String, Object?> toJson() => {'s': seq, 'by': by, 'at': at, 'op': op, 'tr': trust.wire, 'rv': ?rv, 'rr': ?relayRv, 'sh': ?sh, if (cas) 'c': 1};
  static LoggedOp? fromJson(Object? j) {
    if (j is! Map || j['s'] is! int || j['by'] is! String) return null;
    final op = (j['op'] as Map?)?.cast<String, Object?>();
    // Kept by 0.9.2 (no 'tr'): an entry with no signature is what it was then; one with a signature is checked.
    final trust = j['tr'] == null ? (op != null && (op.containsKey('gs') || op.containsKey('g')) ? OpTrust.unchecked : OpTrust.unsigned) : OpTrust.of(j['tr']);
    return LoggedOp(
      seq: j['s'] as int,
      by: j['by'] as String,
      at: (j['at'] as num?)?.toInt() ?? 0,
      op: op,
      trust: trust,
      rv: (j['rv'] as num?)?.toInt(),
      relayRv: (j['rr'] as num?)?.toInt(),
      sh: j['sh'] is String ? j['sh'] as String : null,
      cas: j['c'] == 1,
    );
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
  while (out.length < log.length) {
    final lot = <core.FileOpCheck>[];
    var bytes = 0;
    while (lot.length < 256 && bytes < 512 << 10 && out.length + lot.length < log.length) {
      final e = log[out.length + lot.length];
      final entry = jsonEncode(e.op);
      lot.add((entry: entry, seq: e.seq, by: e.by));
      bytes += entry.length;
    }
    for (final result in await core.fileBeliefs(space, lot)) {
      out.add(log[out.length]._believed((trust: OpTrust.values[result.trust], rv: result.revision)));
    }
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
  static Map<String, Object?> add(SpaceFile f) => {'t': 'add', 'f': f.toJson()};
  static Map<String, Object?> rename(String id, String name) => {'t': 'ren', 'id': id, 'n': name};
  static Map<String, Object?> move(String id, String? folder) => {'t': 'mv', 'id': id, 'd': folder};
  static Map<String, Object?> delete(String id) => {'t': 'del', 'id': id};
  static Map<String, Object?> folder(String name) => {'t': 'dir', 'd': name};
  static Map<String, Object?> unfolder(String name) => {'t': 'rmdir', 'd': name};
  static Map<String, Object?> moveFolder(String from, String? to) => {'t': 'mvdir', 'd': from, 'to': to};
  static Map<String, Object?> roster(Map<String, Object?> signedRoster) => {'t': 'roster', 'r': signedRoster};

  /// What an entry's signature covers starts with these words.
  static const signedWords = 'ghost-files op v2|';

  /// [op] signed by the holder of [publicKey] (with [sign]): for the space the relay calls [space], written after
  /// entry [prev], whose sealed bytes hash to [prevHash] ([sealedHash]; empty where this device doesn't know it), under
  /// roster revision [rv].
  ///
  /// `pr` alone is a number the relay hands out, so a relay could have shown different devices different entries
  /// before it, or put one in ahead of it and numbered the rest again; `ph` ties the entry to the very bytes before it.
  static Future<Map<String, Object?>> sign(Map<String, Object?> op, {required String space, required int prev, String prevHash = '', required int rv, required Uint8List publicKey, required Future<Uint8List> Function(List<int>) sign}) async {
    final job = core.fileOpWords(entry: jsonEncode({...op}..remove('gs')), room: space, after: prev, hash: prevHash, revision: rv, key: publicKey);
    final sig = await sign(job.words);
    return {...jsonDecode(job.unsigned) as Map<String, Object?>, 'gs': base64Encode(sig)};
  }

  /// How far [op], at [seq] in the log of the space the relay calls [space] and written by [by] as the relay says, is
  /// believed, and the roster revision it says it was written under.
  static ({OpTrust trust, int? rv}) check(Map<String, Object?> op, {required String space, required int seq, required String by}) {
    final result = core.fileBelief(space, (entry: jsonEncode(op), seq: seq, by: by));
    return (trust: OpTrust.values[result.trust], rv: result.revision);
  }

  /// What names a sealed entry for the one after it (`g.ph`): the first 16 bytes of its SHA-256, in hex.
  static String sealedHash(List<int> sealed) => NetCrypto.hex(NetCrypto.sha256(sealed).sublist(0, 16));

  /// [op] sealed with the space's files key, as the relay keeps it; and one opened again, null where the key is not
  /// the one or what is inside isn't an entry.
  static Uint8List seal(Uint8List filesKey, Map<String, Object?> op) => NetCrypto.seal(filesKey, utf8.encode(jsonEncode(op)));

  static Map<String, Object?>? open(Uint8List filesKey, List<int> sealed) => read(NetCrypto.open(filesKey, sealed));

  /// The entry [clear] is, once opened; null for none, or where it isn't one.
  static Map<String, Object?>? read(Uint8List? clear) {
    if (clear == null) return null;
    try {
      return (jsonDecode(utf8.decode(clear)) as Map).cast<String, Object?>();
    } catch (_) {
      return null;
    }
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
    final sameLog = change.after > 0 || (log.isEmpty && files.isEmpty && folders.isEmpty);
    if (sameLog && change.rows.isEmpty && change.removed.isEmpty && change.folders.isEmpty && change.lost.isEmpty && change.revision == rosterVersion) {
      return this;
    }
    final next = change.after == 0 ? <String, SpaceFile>{} : {...files};
    for (final id in change.removed) {
      next.remove(id);
    }
    for (final row in change.rows) {
      final added = log[row.entry];
      final read = added._read;
      final file = read.bare ? read.whole(added) : read.file ?? read.whole(added);
      if (file != null) next[row.id] = file.copyWith(name: row.name, folder: row.folder, clearFolder: row.folder == null);
    }
    if (change.after == 0 || change.removed.isNotEmpty) {
      for (final entry in log) {
        entry._read.letGo(next);
      }
    }
    final paths = (change.after == 0 ? <String>{} : {...folders})..removeAll(change.lost)..addAll(change.folders);
    return FilesList._(next, paths, change.revision);
  }

  /// By id, in the order they were added.
  final Map<String, SpaceFile> files;

  /// Folders, by path: those made, with those files are in and every folder those are in besides.
  final Set<String> folders;

  /// The folders right inside [parent] (null for the top), by path, in order of their names.
  List<String> subfolders(String? parent) =>
      [for (final f in folders) if (SpaceFile.folderParent(f) == parent) f]..sort((a, b) => SpaceFile.folderName(a).toLowerCase().compareTo(SpaceFile.folderName(b).toLowerCase()));

  /// The files right in [folder] (null for the top); and those anywhere inside [path].
  Iterable<SpaceFile> filesIn(String? folder) => files.values.where((f) => f.folder == folder);
  Iterable<SpaceFile> filesUnder(String path) => files.values.where((f) => SpaceFile.inFolder(f.folder, path));

  /// The folders inside [path], at any depth (not [path] itself).
  Iterable<String> foldersUnder(String path) => folders.where((f) => f != path && SpaceFile.inFolder(f, path));

  /// The newest roster revision the log holds.
  final int rosterVersion;

  /// Show an already opened log under today's roster, including while offline.
  static FilesList read(List<LoggedOp> log, FilesRules rules, {String? owner, int? strictAfter}) {
    if (log.isEmpty) return FilesList.empty();
    final change = core.filesReplay(
      entries: [for (final entry in log) jsonEncode(entry.toJson())],
      owner: owner ?? rules.roster?.owner ?? '',
      id: rules.ownerId,
      roster: rules.encoded,
      strict: strictAfter,
    );
    return FilesList.empty().changed(change!, log);
  }

  /// The plain size of every file listed, in bytes.
  late final int bytes = files.values.fold<int>(0, (n, f) => n + f.size);

  // This list is a snapshot. Count each descendant once for each of
  // its ancestors, shared by every list and grid rebuild.
  late final Map<String, (int, int)> _counts = _countContents();

  (int, int) countsUnder(String path) => _counts[path] ?? (0, 0);

  Map<String, (int, int)> _countContents() {
    final counts = <String, (int, int)>{};
    void add(String? path, int files, int folders) {
      while (path != null) {
        final (n, m) = counts[path] ?? (0, 0);
        counts[path] = (n + files, m + folders);
        path = SpaceFile.folderParent(path);
      }
    }

    for (final f in files.values) {
      add(f.folder, 1, 0);
    }
    for (final path in folders) {
      add(SpaceFile.folderParent(path), 0, 1);
    }
    return counts;
  }
}

/// How a space's files are listed.
enum FilesSort {
  newest('Newest'),
  oldest('Oldest'),
  name('Name'),
  size('Size'),
  type('Type');

  const FilesSort(this.label);
  final String label;

  /// The sort called [name], as a choice is kept; newest for none or one unknown.
  static FilesSort of(String? name) => values.where((s) => s.name == name).firstOrNull ?? newest;

  /// [files] in this order: size is biggest first, type is by kind, and names settle a tie in either.
  List<SpaceFile> apply(Iterable<SpaceFile> files) {
    final list = files.toList();
    int byName(SpaceFile a, SpaceFile b) => a.name.toLowerCase().compareTo(b.name.toLowerCase());
    switch (this) {
      case newest:
        list.sort((a, b) => b.at.compareTo(a.at));
      case oldest:
        list.sort((a, b) => a.at.compareTo(b.at));
      case name:
        list.sort(byName);
      case size:
        list.sort((a, b) => b.size != a.size ? b.size.compareTo(a.size) : byName(a, b));
      case type:
        list.sort((a, b) => a.kind.index != b.kind.index ? a.kind.index.compareTo(b.kind.index) : byName(a, b));
    }
    return list;
  }
}
