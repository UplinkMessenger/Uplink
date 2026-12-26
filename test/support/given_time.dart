import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' as core show debugCoreInline;

/// A test whose timers are not waited for: minutes and hours pass in a moment, in small steps, so that what happens meanwhile
/// happens in its order. A core made in it goes by the same time (FakePort.seat).
void timedTest(String name, Future<void> Function() body) => test(name, () async {
  final time = FakeAsync();
  (Object, StackTrace)? failed;
  var over = false;
  Future<void> run() async {
    try {
      await body();
    } catch (e, at) {
      failed = (e, at);
    }
    over = true;
  }

  time.run((_) => run());
  while (!over) {
    // With the core on a thread of its own, what it said comes between two steps.
    if (!core.debugCoreInline) await Future<void>.delayed(const Duration(microseconds: 200));
    if (time.elapsed > const Duration(hours: 12)) fail('nothing came of it in half a day');
    time.elapse(const Duration(milliseconds: 10));
  }
  if (failed case (final e, final at)?) Error.throwWithStackTrace(e, at);
});
