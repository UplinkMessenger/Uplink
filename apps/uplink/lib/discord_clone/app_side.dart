/// The Discord cloner's ends in the app: the Discord helper as the app runs it (lib/inbox/account_helper.dart), the
/// app's circles, and its file store. A test puts stand-ins for these in their place (cloner.dart's interfaces).
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../circles/circles.dart';
import '../files/files_store.dart';
import '../inbox/account_helper.dart';
import '../inbox/inbox.dart';
import '../me/me.dart';
import '../ui/circles/circle_picture.dart' show circlePictureOf;
import '../voice/channels.dart';
import '../files/chat_uploads.dart' show OutgoingFile;
import '../voice/voice.dart';
import 'archive.dart';
import 'cloner.dart';

/// The app's Discord connection, as the cloner asks it; null where this build has none (a browser, the App Store's).
AccountHelper? appDiscord() {
  final n = kIsWeb ? null : Inbox.instance.named('discord');
  return n is AccountHelper ? n : null;
}

class AppCloneHelper implements CloneHelper {
  AppCloneHelper(this.discord);
  final AccountHelper discord;

  @override
  bool get ready => discord.state == InboxState.ready;

  @override
  List<({String id, String name, String? icon})> get servers => [for (final w in discord.workspaces) (id: w.id, name: w.name, icon: w.icon)];

  @override
  Future<Map<String, Object?>> layout(String server) async {
    final r = await discord.askForClone('clone_layout', {'team': server});
    if (r is! Map) throw StateError('Discord said nothing of that server.');
    return r.cast<String, Object?>();
  }

  @override
  Future<({List<Map<String, Object?>> messages, bool more, String next})> page(String chat, {int? after, int? before, String? cursor}) async {
    // A page that waited out Discord's limits past the request's time is asked for again, twice at most.
    for (var tries = 0;; tries++) {
      try {
        final r = await discord.askForClone('clone_messages', {'chat': chat, 'after_ts': ?after, 'before_ts': ?before, if (cursor != null && cursor.isNotEmpty) 'before': cursor});
        final m = r is Map ? r : const {};
        return (
          messages: [for (final x in (m['messages'] is List ? m['messages'] as List : const [])) if (x is Map) x.cast<String, Object?>()],
          more: m['more'] == true,
          next: '${m['next'] ?? ''}',
        );
      } on StateError catch (e) {
        if (tries >= 2 || !e.message.contains('too long')) rethrow;
      }
    }
  }

  @override
  Future<void> download(Map<String, Object?> pointer, String path) async {
    await discord.askForClone('download', {'pointer': pointer, 'path': path});
  }

  @override
  Stream<Map<String, Object?>> get waits => discord.cloneHeard;
}

class AppCloneCircles implements CloneCircles {
  const AppCloneCircles();

  @override
  Future<Circle?> make({required String name, String? picture, required List<CircleSpace> spaces, required Map<String, Object?> extra}) =>
      Circles.instance.make(name: name, picture: picture, spaces: spaces, extra: extra);

  @override
  Future<bool> setPlugin(Circle c, String id, {required bool on, Map<String, Object?> choices = const {}}) => Circles.instance.setPlugin(c, id, on: on, choices: choices);

  /// The topic as the space's description: its chat held open while it is said (only the owner and admins may).
  @override
  Future<bool> setTopic(Circle c, CircleSpace space, String topic) async {
    final ch = (Circles.instance.bySeed(c.seed) ?? c).channelOf(space);
    final room = await Voice.instance.hold(ch);
    try {
      return room != null && await room.setAbout(topic);
    } finally {
      await Voice.instance.release(ch);
    }
  }

  @override
  Future<String?> pictureOf(Uint8List bytes) => circlePictureOf(bytes);

  @override
  String get myName => Me.instance.shownName;
}

/// The archive's files in the app's own file store: each sealed and put on the relay as a chat's file is
/// (FilesStore.uploadForChat), and brought down to read.
class AppArchiveFiles implements ArchiveFiles {
  const AppArchiveFiles();

  static int _made = 0;

  @override
  Future<SpaceFile> put(VoiceChannel store, String name, String mime, Uint8List bytes, {required String byName}) async {
    final dir = await Directory('${Directory.systemTemp.path}/uplink-discord-archive').create(recursive: true);
    final f = File('${dir.path}/${DateTime.now().microsecondsSinceEpoch}-${++_made}-$name');
    await f.writeAsBytes(bytes, flush: true);
    return _up(store, f.path, name, mime, bytes.length, byName, owned: true);
  }

  @override
  Future<SpaceFile> putFile(VoiceChannel store, String path, String name, String mime, {required String byName}) async {
    // The cloner deletes its own copy once this is done, so the store is given one of its own.
    final dir = await Directory('${Directory.systemTemp.path}/uplink-discord-archive').create(recursive: true);
    final copy = await File(path).copy('${dir.path}/${DateTime.now().microsecondsSinceEpoch}-${++_made}-${name.replaceAll(RegExp(r'[/\\:]'), '_')}');
    return _up(store, copy.path, name, mime, await copy.length(), byName, owned: true);
  }

  Future<SpaceFile> _up(VoiceChannel store, String path, String name, String mime, int size, String byName, {required bool owned}) =>
      FilesStore.instance.uploadForChat(store, OutgoingFile(path: path, name: name, size: size, mime: mime, owned: owned), byName: byName, thumbMost: 0, moved: () {});

  @override
  Future<Uint8List> get(VoiceChannel store, SpaceFile f) async {
    if (kIsWeb) throw UnsupportedError('Open the archive in the Uplink app to read it.');
    return File(await FilesStore.instance.fetch(store, f)).readAsBytes();
  }
}

/// Each circle's archive reader, made once: what the space's row and its view read.
final Map<String, ArchiveReader> _readers = {};

/// [c]'s archive, where it has one.
ArchiveReader? archiveReaderOf(Circle c, {ArchiveFiles files = const AppArchiveFiles()}) {
  final a = archiveOf(c);
  if (a == null) return null;
  final key = '${c.seed}/${a.index.id}';
  return _readers[key] ??= ArchiveReader(files: files, store: archiveStoreOf(c, a.seed), indexFile: a.index, by: c.manifest.ownerId);
}

/// Forgets the readers made (a test's).
@visibleForTesting
void forgetArchiveReaders() => _readers.clear();
