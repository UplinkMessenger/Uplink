// Reading the plugin Marketplace from the real relays (test/live/market_live_test.dart), run again under the profiler
// to see what checking each package's hash and approval costs. Skipped unless UPLINK_LIVE=1.
import '../live/market_live_test.dart' as live;
import 'under_probe.dart';

void main() => underProbe('market', live.main);
