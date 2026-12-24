// Automatic summaries wait for a quiet machine (lib/ai/summary_pacer.dart, lib/desktop/summary_cpu.dart).
// One the person asks for goes first, and a phone does the automatic ones only while the app is open.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/summary_pacer.dart';
import 'package:ghost_messaging/desktop/summary_cpu.dart';
import 'package:ghost_messaging/perf/profile.dart';
import 'package:ghost_messaging/platform_info.dart';

void main() {
  test('automatic work waits through startup before sampling load', () {
    var now = const Duration(seconds: 7);
    var reads = 0;
    final cpu = SummaryCpu(startup: const Duration(seconds: 5), elapsed: () => now, read: () {
      reads++;
      return (busy: 0, total: 50);
    });
    now += const Duration(seconds: 4);
    expect(cpu.delay(), const Duration(seconds: 1));
    expect(reads, 0);
    now += const Duration(seconds: 1);
    expect(cpu.delay(), const Duration(seconds: 2));
    expect(reads, 1);
  });

  testWidgets('phone resumes only current automatic requests in the foreground', (tester) async {
    final front = ValueNotifier(false);
    final pacer = SummaryPacer()..followForeground(front);
    var calls = 0;
    var current = true;
    final stale = pacer.run(ProfileTask.map, () async => '${++calls}', wanted: () => current);
    final active = pacer.run(ProfileTask.unread, () async => '${++calls}');
    await tester.pump(const Duration(minutes: 2));
    expect(calls, 0);
    current = false;
    front.value = true;
    await tester.pump();
    expect(await stale, isNull);
    expect(await active, '1');
    pacer.followForeground(null);
    front.dispose();
  });

  test('measure machine load on demand, hold while busy and recheck after a long gap', () {
    var now = Duration.zero;
    CpuTicks? ticks = (busy: 10, total: 100);
    final cpu = SummaryCpu(read: () => ticks, elapsed: () => now);
    expect(cpu.delay(), const Duration(seconds: 2));
    now += const Duration(seconds: 2);
    ticks = (busy: 60, total: 200);
    expect(cpu.delay(), const Duration(seconds: 8));
    now += const Duration(seconds: 8);
    ticks = (busy: 91, total: 300);
    expect(cpu.delay(), const Duration(seconds: 8));
    now += const Duration(seconds: 8);
    ticks = (busy: 113, total: 400);
    expect(cpu.delay(), isNull);
    now += const Duration(seconds: 20);
    expect(cpu.delay(), const Duration(seconds: 2));
    now += const Duration(seconds: 3);
    ticks = null;
    expect(cpu.delay(), isNull);
  });

  test('the desktop can read its CPU counters', () {
    if (PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isLinux) {
      expect(SummaryCpu().delay(), const Duration(seconds: 2));
    }
  });

  testWidgets('all automatic work waits, manual work jumps ahead, stale and idle work stop polling', (tester) async {
    var busy = true, wanted = true;
    var reads = 0;
    final pacer = SummaryPacer()..cpuDelay = () {
      reads++;
      return busy ? const Duration(seconds: 8) : null;
    };
    final calls = <ProfileTask>[];
    Future<String?> ask(ProfileTask task) => pacer.run(task, () async {
      calls.add(task);
      return task.name;
    }, wanted: () => task != ProfileTask.prefetch || wanted);
    final work = [for (final task in [ProfileTask.prefetch, ProfileTask.map, ProfileTask.dashboard, ProfileTask.unread, ProfileTask.week]) ask(task)];
    await tester.pump();
    expect(pacer.activity.value.waitingForCpu, isTrue);
    expect(pacer.activity.value.queued, 5);
    expect(calls, isEmpty);
    expect(await ask(ProfileTask.manual), 'manual');
    expect(calls, [ProfileTask.manual]);
    wanted = busy = false;
    await tester.pump(const Duration(seconds: 8));
    expect(await Future.wait(work), [null, 'map', 'dashboard', 'unread', 'week']);
    expect(pacer.activity.value.task, isNull);
    final done = reads;
    await tester.pump(const Duration(minutes: 1));
    expect(reads, done);
  });

  testWidgets('background history preparation stops after cancellation', (tester) async {
    var wanted = true;
    final pacer = SummaryPacer()..cpuDelay = () => const Duration(seconds: 2);
    final ready = pacer.mayPrepare(ProfileTask.prefetch, () => wanted);
    await tester.pump();
    expect(pacer.activity.value.task, ProfileTask.prefetch);
    wanted = false;
    await tester.pump(const Duration(seconds: 2));
    expect(await ready, isFalse);
    expect(pacer.activity.value.task, isNull);
  });
}
