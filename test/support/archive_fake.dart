import 'dart:io';
import 'dart:typed_data';

import 'package:ghost_messaging/discord_clone/archive.dart';
import 'package:ghost_messaging/files/files_model.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/file_seal.dart';
import 'package:ghost_messaging/voice/voice.dart';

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
      out.add(FileSeal.sealChunk(key, prefix, id, i, i == n - 1, bytes.sublist(start, end)));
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
      final plain = FileSeal.openChunk(f.key, f.prefix, f.id, i, i == n - 1, sealed.sublist(start, end));
      if (plain == null) throw StateError('A chunk didn\'t open.');
      out.add(plain);
    }
    return out.toBytes();
  }
}
