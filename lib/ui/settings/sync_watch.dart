import 'dart:async';
import 'dart:ui' show FrameTiming;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../circles/circles.dart';
import '../../kit/settings_type.dart';
import '../../voice/channels.dart';
import '../common/common.dart';
import '../look/fx_cache.dart';
import '../shell/shell.dart';

/// A developer can exercise the actual room subscriptions and navigate the
/// app during replay. Never clear the account, keys, outbox or stored history.
void chooseSync(BuildContext context) {
  final circles = Circles.instance;
  final voice = Voice.instance;
  final shell = AppShell.maybeOf(context);
  final need = core.diagnosticsSync(
    online: shell != null && voice.route != null,
    circles: circles.all.isNotEmpty,
    spaces: core.settingsCount([for (final c in voice.channels) c.hangout]) > 0,
    ready: false,
    chosen: false,
  );
  if (shell == null || need == core.SyncNeed.connection) {
    toast(context, 'Connect to the relay server first.');
    return;
  }
  if (need == core.SyncNeed.spaces) {
    toast(context, 'Join a circle or space first.');
    return;
  }
  void run(Circle? selected) {
    if (!context.mounted || !shell.mounted) return;
    final circlesNow = circles.all;
    final index = core.inspectionCircle([for (final c in circlesNow) c.seed], selected?.seed);
    if (selected != null && index == null) return;
    final circle = index == null ? null : circlesNow[index];
    final channels = selected?.channels ?? voice.channels;
    final targets = selected == null ? circlesNow : [selected];
    final rooms = [
      for (final i in core.windowIndexes([for (final c in channels) c.hangout]))
        voice.heldHangout(channels[i]),
    ];
    final route = voice.route;
    final replay = core.inspectionReplay(
      online: route != null, circles: [for (final c in targets) c.room], spaces: [for (final room in rooms) room?.hubRoom],
    );
    if (route == null || !replay.ready) {
      toast(context, 'Wait for the spaces to connect.');
      return;
    }
    // History arrives in bursts for one room. Cache only the last answer
    // for this immutable selection, with no packet bodies or sender data.
    String? lastRoom;
    var accepted = false;
    bool accepts(String room) {
      if (lastRoom != room) {
        accepted = core.inspectionPacket(replay.rooms, room);
        lastRoom = room;
      }
      return accepted;
    }
    final overlay = Overlay.of(context, rootOverlay: true);
    _watch?.remove();
    _watch?.dispose();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _SyncWatch(
        packets: route.packets.where((p) => accepts(p.room)),
        refresh: () {
          PaintingBinding.instance.imageCache.clear();
          FxCache.clear();
          final tasks = [
            for (final c in targets) circles.resyncManifest(c),
            for (final room in rooms)
              room?.resyncHistory() ?? Future.value(false),
          ];
          // Establish the loading states before choosing the destination.
          if (shell.mounted) {
            if (circle != null) {
              shell.openCircle(circle);
            } else {
              shell.go('messages');
            }
          }
          return tasks;
        },
        close: () {
          entry.remove();
          entry.dispose();
          if (_watch == entry) _watch = null;
        },
      ),
    );
    _watch = entry;
    overlay.insert(entry);
  }

  showChoices(
    context,
    title:
        'Clear image and sync caches, then request history from the relay. Saved messages and drafts stay on this device.',
    choices: [
      Choice('All circles and spaces', Lucide.refreshCw, () => run(null)),
      for (final circle in circles.all)
        Choice(circle.name, Lucide.circleDot, () => run(circle)),
    ],
  );
}

/// Keep the cold-start monitor above the navigator. Startup may replace
/// routes before the first sync finishes, especially on a desktop relaunch.
class ColdSyncWatch extends StatelessWidget {
  const ColdSyncWatch({super.key, required this.child, required this.progress, required this.visible, required this.onDismiss});
  final Widget child;
  final String Function() progress;
  final bool visible;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      if (visible) _SyncWatch(progress: progress, close: onDismiss),
    ],
  );
}

OverlayEntry? _watch;

/// Collect engine timings without rebuilding on every frame or every packet.
/// A join acknowledges a subscription, not the final packet. Keep measuring
/// until dismissed, including late batches after the first page is usable.
class _SyncWatch extends StatefulWidget {
  const _SyncWatch({
    this.packets = const Stream.empty(),
    this.refresh,
    this.progress,
    required this.close,
  });
  final Stream<Object> packets;
  final List<Future<bool>> Function()? refresh;
  final String Function()? progress;
  final VoidCallback close;

  @override
  State<_SyncWatch> createState() => _SyncWatchState();
}

class _SyncWatchState extends State<_SyncWatch> {
  late final StreamSubscription<Object> _packets;
  late final Timer _tick;
  int _total = 0, _ready = 0, _failed = 0, _received = 0;
  core.InspectionTotals _totals = (frames: 0, slow: 0, peak: 0);
  double _hz = 60;
  int _seconds = 0;
  bool _bottom = false;

  @override
  void initState() {
    super.initState();
    _packets = widget.packets.listen((_) => _received++);
    WidgetsBinding.instance.addTimingsCallback(_timings);
    _tick = Timer.periodic(
      Duration(milliseconds: core.panelTiming().status),
      (timer) {
        // Fast feedback on opening, then one update a second for long runs.
        if (core.panelSyncTick(timer.tick) case final seconds?) {
          setState(() => _seconds = seconds);
        }
      },
    );
    final refresh = widget.refresh;
    if (refresh == null) {
      _bottom = true;
      return;
    }
    // Start outside build. Notifying the live rooms rebuilds their pages.
    scheduleMicrotask(() async {
      if (!mounted) return;
      final tasks = refresh();
      _total = tasks.length;
      await Future.wait(
        tasks.map((task) async {
          if (await task) {
            _ready++;
          } else {
            _failed++;
          }
        }),
      );
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rate = View.of(context).display.refreshRate;
    _hz = core.inspectionHz(rate);
  }

  void _timings(List<FrameTiming> batch) {
    _totals = core.inspectionFrames(previous: _totals, rate: _hz, batch: [
      for (final frame in batch) (build: frame.buildDuration.inMicroseconds, raster: frame.rasterDuration.inMicroseconds),
    ]);
  }

  @override
  void dispose() {
    _tick.cancel();
    unawaited(_packets.cancel());
    WidgetsBinding.instance.removeTimingsCallback(_timings);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final progress = widget.progress;
    final status = switch (core.inspectionStatus(total: _total, ready: _ready, failed: _failed)) {
      core.InspectionStatus.incomplete => 'Incomplete',
      core.InspectionStatus.syncing => 'Syncing',
      core.InspectionStatus.watching => 'Watching sync',
    };
    final (frames: frames, slow: slow, peak: peak) = _totals;
    final stats = frames == 0
        ? 'Measuring frames…'
        : '$slow/$frames slow · ${(peak / 1000).toStringAsFixed(1)} ms peak · ${_hz.round()} Hz';
    final text = pageText(t, t.fontSize('xs'), color: t.color('app-ink'));
    return SafeArea(
      child: Align(
        alignment: _bottom ? Alignment.bottomCenter : Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.all(t.space(3)),
          child: DecoratedBox(
            key: const ValueKey('sync-watch'),
            decoration: BoxDecoration(
              color: t.color('app-paper-2'),
              borderRadius: BorderRadius.circular(t.radius('lg')),
              border: Border.all(color: t.color('app-rule')),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x20000000),
                  blurRadius: 12,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Semantics(
                    button: true,
                    hint: 'Move to the other edge',
                    child: HoverTarget(child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _bottom = !_bottom),
                      child: Padding(
                        padding: EdgeInsetsDirectional.fromSTEB(
                          t.space(3),
                          t.space(2),
                          0,
                          t.space(2),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              progress == null
                                  ? '$status · ${_seconds}s · $_ready/$_total rooms · $_received packets'
                                  : 'Watching sync · ${_seconds}s · ${progress()}',
                              style: text.copyWith(fontWeight: FontWeight.w600),
                            ),
                            Text(stats, style: text),
                          ],
                        ),
                      ),
                    )),
                  ),
                ),
                IconTap(icon: Lucide.x, label: 'Close sync monitor', size: 18, onPressed: widget.close),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
