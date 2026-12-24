// The one note kept in step on two devices (test/live/notes_live_test.dart), run again under the profiler. Skipped
// unless UPLINK_LIVE=1.
import '../live/notes_live_test.dart' as live;
import 'under_probe.dart';

void main() => underProbe('notes', live.main);
