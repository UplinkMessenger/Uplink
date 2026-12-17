import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show FrameTiming;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../art/app_icon.dart';
import '../art/lucide.g.dart';
import '../circles/circles.dart';
import '../kit/settings_type.dart';
import '../voice/channels.dart';
import 'common.dart';
import 'fx_cache.dart';
import 'shell.dart';

/// A developer can exercise the actual room subscriptions and navigate the
/// app during replay. Never clear the account, keys, outbox or stored history.
void chooseSync(BuildContext context) {
  final circles = Circles.instance;
  final voice = Voice.instance;
  final shell = AppShell.maybeOf(context);
  if (shell == null || voice.route == null) {
    toast(context, 'Connect to the relay server first.');
    return;
  }
  if (circles.all.isEmpty && !voice.channels.any((c) => c.hangout)) {
    toast(context, 'Join a circle or space first.');
    return;
  }
  void run(Circle? selected) {
    if (!context.mounted || !shell.mounted) return;
    final circle = selected == null
        ? circles.all.firstOrNull
        : circles.bySeed(selected.seed);
    if (selected != null && circle == null) return;
    final channels = selected == null ? voice.channels : selected.channels;
    final targets = selected == null ? circles.all : [selected];
    final rooms = [
      for (final c in channels)
        if (c.hangout) voice.heldHangout(c),
    ];
    final route = voice.route;
    if (route == null || (targets.isEmpty && rooms.every((r) => r == null))) {
      toast(context, 'Wait for the spaces to connect.');
      return;
    }
    final ids = {
      for (final c in targets) c.room,
      for (final room in rooms) ?room?.hubRoom,
    };
    final overlay = Overlay.of(context, rootOverlay: true);
    _watch?.remove();
    _watch?.dispose();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _SyncWatch(
        packets: route.packets.where((p) => ids.contains(p.room)),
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
  int _frames = 0, _slow = 0, _peak = 0;
  double _hz = 60;
  int _seconds = 0;
  bool _bottom = false;

  @override
  void initState() {
    super.initState();
    _packets = widget.packets.listen((_) => _received++);
    WidgetsBinding.instance.addTimingsCallback(_timings);
    _tick = Timer.periodic(
      const Duration(milliseconds: 200),
      (timer) {
        // Fast feedback on opening, then one update a second for long runs.
        if (timer.tick <= 5 || timer.tick % 5 == 0) {
          setState(() => _seconds = timer.tick ~/ 5);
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
    _hz = rate > 0 ? rate : 60;
  }

  void _timings(List<FrameTiming> batch) {
    for (final frame in batch) {
      final longest = math.max(
        frame.buildDuration.inMicroseconds,
        frame.rasterDuration.inMicroseconds,
      );
      _peak = math.max(_peak, longest);
      if (longest > 1000000 / _hz) _slow++;
      _frames++;
    }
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
    final status = _failed > 0 ? 'Incomplete' : _ready < _total ? 'Syncing' : 'Watching sync';
    final stats = _frames == 0
        ? 'Measuring frames…'
        : '$_slow/$_frames slow · ${(_peak / 1000).toStringAsFixed(1)} ms peak · ${_hz.round()} Hz';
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
                    child: GestureDetector(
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
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  label: 'Close sync monitor',
                  child: GlacierPressable(
                    onPressed: widget.close,
                    builder: (_, _) => SizedBox.square(
                      dimension: 44,
                      child: Center(
                        child: AppIcon(
                          Lucide.x,
                          size: 18,
                          color: t.color('app-ink'),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
