# Profiling a running Uplink build

The built-in **Performance** plugin works in release builds with Developer settings. It starts off. The browser and iOS App Store builds do not expose it. No debugger, VM service or external profiler is required.

1. In **Settings → General → About Uplink**, tap **Version** 12 times to enable Developer mode. Open **General → Developer → Performance** and switch it on.
2. Open **Profiler and benchmark** there or press the log icon on the performance bar.
3. Choose **Record 60 seconds**, go back, and repeat the action that felt slow. Open the log again to stop early. Hiding the app ends the recording. The separate local spike log continues at its slower background rate.
4. Open **Review report**. Copy the JSON or choose **Send report** to file a signed feedback ticket. Keep the ticket ID with your reproduction notes. The next recording replaces this one. Clearing the log also clears the recording.

A report contains measurements, the app version, build mode, platform, core count, refresh rate, broad screen categories and model settings. It excludes message text, prompts, generated text, account and chat IDs, usernames, screenshots, thread names and the local log. The feedback transport signs requests with the device key. The preview explains which relay receives the ticket. Nothing is submitted automatically. If the relay is unavailable you can retry or copy the report.

## Comparing summary settings

**Benchmark summaries** runs three fixed synthetic conversations through the current local summarizer, bypassing the answer cache. It does not read chats, publish results to other devices or prepare a model. Run it with a model already available. Stop ends profiling and cancels pending trials. An inference already executing can finish. The recording ends after two minutes at most while the app is responsive.

For a comparison, keep **Settings → Messages → Summary quality** unchanged. Run the benchmark with **Pace summaries** on and off. Copy each result before recording the next one. Repeat in the opposite order under similar load and thermal conditions. A first request may include loading the engine. Check the load count and compare later trials separately. Follow up with an ordinary recording while scrolling, opening a chat or viewing the dashboard. Cached answers can make a repeat visit cheaper.

**Automatic** uses only the operating system’s built-in AI. A desktop user can explicitly choose a downloaded summary model independently of the reply model. On phones with desktop sync enabled, automatic requests share a ten-second wait for matching results. The phone then uses its built-in provider where available. No downloaded Qwen model runs on a phone. The report distinguishes time waiting for desktop results (`desktopWait`) from native calls (`systemSummary`). System services can use additional CPU and memory outside Uplink.

Pacing defaults on independently of the plugin. Unread summaries, chat map sections, TL;DR, weekly catch-up and benchmark requests share a queue. Manual summaries take the next turn, including during a rest. After at least 32 ms of work, daily dashboard, weekly and prefetch requests pause for twice their duration, bounded to 1–20 seconds. Other requests pause for half their duration, bounded to 50–2,000 ms. Idle time counts toward the break. Turning pacing off removes the breaks and restores Qwen’s default thread and batch choices. The queue runs one summary at a time in both modes.

When profiling the dashboard, record whether the visit is a first pass, a repeat or a manual refresh. Unchanged daily cards and weekly batches can reuse completed results across launches. The button at the head of the dashboard shows how far daily work has got; press it to look closer. With nothing running it says **Weekly catch-up**: press it and select **Start weekly catch-up** to read seven days of history. Closing the inspector leaves a running scan active. Use **Stop** in its progress panel to end it.

The paced Qwen summary engine requests one or two CPU threads for generation and prompt evaluation, logical batches of 256 tokens, and physical batches of 64. The context stays at 2,048 tokens. Replies and moderation share these settings if they use the same model. A setting change takes effect on the next request, which may reload the engine. These controls do not impose a GPU power limit. For Ollama summaries the app requests the same worker and logical batch sizes. Ollama runs in a separate process, so its CPU and memory are outside the app metrics. System models manage their own worker counts.

## Reading the ticket

On the review page, point at or drag across the chart to inspect a sample. The bars show CPU use, or timer delay where CPU use is unavailable. The lower strip darkens as summaries occupy more of the interval. Look for slow frames both inside and outside those intervals.

- CPU measures the whole process. 100% is one fully occupied core. Windows reports unavailable CPU as null. The comparison during and outside summaries includes other concurrent work. An overlap alone cannot establish the cause. Memory is sampled resident memory in MiB.
- Frame times are milliseconds at p50, p95, p99 and maximum. Over-budget means either build or raster exceeded the display interval. Total span also includes scheduling and pipeline delays. Flutter batches frame delivery, so a short capture can miss its last frames.
- Timer lag measures lateness of a 100 ms foreground timer. The count includes delays of at least 50 ms. System scheduling can contribute.
- Work rows hold the count, total time, longest time and empty results for completed operations. Summary wait includes pacing and other requests ahead. Summary durations include engine wait, loading and generation. Nested durations overlap. A null trial indicates no answer.
- Check the load counts and durations by model. A switch is a change between two models observed loading successfully or generating during the recording. A reload of the same model counts as another load. Frequent switches can mean the app is alternating between different models for summaries and replies.
- Each sample gives elapsed time at the end of the interval, screen group, CPU, resident memory, maximum timer lag, over-budget frame count and time spent summarizing. Intervals are about one second. If the 5,000-character feedback limit would be exceeded, the report keeps higher-impact samples in chronological order. Compare the number present with `sampleCount`.

Run the optional local model check with an existing supported GGUF. It creates a temporary model directory, uses a link to the weights, prints both reports, and sends nothing.

```sh
QWEN_GGUF=/path/to/model.gguf flutter test --no-pub test/plugins/performance_real_test.dart
```
