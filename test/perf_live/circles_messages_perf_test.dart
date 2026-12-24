// A circle's chat on the real relays (test/live/circles_messages_live_test.dart), run again under the profiler to see
// what replies, reactions, edits and polls cost. Skipped unless UPLINK_LIVE=1.
import '../live/circles_messages_live_test.dart' as live;
import 'under_probe.dart';

void main() => underProbe('circles_messages', live.main);
