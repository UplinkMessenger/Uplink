// Making and joining circles on the real relays (test/live/circles_live_test.dart), run again under the profiler to see
// what links, invites and history cost. Skipped unless UPLINK_LIVE=1.
import '../live/circles_live_test.dart' as live;
import 'under_probe.dart';

void main() => underProbe('circles', live.main);
