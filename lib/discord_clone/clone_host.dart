import 'package:uplink_core/uplink_core.dart';

/// The device side of each live server copy. Long downloads finish on their own schedule.
mixin CloneHost implements Host {
  final cloneJobs = <int, void Function(CloneTask)>{};

  @override
  void cloneJob(int run, CloneTask task) => cloneJobs[run]?.call(task);
}
