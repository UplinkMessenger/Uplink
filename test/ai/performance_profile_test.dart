// The Performance report a person can record and send with feedback (lib/perf/profile.dart), and the queue that spaces
// out AI summaries (lib/ai/summary_pacer.dart). No message, prompt or answer may end up in the report.
import 'dart:async';
import 'dart:convert';
import 'dart:ui' show FrameTiming;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/ai/summary_pacer.dart';
import 'package:ghost_messaging/app/app_seen.dart';
import 'package:ghost_messaging/feedback/feedback_api.dart';
import 'package:ghost_messaging/ai/local_ai.dart';
import 'package:ghost_messaging/perf/app_usage.dart';
import 'package:ghost_messaging/perf/cpu_reading.dart';
import 'package:ghost_messaging/perf/profile.dart';

class _Source implements CpuSource {
  Duration? spent = Duration.zero;
  int? mib = 150;
  @override
  Duration? used() => spent;
  @override
  int? memory() => mib == null ? null : mib! * 1048576;
  @override
  Map<String, Duration> threads() => {'sensitive thread': Duration.zero};
}

void main() {
  final epoch = DateTime.utc(2026);
  late DateTime now;
  late _Source device;
  late AppUsage usage;
  void start({bool benchmark = false}) => usage.record(benchmark: benchmark, refreshHz: 120, screen: () => 'conversation/private-id');
  Map<String, dynamic> report() => jsonDecode(usage.profile!.report('1.2.3').text) as Map<String, dynamic>;
  setUp(() {
    AppSeen.set(true);
    now = epoch;
    device = _Source();
    usage = AppUsage(source: device, now: () => now);
    LocalAi.instance.debugReset();
  });
  tearDown(() {
    usage.stop();
    AppSeen.set(true);
    LocalAi.debugCalls = null;
    LocalAi.instance.debugReset();
  });

  test('no recording when disabled, automatic deadline, no callbacks after stop', () {
    fakeAsync((time) {
      start();
      expect(usage.profile, isNull);
      usage.start();
      start();
      final first = usage.profile!;
      start(benchmark: true);
      expect(usage.profile, same(first));
      time.elapse(const Duration(seconds: 60));
      expect(first.end, ProfileEnd.completed);
      expect(ProfileSession.begin(ProfileTask.replies), isNull);
      expect(time.periodicTimerCount, 1);
      start();
      AppSeen.set(false);
      expect(usage.profile!.end, ProfileEnd.hidden);
      AppSeen.set(true);
      start();
      usage.stop();
      expect(usage.profile!.end, ProfileEnd.stopped);
      expect(time.periodicTimerCount, 0);
      usage.clear();
      expect(usage.profile, isNull);
    });
  });

  test('frames, resource samples and active summaries line up even when frame delivery is late', () async {
    usage.start();
    usage.log.add('private raw log');
    usage.about = 'sensitive device label';
    start();
    final profile = usage.profile!;
    final reply = Completer<String>();
    final entered = Completer<void>();
    LocalAi.debugCalls = (_, _) {
      entered.complete();
      return reply.future;
    };
    const chat = 'Private name: Private chat contents';
    now = epoch.add(const Duration(milliseconds: 200));
    final pending = LocalAi.instance.summarize(chat, task: ProfileTask.unread);
    await entered.future; // CPU accounting starts when the core dispatches the request.
    device.spent = const Duration(milliseconds: 1800);
    now = epoch.add(const Duration(seconds: 1));
    profile.tick();
    now = epoch.add(const Duration(milliseconds: 1250));
    reply.complete('Private answer');
    await pending;
    await LocalAi.instance.summarize(chat);
    ProfileSession.summaryEvent(SummaryEvent.savedMap);
    device.spent = const Duration(seconds: 2);
    device.mib = 170;
    now = epoch.add(const Duration(seconds: 2));
    profile.tick();
    for (final ms in [-10, 700, 1400]) {
      profile.frame(
        FrameTiming(
          vsyncStart: 0,
          buildStart: 1000,
          buildFinish: ms == 700 ? 11000 : 5000,
          rasterStart: 11000,
          rasterFinish: 14000,
          rasterFinishWallTime: epoch.microsecondsSinceEpoch + ms * 1000,
        ),
      );
    }
    usage.finishProfile();
    final ticket = profile.report('1.2.3');
    expect(ticket.username, isNull);
    expect(ticket.shots, isEmpty);
    expect(ticket.text.toLowerCase(), isNot(contains('private')));
    expect(ticket.text, isNot(contains('sensitive')));
    final data = report();
    expect(data['cpuPctOfOneCore'], {'mean': 100, 'peak': 180});
    expect(data['appCpuPctDuringSummaries'], 171);
    expect(data['appCpuPctOutsideSummaries'], 21);
    expect(data['rssMiB'], {'start': 150, 'peak': 170, 'end': 170});
    expect(data['summaryCacheHits'], 1);
    expect(data['summaryEvents'], {'savedMap': 1});
    expect(data['frames'], 2);
    expect(data['overBudget'], 1);
    expect(data['frameMs_p50_p95_p99_max']['build'], [4, 10, 10, 10]);
    expect(data['work_count_totalMs_maxMs_empty']['unread'], [1, 1050, 1050, 0]);
    expect(data['summaryBusyMs'], 1050);
    expect(data['samples_endMs_area_cpuPct_rssMiB_lagMs_slowFrames_summaryMs'], [
      [1000, 'conversation', 180, 150, 900, 1, 800],
      [2000, 'conversation', 20, 170, 900, 0, 250],
    ]);
  });

  test('warm generation, failed loads, reloads and model switches are distinct', () {
    usage.start();
    start();
    void work(ProfileTask task, QwenModel model, int ms, {bool failed = false}) {
      final span = ProfileSession.begin(task, model: model)!;
      now = now.add(Duration(milliseconds: ms));
      span.end(empty: failed);
    }

    work(ProfileTask.generate, QwenModel.qwen25, 105);
    work(ProfileTask.load, QwenModel.qwen35Two, 30, failed: true);
    work(ProfileTask.load, QwenModel.qwen35Four, 300);
    work(ProfileTask.load, QwenModel.qwen35Four, 250);
    work(ProfileTask.generate, QwenModel.qwen35Four, 450);
    work(ProfileTask.load, QwenModel.qwen25, 90);
    usage.finishProfile();
    expect(report()['modelSwitches'], 2);
    expect(report()['loads_count_totalMs_maxMs_failed'], {
      QwenModel.qwen35Two.label: [1, 30, 30, 1],
      QwenModel.qwen35Four.label: [2, 550, 300, 0],
      QwenModel.qwen25.label: [1, 90, 90, 0],
    });
  });

  test('a long report fits feedback and drops unsafe page names and unavailable metrics', () {
    device.spent = null;
    device.mib = null;
    usage.start();
    usage.record(benchmark: false, refreshHz: 60, screen: () => 'private-account/unknown');
    final profile = usage.profile!;
    for (var i = 0; i < 180; i++) {
      now = now.add(const Duration(seconds: 1));
      profile.tick();
    }
    usage.finishProfile();
    final ticket = profile.report('1.2.3');
    expect(ticket.text.length, lessThanOrEqualTo(FeedbackReport.textMost));
    expect(ticket.text, isNot(contains('private-account')));
    expect(report()['cpuPctOfOneCore']['mean'], isNull);
    expect(report()['rssMiB']['peak'], isNull);
    expect(report()['sampleCount'], 180);
  });

  test('benchmark runs three uncached synthetic recaps each time without logging prompts or answers', () async {
    usage.start();
    final asked = <String>[];
    LocalAi.debugCalls = (method, args) async {
      if (method == 'status') return 'available';
      expect(method, 'summarize');
      asked.add(args['text'] as String);
      return 'Private answer';
    };
    for (var run = 1; run <= 2; run++) {
      start(benchmark: true);
      expect(await usage.profile!.finished, ProfileEnd.completed);
      expect(report()['trialMs'], hasLength(3));
      expect(asked, hasLength(run * 3));
      expect(asked.toSet(), hasLength(3));
      final text = usage.profile!.report('test').text;
      expect(text, isNot(contains('Alex')));
      expect(text, isNot(contains('Private answer')));
    }
  });

  test('stopping a benchmark suppresses subsequent runs and its late result cannot alter a new recording', () async {
    usage.start();
    final answer = Completer<String>();
    final began = Completer<void>();
    var calls = 0;
    LocalAi.debugCalls = (method, _) async {
      if (method == 'status') return 'available';
      calls++;
      if (!began.isCompleted) began.complete();
      return answer.future;
    };
    start(benchmark: true);
    await began.future;
    expect(calls, 1);
    usage.finishProfile();
    start();
    answer.complete('private');
    await pumpEventQueue();
    expect(calls, 1);
    expect(usage.profile!.running, isTrue);
    usage.finishProfile();
    expect(report()['work_count_totalMs_maxMs_empty'], isEmpty);
    expect(report()['summaryInProgressAtStart'], 'trial');
  });

  test('missing model and errors finish without downloads or exposing errors', () async {
    usage.start();
    LocalAi.debugCalls = (_, _) async => 'downloadable';
    start(benchmark: true);
    await pumpEventQueue();
    expect(usage.profile!.end, ProfileEnd.unavailable);
    LocalAi.debugCalls = (_, _) async => throw StateError('private');
    start(benchmark: true);
    await pumpEventQueue();
    expect(usage.profile!.end, ProfileEnd.failed);
    expect(usage.profile!.report('test').text, isNot(contains('private')));
  });

  test('automatic summaries share a lane, manual work takes priority, stale jobs are skipped', () {
    fakeAsync((time) {
      final queue = SummaryPacer();
      final starts = <(ProfileTask, int)>[];
      void submit(ProfileTask task, {bool wanted = true}) {
        unawaited(
          queue.run(task, () async {
            starts.add((task, time.elapsed.inMilliseconds));
            await Future<void>.delayed(const Duration(milliseconds: 400));
            return 'done';
          }, wanted: () => wanted),
        );
      }

      submit(ProfileTask.unread);
      submit(ProfileTask.prefetch, wanted: false);
      submit(ProfileTask.dashboard);
      time.elapse(const Duration(milliseconds: 450));
      submit(ProfileTask.manual);
      time.elapse(const Duration(seconds: 2));
      expect(starts, [(ProfileTask.unread, 0), (ProfileTask.manual, 450), (ProfileTask.dashboard, 1050)]);
      expect(time.nonPeriodicTimerCount, 0);
      queue.paced = () => false;
      submit(ProfileTask.map);
      submit(ProfileTask.unread);
      time.elapse(const Duration(milliseconds: 800));
      expect(starts.last, (ProfileTask.unread, 2850));
      expect(SummaryPacer.rest(const Duration(minutes: 1)), const Duration(seconds: 2));
    });
  });

  test('background summaries rest for twice their work, with a cap, and manual work still starts immediately', () {
    fakeAsync((time) {
      final queue = SummaryPacer();
      final starts = <(ProfileTask, int)>[];
      void submit(ProfileTask task) {
        unawaited(queue.run(task, () async {
          starts.add((task, time.elapsed.inSeconds));
          await Future<void>.delayed(const Duration(seconds: 6));
          return 'done';
        }));
      }
      submit(ProfileTask.dashboard);
      submit(ProfileTask.prefetch);
      time.elapse(const Duration(seconds: 19));
      expect(starts, [(ProfileTask.dashboard, 0), (ProfileTask.prefetch, 18)]);
      time.elapse(const Duration(seconds: 6));
      submit(ProfileTask.manual);
      time.flushMicrotasks(); // Dispatch the core turn without advancing time.
      expect(starts.last, (ProfileTask.manual, 25));
      time.elapse(const Duration(seconds: 6));
      expect(time.nonPeriodicTimerCount, 0);
      expect(SummaryPacer.rest(const Duration(minutes: 1), background: true), const Duration(seconds: 20));
    });
  });

  test('limited Qwen keeps the context and uses fewer workers and smaller evaluation batches', () {
    final original = Qwen.modelParams(paced: false);
    final paced = Qwen.modelParams(paced: true);
    expect(paced.contextSize, original.contextSize);
    expect(paced.numberOfThreads, inInclusiveRange(1, 2));
    expect(paced.numberOfThreadsBatch, paced.numberOfThreads);
    expect(paced.microBatchSize, 64);
    expect(paced.batchSize, 256);
  });
}
