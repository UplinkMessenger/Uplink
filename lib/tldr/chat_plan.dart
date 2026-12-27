import 'package:uplink_core/uplink_core.dart' as core;

/// Local timezone transitions are supplied by the device. The core interprets the date and clock.
DateTime? chatPlanTime(String message, DateTime sent) {
  final offset = sent.timeZoneOffset.inMilliseconds;
  var low = sent.millisecondsSinceEpoch;
  var high = low + const Duration(days: 8).inMilliseconds;
  int zone(int at) => DateTime.fromMillisecondsSinceEpoch(at, isUtc: sent.isUtc).timeZoneOffset.inMilliseconds;
  final next = zone(high);
  if (next != offset) {
    while (high - low > 1) {
      final middle = low + (high - low) ~/ 2;
      if (zone(middle) == offset) {
        low = middle;
      } else {
        high = middle;
      }
    }
  }
  final at = core.recapPlan(text: message, sent: sent.millisecondsSinceEpoch, offset: offset,
      change: next == offset ? null : high, next: next);
  return at == null ? null : DateTime.fromMillisecondsSinceEpoch(at, isUtc: sent.isUtc);
}
