// A new identity signing in to every official relay (test/live/relays_live_test.dart), run again under the profiler.
// Skipped unless UPLINK_LIVE=1.
import '../live/relays_live_test.dart' as live;
import 'under_probe.dart';

void main() => underProbe('relays', live.main);
