import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:uplink_core/uplink_core.dart' show Turns;

/// A test device where circles and their space histories share the same core, as in the app.
/// Deliver departures through the room handle allocated by the host.
class CircleRoomSeat extends AppCore {
  final _numbers = <HangoutRoom, int>{};

  @override
  int takeRoom(HangoutRoom room) => _numbers[room] = super.takeRoom(room);

  Future<void> went(HangoutRoom room, String id) => spaces.roomWent(_numbers[room]!, id);
}
