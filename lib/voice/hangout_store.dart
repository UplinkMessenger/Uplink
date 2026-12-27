import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart';

import '../app_core.dart';
import '../app_state.dart';
import '../net/kept_files.dart' show keptDir;
import '../standalone/chats.dart' show UsernameChats;
import 'hangout_message.dart';

/// Where a space's room has what was said in it: a core, which is one of its own in memory where none is given.
class HangoutStore {
  HangoutStore([AppCore? seat, this.keeps = true]) : seat = seat ?? AppCore();

  /// For a room that keeps nothing: the device's core, where it has one.
  HangoutStore.passing() : this(UsernameChats.app?.seat, false);

  final AppCore seat;
  final bool keeps;

  /// Has the core take in what an earlier version of the app kept of [space], or wrote since.
  Future<void> takeOld(String space) async {}

  /// Keeps [space] for that version as it is now.
  Future<void> giveOld(String space) async {}

  /// The last of what was said in [space], the oldest first: for a list to show before its room is there.
  Future<List<HangoutMessage>> last(String space) async {
    await takeOld(space);
    return [for (final it in await seat.spaces.roomMessages(space, _lastMost)) HangoutMessage.of(it)];
  }

  static final _lastMost = spaceComposerLimits().preview;
}

/// The device's core. An earlier version kept a space's messages in a file (`<space>.json`, and what came since in
/// `<space>.tail`) or, in a browser, in the app's choices, where it kept all else of a space (`hangout_<space>…`).
class AppHangoutStore extends HangoutStore {
  AppHangoutStore(this.app) : super(AppCore.of(app));
  final AppState app;

  static File _file(Directory dir, String space, String kind) => File('${dir.path}/$space.$kind');

  @override
  Future<void> takeOld(String space) async {
    final dir = await keptDir('spaces');
    final file = dir == null ? null : await _read(_file(dir, space, 'json'));
    await seat.spaces.roomTakeOld(
      space: space,
      file: file,
      tail: file == null ? null : await _read(_file(dir!, space, 'tail')),
      choices: [for (final e in app.withPrefix('hangout_$space').entries) (name: e.key, value: e.value)],
    );
  }

  static Future<Uint8List?> _read(File file) async {
    try {
      return await file.readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> giveOld(String space) async {
    final dir = await keptDir('spaces');
    for (final Kept(:name, :value) in await seat.spaces.roomGiveOld(space)) {
      if (dir == null || name != 'hangout_${space}_m') {
        app.keep(name, value);
        continue;
      }
      final file = _file(dir, space, 'json'), whole = File('${file.path}.new'), tail = _file(dir, space, 'tail');
      await dir.create(recursive: true);
      await whole.writeAsBytes(utf8.encode(value), flush: true);
      await whole.rename(file.path);
      if (tail.existsSync()) await tail.delete();
    }
  }
}
