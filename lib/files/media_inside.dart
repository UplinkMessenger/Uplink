/// What a file said to be a video or a sound really is, read from the file itself before any player is given it. The
/// sender writes the name and the type, and players go by neither: each looks at the contents,
/// and a list of addresses named "holiday.mp4" was taken for a playlist and every address in it asked for, which told
/// the sender where the reader is, and could reach what is on the reader's own network. So only a true container of
/// pictures or sound goes on ([MediaInside.playable]); lib/files/held_player.dart holds the player itself as well.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as rules;

import '../app_core.dart';
import 'file_sink.dart' show HeldFiles;

/// What [mediaInside] found.
enum MediaInside {
  /// MKV and WebM, which libmpv has a reader of its own for.
  matroska,

  /// Any other container or plain stream of pictures or sound.
  media,

  /// Nothing known here: not played, though another app may know it.
  unknown,

  /// Words (a playlist, a list of addresses), or a film's header that says its pictures are in another file or at an
  /// address. Not played, and not offered to another app, which might go and fetch them.
  elsewhere;

  bool get playable => rules.filesMediaPlayable(index);
}

/// A file no player was given, for what is inside it.
class NotPlayable implements Exception {
  const NotPlayable(this.inside);
  final MediaInside inside;

  /// What it says of one that is [MediaInside.elsewhere]: a screen goes by it (lib/ui/calls/video_screen.dart).
  static const leads = 'it leads to other files or addresses';

  @override
  String toString() => inside == MediaInside.elsewhere ? leads : 'nothing known is inside it';
}

/// Reads [length] bytes of a file from [from]: fewer at its end, none past it.
typedef BytesAt = Future<List<int>> Function(int from, int length);

/// Goes on where the file at [path] ([mediaAt]) is a video or a sound inside, and says which; throws [NotPlayable]
/// where it isn't.
Future<MediaInside> playableAt(String path) async {
  final inside = await mediaAt(path);
  return inside.playable ? inside : throw NotPlayable(inside);
}

/// What the file at [path] is inside: a file on this device, one held in a browser's tab (`blob:`), or an http address
/// that answers for a part of a file, as the app's own does (lib/files/file_stream.dart). Throws where it can't be read.
Future<MediaInside> mediaAt(String path) async {
  final source = rules.filesMediaSource(path);
  if (source == rules.FileMediaSource.blob) {
    return mediaInside((from, length) async => await HeldFiles.part(path, from, length) ?? const <int>[]);
  }
  if (source == rules.FileMediaSource.web) {
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      return await mediaInside((from, length) => _partOf(client, Uri.parse(path), from, length));
    } finally {
      client.close(force: true);
    }
  }
  // Read at once, as lib/files/received_file.dart reads one's beginning: a few pieces of a file on this device.
  final file = File(path).openSync();
  try {
    return await mediaInside((from, length) async => (file..setPositionSync(from)).readSync(length));
  } finally {
    file.closeSync();
  }
}

/// [mediaAt], for a file whose bytes are here already.
Future<MediaInside> mediaInBytes(Uint8List bytes) =>
    mediaInside((from, length) async => from >= bytes.length ? const <int>[] : Uint8List.sublistView(bytes, from, from + length > bytes.length ? bytes.length : from + length));

/// A part of what is at [address], asked for as a player asks. One that gives the whole instead of the part has only
/// its beginning read.
Future<List<int>> _partOf(HttpClient client, Uri address, int from, int length) async {
  final ask = await client.getUrl(address);
  ask.followRedirects = false;
  ask.headers.set(HttpHeaders.rangeHeader, rules.filesMediaRange(from, length));
  final answer = await ask.close();
  switch (rules.filesMediaReply(answer.statusCode, from)) {
    case rules.FileMediaReply.empty:
      return const [];
    case rules.FileMediaReply.error:
      throw HttpException('answered ${answer.statusCode}');
    case rules.FileMediaReply.body:
      break;
  }
  final got = BytesBuilder(copy: false);
  await for (final piece in answer) {
    got.add(piece);
    if (got.length >= length) break;
  }
  final bytes = got.takeBytes();
  return bytes.length > length ? Uint8List.sublistView(bytes, 0, length) : bytes;
}

final _probeLength = rules.filesMediaDefaults().probe;

/// What the file [read] reads is inside.
Future<MediaInside> mediaInside(BytesAt read) => AppCore.use((seat) async {
  final probe = seat.fileHandle(), core = seat.running;
  var offset = 0, length = _probeLength;
  try {
    while (true) {
      final data = await read(offset, length);
      final result = await core.mediaRead(probe: probe, offset: offset, piece: data is Uint8List ? data : Uint8List.fromList(data));
      if (result.found case final found?) return MediaInside.values[found];
      offset = result.offset;
      length = result.length;
    }
  } catch (_) {
    core.mediaStop(probe).ignore();
    rethrow;
  }
});
