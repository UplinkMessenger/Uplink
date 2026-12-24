// Files spaces and folder sync on the real relays (test/live/files_live_test.dart), run again under the profiler to see
// what sealing and moving files costs. Skipped unless UPLINK_LIVE=1.
import '../live/files_live_test.dart' as live;
import 'under_probe.dart';

void main() => underProbe('files', live.main);
