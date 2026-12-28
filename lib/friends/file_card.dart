/// Pictures and files to a friend.
/// Words to a friend go sealed by the app's routes (lib/friends/friends.dart), a packet of about 60 KB at most, so a
/// file cannot ride in one. It goes as a file in a space's chat does (FilesStore.uploadForChat): sealed on this device
/// under a key of its own, kept on the relay, and what is sent to the friend is a card: words that say where the file is
/// and carry its key. Being words, the card is kept with the conversation, copied to one's own other devices and sent
/// again after a lost connection exactly as any message is, and an app from before this shows its first line:
/// "📎 photo.jpg (1.2 MB)". How a card is written and read is the core's (native/core/src/signed/file_card.rs).
///
/// Where the files are kept: one space of files an account, "sent to friends", its seed made from the key the
/// account's devices share (as its drive's is, lib/files/drive.dart), so each of them finds the same one. The card
/// carries that seed, since the relay gives a file only to whoever has its space's token and the file's own id. The
/// relay lists a space's files to no one (a chat's files are in no list: services/relay/lib/files.dart), so a friend sent one
/// file learns nothing of the others; with the seed they could put files of their own into the space, against its
/// room. Each file is sealed under its own key, which only its own card carries.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' as core;

import '../files/files_model.dart';
import '../voice/voice.dart';

class FileCard {
  FileCard({required this.seed, required this.files});

  /// The seed of the space the files are kept in, 64 hex digits.
  final String seed;
  final List<SpaceFile> files;

  /// The most files one card carries: the card must fit one packet.
  static final mostFiles = core.friendCardLimit();

  /// How much one file's small picture may weigh where [n] go together.
  static int thumbMost(int n) => core.filesSentPictureRoom(n);

  /// The seed of the space an account's files to friends are kept in, from the key its devices share.
  static String seedOf(List<int> mineKey) => core.filesSentSeed(Uint8List.fromList(mineKey));

  /// The space of [seed], as the files' store asks for one: no owner, so whoever puts a file up signs as themselves
  /// (never a key made from the seed, which everyone sent a card could make too).
  static VoiceChannel channelOf(String seed) => VoiceChannel(seed: seed, name: 'Sent to friends', kind: SpaceKind.files);

  late final core.Card _said = core.filesSentCard(jsonEncode({'s': seed, 'a': [for (final f in files) f.toJson()]}))!;

  /// What is read in a list and by an app from before cards: "📎 photo.jpg (1.2 MB)", "📎 3 files".
  String get line => _said.line;

  /// The card as the words sent: its line, then where the files are and their keys, on one line.
  String get words => _said.words;

  /// Where the files are and their keys, as [words] carries them; the Claude chat carries it as it is
  /// (lib/claude/claude_dm.dart).
  Map<String, Object?> toJson() => (jsonDecode(_said.json) as Map).cast();

  /// How many cards were read from their words, for a test to count (test/friends/perf_audit6_dm2_test.dart).
  @visibleForTesting
  static int reads = 0;

  /// The card [body] is, sent by [by] at [at]; null for any other words.
  static FileCard? of(String body, {String by = '', int? at}) {
    // A file card always has a second line. Keep single-line messages
    // out of the bridge when building the visible bubbles and their map.
    if (!body.contains('\n')) return null;
    final sent = core.filesSentRead(body);
    assert(() {
      if (sent != null) reads++;
      return true;
    }());
    return _of(sent, by, at);
  }

  /// The card [j] is ([toJson]), sent by [by] at [at]; null where it is none.
  static FileCard? fromJson(Object? j, {String by = '', int? at}) => j is Map ? _of(core.filesSentOf(jsonEncode(j)), by, at) : null;

  static FileCard? _of(core.FilesSent? sent, String by, int? at) {
    if (sent == null) return null;
    final files = [for (final x in jsonDecode(sent.files) as List) SpaceFile.fromJson(x, by: by, at: at)];
    // One that is no file spoils the card.
    return files.contains(null) ? null : FileCard(seed: sent.seed, files: files.nonNulls.toList());
  }

  /// [body] as a list shows it: a card's own line, any other words as they are.
  static String preview(String body) => body.contains('\n') ? core.filesSentPreview(body) : body;
}
