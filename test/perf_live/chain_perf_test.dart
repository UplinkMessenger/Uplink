// The Monad testnet scenarios of test/live/chain_live_test.dart, run under the CPU and heap profiler. Skipped unless
// UPLINK_LIVE=1, as every file here is; test/perf_live/under_probe.dart says where the report goes.
import '../live/chain_live_test.dart' as live;
import 'under_probe.dart';

void main() => underProbe('chain', live.main);
