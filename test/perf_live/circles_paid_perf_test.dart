// A circle made paid (test/live/circles_paid_live_test.dart), run again under the profiler to see what handing out its
// new key costs. The chain is only read. Skipped unless UPLINK_LIVE=1.
import '../live/circles_paid_live_test.dart' as live;
import 'under_probe.dart';

void main() => underProbe('circles_paid', live.main);
