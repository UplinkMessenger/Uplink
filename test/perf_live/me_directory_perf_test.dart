// Usernames, profiles and the directory on the real relays (test/live/me_directory_live_test.dart), run again under the
// profiler. Skipped unless UPLINK_LIVE=1.
import '../live/me_directory_live_test.dart' as live;
import 'under_probe.dart';

void main() => underProbe('me_directory', live.main);
