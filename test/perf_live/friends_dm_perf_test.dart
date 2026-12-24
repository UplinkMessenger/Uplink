// Friend requests and direct messages between two real relays (test/live/friends_dm_live_test.dart), run again under
// the profiler. Skipped unless UPLINK_LIVE=1.
import '../live/friends_dm_live_test.dart' as live;
import 'under_probe.dart';

void main() => underProbe('friends_dm', live.main);
