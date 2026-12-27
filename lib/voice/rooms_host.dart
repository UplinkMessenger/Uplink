import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';

import '../l10n/words.dart';
import 'hangout.dart' show HangoutRoom;

/// The rooms of spaces in a core ([HangoutRoom]), and what it asks of each.
mixin RoomsHost implements Host {
  Core get running;

  final _rooms = <int, HangoutRoom>{};
  int _taken = 0;
  CorePart? _spaces;
  String? _file;

  /// Takes a room in, which goes by the number given from now on.
  int takeRoom(HangoutRoom room) {
    _rooms[++_taken] = room;
    return _taken;
  }

  void letRoomGo(int number) => _rooms.remove(number);

  /// The core with what is kept of spaces, from the first who asks on.
  Core get spaces {
    if (_spaces == null) _openSpaces();
    return running;
  }

  /// That is in the database at [file] now, which the conversations opened; or in memory, where there is none.
  bool _openedWithChats = false;

  void spacesClosed() => _openedWithChats = false;

  void spacesIn(String? file, {bool opened = false}) {
    _openedWithChats = opened;
    _file = file;
    if (_spaces case final had?) {
      running.remove(had);
      _openSpaces();
    }
  }

  void _openSpaces() {
    running.add(
      _spaces = CorePart(
        begin: (core) {
          if (!_openedWithChats) core.roomsBegin(_file).ignore();
          _tellNames(core);
          for (final room in _rooms.values) {
            room.begin(core);
          }
        },
      ),
    );
  }

  Map<String, String> _moved = const {};
  String _standIn = '';

  /// Tells it which ids people had before, each with the one it is now, and what someone of an unfit name is called in the
  /// app's language.
  void tellNames(Map<String, String> moved) {
    if (mapEquals(moved, _moved) && _standIn == 'Member {id}'.t) return;
    _moved = moved;
    if (_spaces != null) _tellNames(running);
  }

  void _tellNames(Core core) => core.roomsNames(was: [..._moved.keys], now: [..._moved.values], standIn: _standIn = 'Member {id}'.t).ignore();

  /// Keeps every space as an earlier version of the app does, where that was not done for a while ([after]) or something was
  /// deleted since.
  Future<void> keepOldSpaces({Duration? after}) async {
    after ??= Duration(milliseconds: spaceComposerLimits().backupMs);
    for (final room in [..._rooms.values]) {
      await room.keepOld(after);
    }
  }

  HangoutRoom _room(int number) => _rooms[number] ?? (throw const CoreRefusal('The room is gone'));

  @override
  Future<Uint8List> roomSign({required int room, required String by, required Uint8List words}) => _room(room).sign(by, words);
  @override
  Future<RoomSent> roomSend({required int room, required String packet, required RoomKey key, String? to, required RoomWay way}) =>
      _room(room).sendPacket(packet, key, to: to, way: way);
  @override
  Future<List<String>> roomJoin(int room, bool all) => _room(room).join(all: all);
  @override
  void roomLeave(int room) => _rooms[room]?.leave();
  @override
  Future<List<bool>> roomAdmits({required int room, required List<RoomMessage> messages, required bool past}) => _room(room).admits(messages, past: past);
  @override
  void roomPass({required int room, required String from, required String packet}) => _rooms[room]?.passed(from, packet);
  @override
  void roomKept({required int room, required int mark, required bool all}) => _rooms[room]?.isKept(mark, all: all);
  @override
  void roomDone({required int room, required int task, required bool went}) => _rooms[room]?.isDone(task, went);
}
