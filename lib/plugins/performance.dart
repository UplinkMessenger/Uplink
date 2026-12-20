/// Performance: what the app itself is spending, in a small row under the title bar (Matt, 2026-11-24: "add a
/// performance plugin that adds a small row to the top of the screen just below the titlebar that shows app usage,
/// spikes and a log we can copy").
///
/// Off until added. On, the app measures itself (lib/perf/app_usage.dart): the processor, memory and frames in the
/// row (lib/ui/performance_row.dart), a count of spikes, and a log of each spike and of every minute, with the
/// busiest threads by name on Android and Linux. Log opens it; Copy takes it. It goes on reading with the app put
/// away, slower, which is the point of it on a phone: a log copied after an afternoon in a pocket says what the app
/// did there. The profiler can send a separate, content-free report after review.
library;

import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../art/lucide.g.dart';
import '../art/lucide_more.dart';
import '../ui/performance_row.dart';

class PerformancePlugin extends UplinkPlugin {
  const PerformancePlugin()
      : super(
          id: 'performance',
          name: 'Performance',
          home: FeatureHome.developer,
          shelf: PluginShelf.tools,
        );

  @override
  String get description => 'Track CPU, memory and slow frames on this device only. Record a performance profile or benchmark the current summary model and review a report before sharing it.';

  @override
  LucideIcon get icon => Lucide.gauge;

  @override
  String get hue => 'amber';

  @override
  String get tagline => 'Profile slowdowns and benchmark on-device summaries.';

  @override
  List<String> get adds => const ['Live CPU, memory, frames and spikes', 'A local log you can copy', 'A one-minute profiler and a repeatable summary benchmark'];

  @override
  List<PluginReach> get reaches => const [
        PluginReach(LucideMore.cpu, 'How much of the processor and memory this app uses', 'Read on this device every two seconds, every ten while the app is put away. Other apps are not looked at.'),
        PluginReach(Lucide.fileText, 'A log kept on this device', 'The last 500 lines, gone when the app closes. It leaves the device only if you copy it and send it.'),
        PluginReach(Lucide.send, 'Optional performance reports', 'Review measurements before sending them through signed feedback. Chat text, model answers and the local log stay out of reports.'),
      ];

  @override
  List<PluginSetting> get settings => const [
        PluginSetting.note(label: 'Background activity', hint: 'The local log samples every ten seconds while the app is hidden. A detailed recording stops when you hide the app.', icon: Lucide.activity),
        PluginSetting.note(label: 'Windows', hint: 'Only memory, frame times and delays are available here.', icon: Lucide.laptop),
      ];

  @override
  List<SlotFill> get slots => [
        Slots.settings.fill((context, place, prefs) => const [ProfilerSettingsRow()]),
      ];
}
