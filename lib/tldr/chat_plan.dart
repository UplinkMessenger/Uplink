import 'package:uplink_core/uplink_core.dart' as core;

/// The calendar resolves a local wall time, including gaps and repeated hours.
DateTime? chatPlanTime(String message, DateTime sent) {
  final stamp = sent.millisecondsSinceEpoch;
  final wall = core.recapWallTime(text: message, sent: stamp, offset: sent.timeZoneOffset.inMilliseconds);
  if (wall == null) return null;
  final parts = DateTime.fromMillisecondsSinceEpoch(wall, isUtc: true);
  final at = DateTime(parts.year, parts.month, parts.day, parts.hour, parts.minute);
  final valid = core.recapPlanValid(sent: stamp, resolved: at.millisecondsSinceEpoch, hour: parts.hour, actual: at.hour);
  return valid ? at : null;
}
