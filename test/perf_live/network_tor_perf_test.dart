// The app through Tor (test/live/network_tor_live_test.dart), run again under the profiler. Besides UPLINK_LIVE=1 it
// needs GHOST_P2P_LIB to name a build of native/p2p, or it is skipped.
import '../live/network_tor_live_test.dart' as live;
import 'under_probe.dart';

void main() => underProbe('network_tor', live.main);
