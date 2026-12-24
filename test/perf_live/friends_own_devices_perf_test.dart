// One account on several devices and relays (test/live/friends_own_devices_live_test.dart), run again under the
// profiler to see what copies, read marks and catching up cost. Skipped unless UPLINK_LIVE=1.
import '../live/friends_own_devices_live_test.dart' as live;
import 'under_probe.dart';

void main() => underProbe('friends_own_devices', live.main);
