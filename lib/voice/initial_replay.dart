/// The original replay intervals for the room and circle test fixtures.
/// The running app schedules its replay in spaces/kept/history.rs.
abstract final class InitialReplay {
  static const firstReply = Duration(milliseconds: 800);
  static const quiet = Duration(milliseconds: 250);
  static const maximum = Duration(seconds: 4);
}
