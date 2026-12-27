import 'package:uplink_core/uplink_core.dart' show Ahead, clockSamples;

(Object, List<Ahead>)? _made;

/// Read local offsets from this device at the instants the core needs for
/// message dates. Reuse that calendar while the system clock stays here.
List<Ahead> calendar() {
  final now = DateTime.now(), here = (now.timeZoneName, now.timeZoneOffset);
  if (_made case (final of, final all) when of == here) return all;
  final at = now.millisecondsSinceEpoch;
  var round = clockSamples(at, const []);
  while (round.ask.isNotEmpty) {
    round = clockSamples(at, [
      ...round.keep,
      for (final from in round.ask) (from: from, by: DateTime.fromMillisecondsSinceEpoch(from).timeZoneOffset.inMilliseconds),
    ]);
  }
  _made = (here, round.keep);
  return round.keep;
}
