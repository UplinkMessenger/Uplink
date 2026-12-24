/// A Discord server's messages, kept as a sealed, read-only archive beside the circle it was cloned into (Matt,
/// 2026-12-13: asked what to do with chat older than the month a space keeps, he chose "A Discord archive").
///
/// - **Where.** One file store on the relay for the whole circle's archive (services/relay/lib/files.dart), so it costs one of
///   the stores a hub name may make: [archiveStoreOf], from a seed of its own kept in the circle's signed page among
///   the cloner's choices (`pl.discordcloner.s`). Every member holds the manifest, so every member can open it. The
///   relay keeps a store until it goes ninety days unopened; each look at the archive opens it again.
/// - **What.** Each channel's messages as JSON in chunks of [archiveChunk], oldest first, each chunk a file of the
///   store (sealed as every file there is: its own key, held in the index), and one index naming each space's chunks,
///   its count and its topic, and everyone who wrote ([ArchiveIndex]). The index's own entry is in the manifest
///   (`pl.discordcloner.ix`): no message is.
/// - **Files.** Pictures and files, and writers' faces, brought over where chosen are files of the same store, named
///   from the message that had them.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../circles/circle.dart';
import '../files/files_model.dart';
import '../voice/hangout.dart' show HangoutMessage, automodTextOf;
import '../voice/voice.dart';

/// The plugin's id, and the manifest's choices for it.
const discordClonerId = 'discordcloner';

/// How many messages a chunk holds.
const archiveChunk = 500;

/// The store an archive is kept in: a files space under [seed], the circle's owner's.
VoiceChannel archiveStoreOf(Circle c, String seed) => VoiceChannel(seed: seed, name: c.name, kind: SpaceKind.files, owner: c.owner, circle: c.seed);

/// What a circle says of its archive: the store's seed and the index's entry; null where it has none.
({String seed, SpaceFile index})? archiveOf(Circle c) {
  final p = c.manifest.plugins[discordClonerId];
  final seed = p?['s'];
  if (seed is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(seed)) return null;
  final ix = SpaceFile.fromJson(p?['ix'], by: c.manifest.ownerId);
  return ix == null ? null : (seed: seed, index: ix);
}

/// Where an archive's files go and come from: the app's file store, or a test's.
abstract interface class ArchiveFiles {
  /// [bytes] sealed into [store] under [name]: its entry.
  Future<SpaceFile> put(VoiceChannel store, String name, String mime, Uint8List bytes, {required String byName});

  /// A file on this device sealed into [store].
  Future<SpaceFile> putFile(VoiceChannel store, String path, String name, String mime, {required String byName});

  /// [f]'s bytes, opened.
  Future<Uint8List> get(VoiceChannel store, SpaceFile f);
}

// --- the messages -------------------------------------------------------------------------------------------------

/// One file of an archived message: what Discord said of it, and its entry in the store where it was brought over
/// ([file]; null where it was not, too big, or not chosen).
class ArchivedFile {
  const ArchivedFile({required this.name, this.size = 0, this.mime = '', this.width = 0, this.height = 0, this.file});
  final String name, mime;
  final int size, width, height;
  final SpaceFile? file;

  bool get picture => mime.startsWith('image/');

  Map<String, Object?> toJson() => {'n': name, if (size > 0) 'z': size, if (mime.isNotEmpty) 'm': mime, if (width > 0) 'w': width, if (height > 0) 'h': height, if (file != null) 'f': file!.toJson()};

  static ArchivedFile? fromJson(Object? j, {required String by}) {
    if (j is! Map || j['n'] is! String) return null;
    return ArchivedFile(name: j['n'] as String, size: _n(j['z']), mime: j['m'] is String ? j['m'] as String : '', width: _n(j['w']), height: _n(j['h']), file: SpaceFile.fromJson(j['f'], by: by));
  }
}

/// The message an archived one answers, as Discord sent it.
class ArchivedReply {
  const ArchivedReply({required this.id, this.from = '', this.name = '', this.text = ''});
  final String id, from, name, text;

  Map<String, Object?> toJson() => {'i': id, if (from.isNotEmpty) 'u': from, if (name.isNotEmpty) 'n': name, if (text.isNotEmpty) 'x': text};

  static ArchivedReply? fromJson(Object? j) {
    if (j is! Map || j['i'] is! String) return null;
    return ArchivedReply(id: j['i'] as String, from: '${j['u'] ?? ''}', name: '${j['n'] ?? ''}', text: '${j['x'] ?? ''}');
  }
}

/// One message of the archive.
class ArchivedMessage {
  const ArchivedMessage({required this.id, required this.at, required this.from, this.text = '', this.edited, this.reply, this.files = const [], this.reactions = const [], this.pinned = false, this.thread});
  final String id;

  /// When it was sent (ms), and when its words last changed.
  final int at;
  final int? edited;

  /// Its writer's Discord id: [ArchiveIndex.people] says who.
  final String from;
  final String text;
  final ArchivedReply? reply;
  final List<ArchivedFile> files;

  /// Each emoji under it, with how many gave it.
  final List<({String emoji, int count})> reactions;
  final bool pinned;

  /// The thread it was said in, by the thread's name; null for the channel itself.
  final String? thread;

  Map<String, Object?> toJson() => {
        'i': id,
        't': at,
        'u': from,
        if (text.isNotEmpty) 'x': text,
        'e': ?edited,
        if (reply != null) 'r': reply!.toJson(),
        if (files.isNotEmpty) 'f': [for (final f in files) f.toJson()],
        if (reactions.isNotEmpty) 're': [for (final r in reactions) [r.emoji, r.count]],
        if (pinned) 'p': 1,
        'th': ?thread,
      };

  static ArchivedMessage? fromJson(Object? j, {required String by}) {
    if (j is! Map || j['i'] is! String || j['t'] is! num || j['u'] is! String) return null;
    return ArchivedMessage(
      id: j['i'] as String,
      at: (j['t'] as num).toInt(),
      from: j['u'] as String,
      text: j['x'] is String ? j['x'] as String : '',
      edited: j['e'] is num ? (j['e'] as num).toInt() : null,
      reply: ArchivedReply.fromJson(j['r']),
      files: [for (final f in (j['f'] is List ? j['f'] as List : const [])) ?ArchivedFile.fromJson(f, by: by)],
      reactions: [
        for (final r in (j['re'] is List ? j['re'] as List : const []))
          if (r is List && r.length == 2 && r[0] is String && r[1] is num) (emoji: r[0] as String, count: (r[1] as num).toInt()),
      ],
      pinned: j['p'] == 1,
      thread: j['th'] is String ? j['th'] as String : null,
    );
  }

  /// As the automod reads a message (lib/voice/hangout.dart automodTextOf): its words and its files' names.
  String get automodText => automodTextOf(HangoutMessage(id: id, from: from, name: '', text: text, at: at)) + [for (final f in files) '\n${f.name}'].join();
}

/// Someone who wrote in the archive: their Discord name and username, whether a bot, and their face where it was
/// brought over.
class ArchivedPerson {
  const ArchivedPerson({required this.id, required this.name, this.handle = '', this.bot = false, this.face});
  final String id, name, handle;
  final bool bot;
  final SpaceFile? face;

  Map<String, Object?> toJson() => {'n': name, if (handle.isNotEmpty) 'h': handle, if (bot) 'b': 1, if (face != null) 'f': face!.toJson()};

  static ArchivedPerson? fromJson(String id, Object? j, {required String by}) {
    if (j is! Map || j['n'] is! String) return null;
    return ArchivedPerson(id: id, name: j['n'] as String, handle: '${j['h'] ?? ''}', bot: j['b'] == 1, face: SpaceFile.fromJson(j['f'], by: by));
  }
}

/// One space's part of the archive: its Discord channel's name, how many messages, its chunks oldest first, and its
/// topic.
class ArchiveSpace {
  ArchiveSpace({required this.channel, this.count = 0, List<SpaceFile>? chunks, this.topic = ''}) : chunks = chunks ?? [];
  final String channel;
  int count;
  final List<SpaceFile> chunks;
  String topic;

  Map<String, Object?> toJson() => {'ch': channel, 'n': count, 'c': [for (final f in chunks) f.toJson()], if (topic.isNotEmpty) 'tp': topic};

  static ArchiveSpace? fromJson(Object? j, {required String by}) {
    if (j is! Map) return null;
    return ArchiveSpace(channel: '${j['ch'] ?? ''}', count: _n(j['n']), chunks: [for (final f in (j['c'] is List ? j['c'] as List : const [])) ?SpaceFile.fromJson(f, by: by)], topic: '${j['tp'] ?? ''}');
  }
}

/// The archive's index: the server it came from, the range it holds (ms; null for no bound), when it was made, each
/// space's part by the space's seed, and everyone who wrote, by their Discord id.
class ArchiveIndex {
  ArchiveIndex({required this.server, this.from, this.to, required this.at, Map<String, ArchiveSpace>? spaces, Map<String, ArchivedPerson>? people})
      : spaces = spaces ?? {},
        people = people ?? {};
  final String server;
  final int? from, to;
  final int at;
  final Map<String, ArchiveSpace> spaces;
  final Map<String, ArchivedPerson> people;

  int get count => spaces.values.fold(0, (n, s) => n + s.count);

  Map<String, Object?> toJson() => {
        'v': 1,
        'g': server,
        'fr': ?from,
        'to': ?to,
        'at': at,
        'sp': {for (final e in spaces.entries) e.key: e.value.toJson()},
        'pp': {for (final e in people.entries) e.key: e.value.toJson()},
      };

  static ArchiveIndex? fromJson(Object? j, {required String by}) {
    if (j is! Map || j['v'] != 1) return null;
    final sp = j['sp'] is Map ? j['sp'] as Map : const {};
    final pp = j['pp'] is Map ? j['pp'] as Map : const {};
    return ArchiveIndex(
      server: '${j['g'] ?? ''}',
      from: j['fr'] is num ? (j['fr'] as num).toInt() : null,
      to: j['to'] is num ? (j['to'] as num).toInt() : null,
      at: _n(j['at']),
      spaces: {for (final e in sp.entries) '${e.key}': ?ArchiveSpace.fromJson(e.value, by: by)},
      people: {for (final e in pp.entries) '${e.key}': ?ArchivedPerson.fromJson('${e.key}', e.value, by: by)},
    );
  }
}

int _n(Object? v) => v is num ? v.toInt() : 0;

// --- writing ------------------------------------------------------------------------------------------------------

/// Writes an archive as a clone goes: each space's messages kept until a chunk is full, then sealed into the store;
/// [finish] seals what is left and the index.
class ArchiveWriter {
  ArchiveWriter({required this.files, required this.store, required this.index, required this.byName});
  final ArchiveFiles files;
  final VoiceChannel store;
  final ArchiveIndex index;
  final String byName;
  final Map<String, List<ArchivedMessage>> _waiting = {};

  /// How many files this archive has put in the store: the relay holds at most 10,000 a store.
  int filesPut = 0;

  /// [m], in [seed]'s space (whose Discord channel is [channel]). A chunk is sorted by time as it is sealed.
  Future<void> add(String seed, String channel, ArchivedMessage m) async {
    final s = index.spaces.putIfAbsent(seed, () => ArchiveSpace(channel: channel));
    s.count++;
    final w = _waiting.putIfAbsent(seed, () => []);
    w.add(m);
    if (w.length >= archiveChunk) await _flush(seed);
  }

  Future<void> _flush(String seed) async {
    final w = _waiting[seed];
    if (w == null || w.isEmpty) return;
    w.sort((a, b) => a.at.compareTo(b.at));
    final s = index.spaces[seed]!;
    final body = utf8.encode(jsonEncode({'v': 1, 'm': [for (final m in w) m.toJson()]}));
    final f = await files.put(store, 'discord-${s.chunks.length}.json', 'application/json', Uint8List.fromList(body), byName: byName);
    filesPut++;
    s.chunks.add(f);
    _starts[f.id] = w.first.at;
    w.clear();
  }

  /// When each chunk's first message was sent, by the chunk's file: a channel is read newest first, and its threads
  /// after it, so the chunks are put in order once all have come.
  final Map<String, int> _starts = {};

  /// What is left of [seed]'s space, sealed now (a channel done).
  Future<void> flush(String seed) => _flush(seed);

  /// Every space's last chunk, then the index: the index's entry, for the manifest.
  Future<SpaceFile> finish() async {
    for (final seed in [..._waiting.keys]) {
      await _flush(seed);
    }
    for (final s in index.spaces.values) {
      s.chunks.sort((a, b) => (_starts[a.id] ?? 0).compareTo(_starts[b.id] ?? 0));
    }
    final body = utf8.encode(jsonEncode(index.toJson()));
    filesPut++;
    return files.put(store, 'discord-index.json', 'application/json', Uint8List.fromList(body), byName: byName);
  }
}

// --- reading ------------------------------------------------------------------------------------------------------

/// Reads an archive: its index once, then a space's chunks one at a time, newest first, as the view pages back.
class ArchiveReader {
  ArchiveReader({required this.files, required this.store, required this.indexFile, required this.by});
  final ArchiveFiles files;
  final VoiceChannel store;
  final SpaceFile indexFile;

  /// Whose files the store's entries are said to be: the circle's owner.
  final String by;

  ArchiveIndex? _index;
  Future<ArchiveIndex?>? _loading;
  final Map<String, List<ArchivedMessage>> _chunks = {};

  /// The index, read once.
  Future<ArchiveIndex?> index() => _loading ??= () async {
        final bytes = await files.get(store, indexFile);
        return _index = ArchiveIndex.fromJson(jsonDecode(utf8.decode(bytes)), by: by);
      }();

  ArchiveIndex? get loaded => _index;

  /// How many chunks [seed]'s space has; 0 where it has none.
  int chunksOf(String seed) => _index?.spaces[seed]?.chunks.length ?? 0;

  /// The [page]th chunk of [seed]'s space counting back from the newest (0), oldest first within it; empty past the
  /// first.
  Future<List<ArchivedMessage>> page(String seed, int page) async {
    final ix = await index();
    final s = ix?.spaces[seed];
    if (s == null || page < 0 || page >= s.chunks.length) return const [];
    final f = s.chunks[s.chunks.length - 1 - page];
    final have = _chunks[f.id];
    if (have != null) return have;
    final j = jsonDecode(utf8.decode(await files.get(store, f)));
    final list = [for (final m in (j is Map && j['m'] is List ? j['m'] as List : const [])) ?ArchivedMessage.fromJson(m, by: by)]..sort((a, b) => a.at.compareTo(b.at));
    return _chunks[f.id] = list;
  }
}
