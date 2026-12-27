import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ghost_messaging/discord_clone/archive.dart';
import 'package:ghost_messaging/files/files_model.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/file_seal.dart';
import 'package:ghost_messaging/voice/voice.dart';

import 'chunk_seal.dart';

/// A file store for the Discord archive's tests: each file sealed as the app seals a chat's file (FileSeal, its own
/// key and prefix), kept by store and id as the relay would keep the sealed blob, and opened again to read. [relay]
/// is what the relay would hold, for a test to see it holds nothing readable.
class SealingArchiveFiles implements ArchiveFiles {
  final Map<String, Map<String, Uint8List>> relay = {};
  int puts = 0;

  /// Where set, a put whose name has it fails (a file that couldn't be sent).
  String? failOn;

  @override
  Future<SpaceFile> put(VoiceChannel store, String name, String mime, Uint8List bytes, {required String byName}) async {
    if (failOn != null && name.contains(failOn!)) throw StateError('The relay turned it down.');
    final key = NetCrypto.randomBytes(32), prefix = NetCrypto.randomBytes(8), id = NetCrypto.hex(NetCrypto.randomBytes(16));
    final n = FileSeal.chunks(bytes.length);
    final out = BytesBuilder(copy: false);
    for (var i = 0; i < n; i++) {
      final start = i * FileSeal.chunk;
      final end = (start + FileSeal.chunk).clamp(0, bytes.length);
      out.add(sealChunk(key, prefix, id, i, i == n - 1, bytes.sublist(start, end)));
    }
    (relay[store.seed] ??= {})[id] = out.toBytes();
    puts++;
    return SpaceFile(id: id, name: name, size: bytes.length, mime: mime, sha: NetCrypto.hex(NetCrypto.sha256(bytes)), key: key, prefix: prefix, by: store.owner, byName: byName, at: DateTime.now().millisecondsSinceEpoch);
  }

  @override
  Future<SpaceFile> putFile(VoiceChannel store, String path, String name, String mime, {required String byName}) async =>
      put(store, name, mime, await File(path).readAsBytes(), byName: byName);

  @override
  Future<Uint8List> get(VoiceChannel store, SpaceFile f) async {
    final sealed = relay[store.seed]?[f.id];
    if (sealed == null) throw StateError('No such file.');
    final n = FileSeal.chunks(f.size);
    final out = BytesBuilder(copy: false);
    for (var i = 0; i < n; i++) {
      final start = FileSeal.sealedOffset(i);
      final end = (start + FileSeal.chunk + FileSeal.tag).clamp(0, sealed.length);
      final plain = openChunk(f.key, f.prefix, f.id, i, i == n - 1, sealed.sublist(start, end));
      if (plain == null) throw StateError('A chunk didn\'t open.');
      out.add(plain);
    }
    return out.toBytes();
  }
}

/// Synthetic v1 inputs to exercise the reader without a Discord helper.
extension ArchivedFileExample on ArchivedFile {
  Map<String, Object?> toJson() => {'n': name, if (size > 0) 'z': size, if (mime.isNotEmpty) 'm': mime, if (width > 0) 'w': width, if (height > 0) 'h': height, if (file != null) 'f': file!.toJson()};
}

extension ArchivedReplyExample on ArchivedReply {
  Map<String, Object?> toJson() => {'i': id, if (from.isNotEmpty) 'u': from, if (name.isNotEmpty) 'n': name, if (text.isNotEmpty) 'x': text};
}

extension ArchivedMessageExample on ArchivedMessage {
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
}

extension ArchivedPersonExample on ArchivedPerson {
  Map<String, Object?> toJson() => {'n': name, if (handle.isNotEmpty) 'h': handle, if (bot) 'b': 1, if (face != null) 'f': face!.toJson()};
}

extension ArchiveSpaceExample on ArchiveSpace {
  Map<String, Object?> toJson() => {'ch': channel, 'n': count, 'c': [for (final f in chunks) f.toJson()], if (topic.isNotEmpty) 'tp': topic};
}

extension ArchiveIndexExample on ArchiveIndex {
  Map<String, Object?> toJson() => {
        'v': 1,
        'g': server,
        'fr': ?from,
        'to': ?to,
        'at': at,
        'sp': {for (final e in spaces.entries) e.key: e.value.toJson()},
        'pp': {for (final e in people.entries) e.key: e.value.toJson()},
      };
}

/// Build a fixture from messages already in the archive format. The core does the ordering and encoding.
class ArchiveWriter {
  ArchiveWriter({required this.files, required this.store, required this.index, required this.byName});
  final ArchiveFiles files;
  final _chunkSize = core.cloneChunkSize();
  final VoiceChannel store;
  final ArchiveIndex index;
  final String byName;
  final Map<String, List<ArchivedMessage>> _waiting = {};

  /// [m], in [seed]'s space (whose Discord channel is [channel]). A chunk is sorted by time as it is sealed.
  Future<void> add(String seed, String channel, ArchivedMessage m) async {
    final s = index.spaces.putIfAbsent(seed, () => ArchiveSpace(channel: channel));
    s.count++;
    final w = _waiting.putIfAbsent(seed, () => []);
    w.add(m);
    if (w.length >= _chunkSize) await _flush(seed);
  }

  Future<void> _flush(String seed) async {
    final w = _waiting[seed];
    if (w == null || w.isEmpty) return;
    final s = index.spaces[seed]!;
    final body = (await core.cloneChunk(utf8.encode(jsonEncode({'v': 1, 'm': [for (final m in w) m.toJson()]}))))!;
    final f = await files.put(store, 'discord-${s.chunks.length}.json', 'application/json', utf8.encode(body), byName: byName);
    s.chunks.add(f);
    _starts[f.id] = (((jsonDecode(body) as Map)['m'] as List).first as Map)['t'] as int;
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
      final order = core.oldestFirst([for (final f in s.chunks) _starts[f.id] ?? 0]);
      final sorted = [for (final i in order) s.chunks[i]];
      s.chunks
        ..clear()
        ..addAll(sorted);
    }
    final body = utf8.encode(core.cloneIndex(jsonEncode(index.toJson()))!);
    return files.put(store, 'discord-index.json', 'application/json', Uint8List.fromList(body), byName: byName);
  }
}
