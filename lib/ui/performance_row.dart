/// The Performance plugin's row (lib/plugins/performance.dart; Matt, 2026-11-24: "add a performance plugin that adds a
/// small row to the top of the screen just below the titlebar that shows app usage, spikes and a log we can copy"):
/// across the top of the window, under its title bar (under the status bar on a phone), with what the app is using
/// now, a little graph of the last three minutes, how many spikes there have been, Log and Copy.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../analytics/analytics.dart';
import '../app_state.dart';
import '../art/app_icon.dart';
import '../art/lucide.g.dart';
import '../feedback/feedback_api.dart';
import '../kit/semantic_colors.dart';
import '../kit/settings_kit.dart';
import '../kit/settings_type.dart';
import '../net/net.dart';
import '../perf/app_usage.dart';
import '../perf/profile.dart';
import '../plugins/performance.dart';
import '../plugins/registry.dart';
import '../sms.dart' show Sms;
import '../store_build.dart';
import 'common.dart';
import 'dialup/bevel.dart' show isBevelChrome;
import 'feedback_screen.dart' show FeedbackSend, feedbackGoesWords, sendFeedbackLive;
import 'settings_panes.dart' show appVersion;

/// [child] with the row over it while the Performance plugin is on, and [child] alone while it is off. The reading
/// itself ([AppUsage]) runs for exactly as long as the plugin is on.
class PerformanceUnder extends StatefulWidget {
  const PerformanceUnder({super.key, required this.child, required this.navigator, this.statusBar = false, this.usage});
  final Widget child;

  /// The app's navigator: the row stands above it, so the log's page is opened on it.
  final GlobalKey<NavigatorState> navigator;

  /// On a phone: the row goes under the status bar, and the pages below are told that bar is already cleared.
  final bool statusBar;

  /// For a test: the readings to show, in place of the app's own.
  final AppUsage? usage;

  @override
  State<PerformanceUnder> createState() => _PerformanceUnderState();
}

class _PerformanceUnderState extends State<PerformanceUnder> {
  bool _on = false;
  AppUsage get _usage => widget.usage ?? AppUsage.instance;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppState.maybeOf(context);
    final registry = PluginRegistry.instance;
    final plugin = registry.plugins.whereType<PerformancePlugin>().firstOrNull;
    final on = !StoreBuild.on && app != null && plugin != null && registry.isOn(plugin, AppStore(app));
    if (on == _on) return;
    _on = on;
    if (on) {
      _usage.about = 'Uplink $appVersion on ${defaultTargetPlatform.name}';
      _usage.start();
    } else {
      _usage.stop();
    }
  }

  @override
  void dispose() {
    if (_on) _usage.stop();
    super.dispose();
  }

  void _openLog() {
    final nav = widget.navigator.currentState;
    if (nav == null) return;
    unawaited(
      nav.push<void>(
        PageRouteBuilder<void>(
          settings: const RouteSettings(name: 'performance-log'),
          pageBuilder: (context, _, _) => PerformanceLogPage(usage: _usage),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_on) return widget.child;
    final top = widget.statusBar ? MediaQuery.paddingOf(context).top : 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The bar's own ground under the status bar too, so the clock and the battery over it are on the page's colour
        // as they are on every page (bare, that strip was the window's black).
        ColoredBox(
          color: context.tokens.color('glacier-bg'),
          child: Padding(
            padding: EdgeInsets.only(top: top),
            child: PerformanceRow(usage: _usage, onLog: _openLog),
          ),
        ),
        Expanded(
          child: widget.statusBar ? MediaQuery.removePadding(context: context, removeTop: true, child: widget.child) : widget.child,
        ),
      ],
    );
  }
}

/// Copies [usage]'s log, and says so.
void copyPerformanceLog(BuildContext context, AppUsage usage) {
  unawaited(Clipboard.setData(ClipboardData(text: usage.text())));
  toast(context, 'Performance log copied');
}

/// The row itself: the processor, memory and frames now, the graph, the spikes, Log and Copy. A flat bar the whole
/// width of the window, straight under the title bar, with square corners and a hairline under it (Matt, 2026-11-24:
/// "the performance bar should be under the titlebar without rounded edges"). Its two buttons are the app's own
/// round icon buttons.
class PerformanceRow extends StatelessWidget {
  const PerformanceRow({super.key, required this.usage, required this.onLog});
  final AppUsage usage;
  final VoidCallback onLog;

  /// How tall the bar is: slim on a computer, a little more on a phone so its two buttons can be pressed.
  static const double height = 26;
  static const double touchHeight = 34;
  static double heightOf() => Sms.computer ? height : touchHeight;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(
      listenable: usage,
      builder: (context, _) {
        final high = heightOf();
        final now = usage.last;
        final cpu = now?.cpu;
        final busy = cpu != null && cpu >= AppUsage.spikeAt;
        final recording = usage.profile?.running == true;
        final quiet = t.color('app-ink-2');
        TextStyle words({Color? color, bool bold = false}) => pageText(
          t,
          t.fontSize('xs'),
          weight: bold ? 'semibold' : 'regular',
          color: color ?? quiet,
          mono: true,
        ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
        // Frames a second over the last reading: none while nothing on the screen changes, which is how it should be.
        final seconds = (now == null || now.seen ? AppUsage.every : AppUsage.awayEvery).inSeconds;
        final fps = now == null ? null : (now.frames / seconds).round();
        final memory = now?.memory;
        Widget gap() => SizedBox(width: t.space(3));
        // The app's own round icon buttons, as a page's header has (Matt, 2026-11-24: "the buttons on the performance
        // bar should fit the same standard button shapes we use in the app"), at the bar's size: IconTap, which is
        // Dial-Up's tool button under that look (drawn at its full size there and fitted to the bar).
        final box = high - 6;
        Widget press(String name, LucideIcon icon, String says, VoidCallback onPressed) => SizedBox.square(
          key: ValueKey('perf-$name'),
          dimension: box,
          child: FittedBox(
            child: IconTap(icon: icon, label: says, onPressed: onPressed, size: isBevelChrome(t) ? 24 : box * 0.6, box: box),
          ),
        );
        return Semantics(
          container: true,
          label: 'Performance',
          child: Container(
            key: const ValueKey('perf-row'),
            height: high,
            padding: EdgeInsets.symmetric(horizontal: t.space(3)),
            decoration: BoxDecoration(
              color: t.color('glacier-bg'),
              border: Border(
                bottom: BorderSide(color: t.color('app-rule'), width: t.len('glacier-hairline')),
              ),
            ),
            child: Row(
              children: [
                AppIcon(recording ? Lucide.activity : Lucide.gauge, size: 13, color: recording || busy ? t.danger : quiet, wash: false),
                SizedBox(width: t.space(2)),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, room) => Row(
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: room.maxWidth * .88),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'CPU ${AppUsage.cpuWords(cpu)}',
                                  key: const ValueKey('perf-cpu'),
                                  style: words(color: busy ? t.danger : t.color('app-ink'), bold: true),
                                ),
                                if (memory != null) ...[gap(), Text('${(memory / 1048576).round()} MB', style: words())],
                                if (fps != null) ...[gap(), Text('$fps fps', style: words())],
                                gap(),
                                if (recording)
                                  Text('REC ${usage.profile!.elapsedMs ~/ 1000}s', style: words(color: t.danger, bold: true))
                                else
                                  Text(
                                    '${usage.spikes} ${usage.spikes == 1 ? 'spike' : 'spikes'}',
                                    key: const ValueKey('perf-spikes'),
                                    style: words(color: usage.spikes > 0 ? t.danger : quiet, bold: usage.spikes > 0),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        // The processor over the readings kept (three minutes of them), to the top of the row at a whole core.
                        Expanded(
                          child: Padding(
                            padding: EdgeInsetsDirectional.only(start: t.space(3)),
                            child: SizedBox(
                              height: high - 10,
                              child: CustomPaint(
                                painter: _Graph([for (final s in usage.history) s.cpu ?? 0], line: t.color('app-accent'), busy: t.danger),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                gap(),
                press('Log', Lucide.scrollText, 'Open the performance log and profiler', onLog),
                SizedBox(width: t.space(1)),
                press('Copy', Lucide.copy, 'Copy the performance log', () => copyPerformanceLog(context, usage)),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The readings as bars from the left, newest at the right: a whole core fills the height, and a reading at a spike
/// is drawn in the warning colour.
class _Graph extends CustomPainter {
  _Graph(this.readings, {required this.line, required this.busy});
  final List<double> readings;
  final Color line, busy;

  @override
  void paint(Canvas canvas, Size size) {
    if (readings.isEmpty) return;
    final each = math.min(4.0, size.width / AppUsage.historyMost);
    final from = size.width - readings.length * each;
    for (var i = 0; i < readings.length; i++) {
      final share = (readings[i] / 100).clamp(0.0, 1.0);
      final high = math.max(1.0, share * size.height);
      canvas.drawRect(
        Rect.fromLTWH(from + i * each, size.height - high, math.max(1.0, each - 1), high),
        Paint()..color = readings[i] >= AppUsage.spikeAt ? busy : line.withValues(alpha: 0.7),
      );
    }
  }

  @override
  bool shouldRepaint(_Graph old) => !listEquals(old.readings, readings) || old.line != line || old.busy != busy;
}

class ProfilerSettingsRow extends StatelessWidget implements PaneRow {
  const ProfilerSettingsRow({super.key});

  @override
  Widget build(BuildContext context) => SettingRow(
    icon: AppIcon(Lucide.gauge, size: 18),
    label: 'Profiler and benchmark',
    hint: const Text('Record a slowdown, test the summary model or review your latest report.'),
    onPress: () => push<void>(context, (_) => PerformanceLogPage(usage: AppUsage.instance)),
  );
}

/// The recording belongs to the plugin, so the person can leave this page
/// and use the app normally while reproducing the problem.
class PerformanceLogPage extends StatelessWidget implements UsagePage {
  const PerformanceLogPage({super.key, required this.usage, this.send});
  final AppUsage usage;
  final FeedbackSend? send;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'settings/performance-log';

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GhostPage(
      title: 'Performance log',
      actions: [
        IconTap(icon: Lucide.copy, label: 'Copy the log', onPressed: () => copyPerformanceLog(context, usage)),
        IconTap(icon: Lucide.x, label: 'Clear log and profile', onPressed: usage.clear),
      ],
      body: ListenableBuilder(
        listenable: usage,
        builder: (context, _) {
          final lines = usage.log;
          final profile = usage.profile;
          void start(bool benchmark) =>
              usage.record(benchmark: benchmark, refreshHz: View.of(context).display.refreshRate.round(), screen: () => Analytics.instance.screen);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                flex: 2,
                fit: FlexFit.loose,
                child: SingleChildScrollView(
                  padding: EdgeInsets.symmetric(horizontal: t.space(4)),
                  child: SettingsPaneScope(
                    finder: SettingsFinder(),
                    child: PaneSection(
                      title: 'Profiler',
                      footer: Text(
                        profile?.running == true
                            ? 'Keep the app visible. An active model request may finish after you stop.'
                            : 'Only the latest recording is kept in memory. You choose whether to send it.',
                      ),
                      children: [
                        if (profile != null && profile.running)
                          SettingRow(
                            icon: AppIcon(Lucide.circleStop, size: 18),
                            label: 'Stop recording',
                            hint: Text('${profile.elapsedMs ~/ 1000} s · ${profile.summary}'),
                            onPress: usage.finishProfile,
                          )
                        else ...[
                          if (profile != null)
                            SettingRow(
                              icon: AppIcon(Lucide.fileText, size: 18),
                              label: 'Review report',
                              hint: Text(profile.summary),
                              onPress: () => push<void>(context, (_) => PerformanceReportPage(profile: profile, send: send)),
                            ),
                          SettingRow(
                            icon: AppIcon(Lucide.activity, size: 18),
                            label: 'Record 60 seconds',
                            hint: const Text('Go back and reproduce the slowdown. Open the log to stop early or review the recording.'),
                            disabled: !usage.running,
                            onPress: () => start(false),
                          ),
                          SettingRow(
                            icon: AppIcon(Lucide.brain, size: 18),
                            label: 'Benchmark summaries',
                            hint: const Text('Run three sample chats on your current model. This can take up to two minutes.'),
                            disabled: !usage.running,
                            onPress: () => start(true),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              Container(height: t.len('glacier-hairline'), color: t.color('app-rule')),
              Expanded(
                child: lines.isEmpty
                    ? Center(
                        child: Text('No log entries yet', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
                      )
                    // The newest at the foot, and the foot in sight: the list is drawn from its end.
                    : ListView.builder(
                        key: const ValueKey('perf-log'),
                        reverse: true,
                        padding: EdgeInsetsDirectional.fromSTEB(
                          t.space(4),
                          t.space(3),
                          t.space(4),
                          t.space(6) + MediaQuery.paddingOf(context).bottom,
                        ),
                        itemCount: lines.length,
                        itemBuilder: (context, i) {
                          final line = lines[lines.length - 1 - i];
                          final spike = line.contains('Spike:');
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text(
                              line,
                              style: pageText(t, t.fontSize('xs'), color: spike ? t.danger : t.color('app-ink'), mono: true, height: 1.35),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Preview the exact snapshot that will be copied or sent. No username,
/// screenshots or unstructured log lines are attached.
class PerformanceReportPage extends StatefulWidget implements UsagePage {
  const PerformanceReportPage({super.key, required this.profile, this.send});
  final ProfileSession profile;
  final FeedbackSend? send;

  @override
  String get usagePage => 'settings/performance-report';

  @override
  State<PerformanceReportPage> createState() => _PerformanceReportPageState();
}

class _PerformanceReportPageState extends State<PerformanceReportPage> {
  late final FeedbackReport _report = widget.profile.report(appVersion);
  bool _sending = false;
  String? _error, _ticket;

  Future<void> _send() async {
    if (_sending || _ticket != null) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final ticket = await (widget.send ?? sendFeedbackLive)(_report);
      if (mounted) setState(() => _ticket = ticket);
    } catch (error) {
      if (mounted) setState(() => _error = error is FeedbackError ? error.message : 'Could not send this report. Try again or copy it.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _report.text));
    if (mounted) toast(context, 'Performance report copied');
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final profile = widget.profile;
    final ticket = _ticket;
    final side = math.max(t.space(4), (MediaQuery.sizeOf(context).width - 680) / 2);
    return GhostPage(
      title: _report.title,
      actions: [IconTap(icon: Lucide.copy, label: 'Copy report', onPressed: _copy)],
      body: SettingsPaneScope(
        finder: SettingsFinder(),
        child: ListView(
          padding: EdgeInsets.fromLTRB(side, t.space(3), side, t.space(8) + MediaQuery.paddingOf(context).bottom),
          children: [
            Text(profile.summary, style: pageText(t, t.fontSize('md'), weight: 'semibold')),
            SizedBox(height: t.space(2)),
            Text(profile.details, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.5)),
            SizedBox(height: t.space(4)),
            PaneSection(
              description: const Text(
                'The report below includes app and device metrics, screen categories and model timings. It excludes messages, answers, usernames and the raw log. Feedback is signed with your device key.',
              ),
              children: [
                SettingRow(
                  icon: AppIcon(ticket == null ? Lucide.send : Lucide.check, size: 18),
                  label: ticket != null
                      ? 'Report sent'
                      : _sending
                      ? 'Sending…'
                      : 'Send report',
                  hint: Text(
                    ticket != null
                        ? (ticket.isEmpty ? 'Thanks for the report.' : 'Ticket $ticket')
                        : _error ?? feedbackGoesWords(Net.instance.hub?.url ?? Net.instance.hubUrl),
                  ),
                  disabled: _sending,
                  onPress: _sending || ticket != null ? null : _send,
                ),
              ],
            ),
            SizedBox(height: t.space(4)),
            if (profile.samples.length > 1) _ProfileTimeline(samples: profile.samples),
            Text(_report.text, style: pageText(t, t.fontSize('xs'), mono: true, height: 1.45)),
          ],
        ),
      ),
    );
  }
}

/// Use elapsed time for the horizontal axis. A late reading can cover
/// several seconds, and a final reading can cover just a fraction of one.
class _ProfileTimeline extends StatefulWidget {
  const _ProfileTimeline({required this.samples});
  final List<ProfileSample> samples;

  @override
  State<_ProfileTimeline> createState() => _ProfileTimelineState();
}

class _ProfileTimelineState extends State<_ProfileTimeline> {
  late ProfileSample selected = widget.samples.reduce((a, b) => a.score >= b.score ? a : b);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final samples = widget.samples;
    final cpu = samples.any((s) => s.cpu != null);
    final quiet = t.color('app-ink-2');
    final style = pageText(t, t.fontSize('xs'), color: quiet, height: 1.5);
    final peak = samples.map((s) => cpu ? s.cpu ?? 0 : s.lag).reduce(math.max);
    String seconds(int ms) => '${(ms / 1000).toStringAsFixed(1)} s';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(cpu ? 'App CPU · peak $peak% of one core' : 'Timer delay · peak $peak ms', style: pageText(t, t.fontSize('sm'), weight: 'semibold')),
        Text('The lower strip shows time spent on summaries. Select an interval to inspect it.', style: style),
        SizedBox(height: t.space(2)),
        LayoutBuilder(
          builder: (context, box) {
            void inspect(Offset position) {
              final ms = samples.last.at * position.dx / box.maxWidth;
              final next = samples.firstWhere((s) => s.at >= ms, orElse: () => samples.last);
              if (selected != next) setState(() => selected = next);
            }

            return MouseRegion(
              cursor: SystemMouseCursors.precise,
              onHover: (event) => inspect(event.localPosition),
              child: GestureDetector(
                key: const ValueKey('profile-chart'),
                behavior: HitTestBehavior.opaque,
                onTapDown: (event) => inspect(event.localPosition),
                onHorizontalDragUpdate: (event) => inspect(event.localPosition),
                child: SizedBox(
                  height: 80,
                  child: CustomPaint(
                    painter: _TimelinePainter(samples, selected, cpu, peak, t.color('app-accent'), t.color('app-rule'), t.color('app-ink')),
                  ),
                ),
              ),
            );
          },
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('0 s', style: style),
            Text(seconds(samples.last.at), style: style),
          ],
        ),
        Text(
          [
            seconds(selected.at),
            selected.area,
            if (selected.cpu != null) '${selected.cpu}% CPU',
            if (selected.memory != null) '${selected.memory} MiB',
            '${selected.lag} ms delay',
            '${selected.slow} over budget',
            '${selected.summaryMs} ms summarizing',
          ].join(' · '),
          style: style,
        ),
        SizedBox(height: t.space(5)),
      ],
    );
  }
}

class _TimelinePainter extends CustomPainter {
  _TimelinePainter(this.samples, this.selected, this.cpu, this.peak, this.accent, this.rule, this.ink);
  final List<ProfileSample> samples;
  final ProfileSample selected;
  final bool cpu;
  final int peak;
  final Color accent, rule, ink;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    final base = size.height - 12;
    canvas.drawRect(Rect.fromLTWH(0, base + 4, size.width, 8), paint..color = rule);
    var previous = 0;
    for (final s in samples) {
      final x = size.width * previous / samples.last.at;
      final width = size.width * (s.at - previous) / samples.last.at;
      final height = base * (cpu ? s.cpu ?? 0 : s.lag) / math.max(1, peak);
      final fraction = (s.summaryMs / (s.at - previous)).clamp(0.0, 1.0);
      if (s == selected) canvas.drawRect(Rect.fromLTWH(x, 0, width, base), paint..color = ink.withValues(alpha: 0.09));
      canvas.drawRect(Rect.fromLTWH(x, base - height, width * .88, height), paint..color = s == selected ? ink : accent);
      if (fraction > 0) canvas.drawRect(Rect.fromLTWH(x, base + 4, width, 8), paint..color = accent.withValues(alpha: fraction));
      previous = s.at;
    }
  }

  @override
  bool shouldRepaint(_TimelinePainter old) => selected != old.selected || accent != old.accent || ink != old.ink || rule != old.rule;
}
