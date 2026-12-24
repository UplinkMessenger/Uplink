/// The attachment contract shared by chat senders and the Files store.
library;

import '../voice/voice.dart' show VoiceChannel;
import 'file_kinds.dart';
import 'files_model.dart' show SpaceFile;

/// A local attachment and the upload state shared by its sender and the store.
class OutgoingFile {
  OutgoingFile({required this.path, required this.name, required this.size, required this.mime, this.owned = false});

  /// Where it is on this device; [owned]: a copy the app made (a phone's pick, a recording), let go once it is up.
  final String path;
  final bool owned;
  final String name;
  final int size;
  final String mime;

  /// From 0 to 1, as it goes up.
  double progress = 0;

  /// What it waits for (the relay, out of reach), while it waits: it goes on by itself.
  String? waiting;

  /// Why it stopped, where it did; and whether a try again could mend that.
  String? error;
  bool retryable = true;

  /// Once it is all there: what the message carries of it.
  SpaceFile? file;

  /// What [ChatUploads] keeps of it between tries.
  Object? handle;

  FileKind get kind => FileKind.of(name, mime);
}

/// What sends a chat's files up, sealed, into the space's own storage on the relay (FilesStore in the app; a test's
/// own in a test).
abstract class ChatUploads {
  /// [f] up into [c]'s storage: its description once it is all there, with a small picture of no more than
  /// [thumbMost] bytes where it is a picture or a video. [moved] is told as it goes; it fails with why where it stops,
  /// and asked again for the same [f], goes on from where it got to.
  Future<SpaceFile> uploadForChat(VoiceChannel c, OutgoingFile f, {required String byName, required int thumbMost, required void Function() moved});

  /// Stops [f] and lets go of what of it is on the relay.
  void drop(OutgoingFile f);
}
