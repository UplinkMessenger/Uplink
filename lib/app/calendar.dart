import 'package:uplink_core/uplink_core.dart' show Ahead;

(Object, List<Ahead>)? _made;

/// From when on the clock of this device is how far ahead of UTC, for the years that messages are of. The core has a day
/// begin and end by it.
List<Ahead> calendar() {
  int by(int at) => DateTime.fromMillisecondsSinceEpoch(at).timeZoneOffset.inMilliseconds;
  final now = DateTime.now(), here = (now.timeZoneName, now.timeZoneOffset);
  if (_made case (final of, final all) when of == here) return all;
  const step = 14 * Duration.millisecondsPerDay;
  final end = now.millisecondsSinceEpoch + 2 * step;
  var at = DateTime.utc(2000).millisecondsSinceEpoch;
  final all = [(from: at, by: by(at))];
  for (; at < end; at += step) {
    if (by(at + step) == all.last.by) continue;
    // The moment it changes: the last with the hour before, and the first with the one after.
    var before = at, after = at + step;
    while (after - before > 1) {
      final middle = (before + after) ~/ 2;
      by(middle) == all.last.by ? before = middle : after = middle;
    }
    all.add((from: after, by: by(at + step)));
  }
  _made = (here, all);
  return all;
}
