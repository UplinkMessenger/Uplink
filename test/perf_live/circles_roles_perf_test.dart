// Admins, roles, kicks and bans on the real relays (test/live/circles_roles_live_test.dart), run again under the
// profiler. Skipped unless UPLINK_LIVE=1.
import '../live/circles_roles_live_test.dart' as live;
import 'under_probe.dart';

void main() => underProbe('circles_roles', live.main);
