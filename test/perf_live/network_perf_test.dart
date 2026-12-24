// The relay network itself (test/live/network_live_test.dart), run again under the profiler: signing in to every relay,
// and packets passed between them. Skipped unless UPLINK_LIVE=1.
import '../live/network_live_test.dart' as live;
import 'under_probe.dart';

void main() => underProbe('network', live.main);
