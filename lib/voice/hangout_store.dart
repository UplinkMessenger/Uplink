import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart';

import '../app_core.dart';
import '../app_state.dart';
import '../net/kept_files.dart' show keptDir;
import '../standalone/chats.dart' show UsernameChats;
import '../standalone/record_file.dart' show readRecordBytes;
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

  // A preview and a live room can use different stores for the same files.
  // Finish any earlier read or replacement before starting another one.
  static final _pending = Expando<Map<String, Future<void>>>();
  Future<void> _next(String space, Future<void> Function() action) {
    final pending = _pending[seat] ??= {};
    final run = (pending[space] ?? Future<void>.value()).then((_) => action());
    final done = pending[space] = run.then<void>((_) {}, onError: (_) {});
    return run.whenComplete(() {
      if (identical(pending[space], done)) pending.remove(space);
    });
  }

  List<Kept> _choices(String space) => [
    for (final e in app.withPrefix('hangout_$space').entries) (name: e.key, value: e.value),
  ];

  @override
  Future<void> takeOld(String space) => _next(space, () async {
    final dir = await keptDir('spaces');
    if (dir == null) {
      await seat.spaces.roomTakeOld(space: space, file: null, tail: null, choices: _choices(space));
    } else {
      await _takeFiles(space, dir);
    }
  });

  Future<void> _takeFiles(String space, Directory dir) async {
    Uint8List? file, tail;
    var readable = false;
    try {
      file = await readRecordBytes(_file(dir, space, 'json'));
      tail = await readRecordBytes(_file(dir, space, 'tail'));
      readable = true;
    } on FileSystemException {
      // The room can still take in its other choices.
    }
    await seat.spaces.roomTakeFiles(
      space: space, readable: readable, file: file, tail: tail, choices: _choices(space),
    );
  }

  @override
  Future<void> giveOld(String space) => _next(space, () async {
    final dir = await keptDir('spaces');
    if (dir != null && !await seat.spaces.roomFilesChecked(space)) await _takeFiles(space, dir);
    for (final Kept(:name, :value) in await seat.spaces.roomGiveOld(space)) {
      if (dir == null || name != 'hangout_${space}_m') {
        app.keep(name, value);
        continue;
      }
      final file = _file(dir, space, 'json'), whole = File('${file.path}.new'), tail = _file(dir, space, 'tail');
      try {
        await dir.create(recursive: true);
        await whole.writeAsBytes(utf8.encode(value), flush: true);
        await whole.rename(file.path);
        if (tail.existsSync()) await tail.delete();
      } catch (_) {
        await seat.spaces.roomFileWriteFailed(space);
        rethrow;
      }
    }
  });
}
