import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ghost_messaging/ui/interaction_motion.dart';
import 'package:ghost_messaging/ui/motion_preview.dart';
import 'motion_studies.dart';

const _mint = Color(0xff86edc5);
const _muted = Color(0xffa5a7b0);
const _surface = Color(0xff1c1d21);
const _rule = Color(0xff35363b);

Study get initialStudy => studies.where((s) => s.target.name == Uri.base.queryParameters['motion']).firstOrNull ?? studies.first;

class MotionBench extends StatefulWidget {
  const MotionBench({
    super.key,
    required this.child,
    required this.scene,
    required this.open,
    required this.onBrowse,
    required this.onExit,
  });
  final String scene;
  final Widget child;
  final Future<void> Function(String) open;
  final Future<void> Function() onBrowse;
  final VoidCallback onExit;

  @override
  State<MotionBench> createState() => _MotionBenchState();
}

class _MotionBenchState extends State<MotionBench> with SingleTickerProviderStateMixin {
  final director = MotionDirector();
  late final progress = AnimationController(vsync: this);
  Study study = initialStudy;
  int generation = 0;
  Timer? timer;
  bool touring = false, missing = false, busy = false;
  bool get reduced => UiMotion.of(context) == UiMotion.off;
  int get index => studies.indexOf(study);
  String get number => (index + 1).toString().padLeft(2, '0');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      touring = !reduced && Uri.base.queryParameters['play'] == 'all';
      select(study, initial: true);
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    progress.dispose();
    super.dispose();
  }

  void pause() {
    generation++;
    timer?.cancel();
    if (touring) setState(() => touring = false);
  }

  // Frame setup, nested navigators and fixture reads can finish on different
  // frames. Wait for a visible anchor, keeping late callbacks out of new scenes.
  Future<void> select(Study next, {bool reset = false, bool initial = false}) async {
    if (busy) return;
    timer?.cancel();
    final id = ++generation;
    progress.reset();
    director.stop();
    final change = reset || widget.scene != next.scene;
    final resized = _studyWidth(study) != _studyWidth(next);
    setState(() {
      study = next;
      busy = change;
      missing = false;
    });
    if (change) {
      await widget.open(next.scene);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      setState(() => busy = false);
    }
    if (resized && !change) await WidgetsBinding.instance.endOfFrame;
    if (change || initial || resized) await Future<void>.delayed(Duration(milliseconds: initial ? 800 : 450));
    if (!mounted || generation != id || !director.enabled || reduced) return;
    int hits = 0;
    for (int attempt = 0; attempt < 12; attempt++) {
      if (!mounted || generation != id) return;
      hits = director.replay(next);
      if (hits > 0) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!mounted || generation != id) return;
    debugPrint('Motion $number · ${next.target.name} · $hits visible');
    if (hits == 0) {
      setState(() => missing = true);
    } else {
      progress.duration = Duration(milliseconds: ((next.ms + (hits - 1) * stagger) / director.speed).round());
      progress.forward(from: 0);
    }
    if (touring) {
      timer = Timer(Duration(milliseconds: 2100 + (next.duration / director.speed).round()), () {
        if (index == studies.length - 1) {
          pause();
        } else {
          step(1);
        }
      });
    }
  }

  void step(int amount) => select(studies[(index + amount) % studies.length]);

  void tour() {
    if (touring) return pause();
    setState(() => touring = true);
    select(index == studies.length - 1 ? studies.first : study, reset: missing);
  }

  Future<void> library() async {
    pause();
    final chosen = await showDialog<Study>(context: context, builder: (_) => _Library(study));
    if (chosen != null && mounted) select(chosen, reset: chosen == study && missing);
  }

  Future<void> browse() async {
    pause();
    await widget.onBrowse();
    if (!mounted) return;
    final match = studies.where((s) => s.scene == widget.scene).firstOrNull;
    if (match != null && widget.scene != study.scene) {
      await select(match);
    }
  }

  void toggle() {
    pause();
    setState(() => director.enabled = !director.enabled);
    if (director.enabled) {
      select(study);
    } else {
      director.stop();
      progress.reset();
    }
  }

  // Keep the app at its native width whenever possible. If this control
  // only exists beside another pane, fit that desktop layout into the view.
  double _studyWidth(Study item) => switch (item.target) {
    Target.markRead ||
    Target.circle ||
    Target.member ||
    Target.pins ||
    Target.fileMode ||
    Target.folder ||
    Target.document ||
    Target.inspector ||
    Target.upload => 1240,
    Target.rail || Target.search || Target.unread || Target.network || Target.channel || Target.profile || Target.settings => 940,
    _ => 0,
  };

  Widget _stage(BuildContext context, BoxConstraints box) {
    final width = math.max(box.maxWidth, widget.scene == study.scene ? _studyWidth(study) : 0.0);
    final height = width == box.maxWidth ? box.maxHeight : (box.maxHeight * width / box.maxWidth).clamp(700.0, 1100.0);
    return ColoredBox(
      color: const Color(0xff0d0d0f),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: width,
          height: height,
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(size: Size(width, height)),
            child: MotionPreview(wrap: director.wrap, child: widget.child),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) => _controls(box.maxWidth));

  Widget _controls(double width) {
    final small = width < 720;
    final tight = width < 480;
    final enabled = director.enabled && !reduced;
    final hint = reduced
        ? 'Motion is disabled by your system or appearance settings.'
        : !director.enabled
        ? 'Proposed animations off. Use the app to compare.'
        : widget.scene != study.scene && !busy
        ? 'Exploring ${widget.scene}. Replay returns to ${study.scene}.'
        : missing
        ? 'Control out of view. Reopen the screen to play this study.'
        : study.hint;
    final actions = enabled && !busy;
    Widget icon(IconData icon, String tip, VoidCallback? tap, {bool active = false}) => IconButton(
      onPressed: tap,
      tooltip: tip,
      iconSize: icon == Icons.toggle_on || icon == Icons.toggle_off_outlined ? 26 : 19,
      style: IconButton.styleFrom(
        foregroundColor: active ? _mint : const Color(0xffdadce2),
        minimumSize: const Size.square(36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(icon),
    );
    final details = Text(
      hint,
      maxLines: small ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 13, color: missing && enabled ? const Color(0xffffce8a) : const Color(0xffccced4)),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true, shift: true): () => step(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true, shift: true): () => step(1),
        const SingleActivator(LogicalKeyboardKey.keyR, alt: true, shift: true): () => select(study, reset: missing),
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true, shift: true): library,
      },
      child: Scaffold(
        backgroundColor: _surface,
        body: SafeArea(
          child: Column(
            children: [
              Container(
                height: 50,
                padding: EdgeInsets.symmetric(horizontal: tight ? 4 : 14),
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: _rule)),
                ),
                child: Row(
                  children: [
                    if (!small) ...[
                      const Icon(Icons.animation, color: _mint, size: 21),
                      const SizedBox(width: 8),
                      const Text('Uplink Motion', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, letterSpacing: -.3)),
                      const VerticalDivider(indent: 15, endIndent: 15, width: 30, color: _rule),
                    ],
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: busy ? null : library,
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white,
                            backgroundColor: const Color(0xff2a2b30),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                number,
                                style: const TextStyle(color: _mint, fontSize: 12, fontWeight: FontWeight.w600),
                              ),
                              if (!tight) Text(' / ${studies.length}', style: const TextStyle(color: _muted, fontSize: 12)),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(
                                  study.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 14),
                                ),
                              ),
                              const SizedBox(width: 7),
                              const Icon(Icons.keyboard_arrow_down, size: 17),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (width > 820)
                      TextButton.icon(
                        onPressed: busy ? null : browse,
                        style: TextButton.styleFrom(foregroundColor: _muted),
                        icon: const Icon(Icons.grid_view_outlined, size: 15),
                        label: const Text('All screens'),
                      ),
                    if (small) const SizedBox(width: 4),
                    icon(Icons.refresh, 'Reopen this study', busy ? null : () => select(study, reset: true)),
                    if (!tight) const VerticalDivider(indent: 15, endIndent: 15, width: 16, color: _rule),
                    if (!small) Text(enabled ? 'Preview on' : 'Preview off', style: const TextStyle(fontSize: 12, color: _muted)),
                    icon(
                      enabled ? Icons.toggle_on : Icons.toggle_off_outlined,
                      'Toggle proposed motion',
                      reduced || busy ? null : toggle,
                      active: enabled,
                    ),
                    icon(Icons.close, 'Return to Studio', widget.onExit),
                  ],
                ),
              ),
              Expanded(
                child: Listener(
                  onPointerDown: (_) {
                    if (touring) pause();
                  },
                  child: LayoutBuilder(builder: _stage),
                ),
              ),
              AnimatedBuilder(
                animation: progress,
                builder: (context, _) => LinearProgressIndicator(
                  value: progress.isCompleted ? 0 : progress.value,
                  minHeight: 1.5,
                  color: _mint,
                  backgroundColor: _rule,
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(tight ? 4 : 14, small ? 6 : 9, tight ? 4 : 14, 9),
                child: Column(
                  children: [
                    if (small)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
                        child: SizedBox(height: 38, child: Center(child: details)),
                      ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        icon(Icons.chevron_left, 'Previous study', busy ? null : () => step(-1)),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: _mint,
                            foregroundColor: const Color(0xff0a2920),
                            minimumSize: const Size(0, 36),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: EdgeInsets.symmetric(horizontal: tight ? 10 : 16),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                          ),
                          onPressed: actions ? () => select(study, reset: missing) : null,
                          icon: Icon(missing ? Icons.refresh : Icons.replay, size: 17),
                          label: Text(missing ? 'Reopen' : 'Replay', style: const TextStyle(fontWeight: FontWeight.w600)),
                        ),
                        icon(Icons.chevron_right, 'Next study', busy ? null : () => step(1)),
                        if (!small) ...[
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${study.scene}   ·   ${study.ms} ms',
                                  maxLines: 1,
                                  style: const TextStyle(color: _muted, fontSize: 11.5),
                                ),
                                const SizedBox(height: 2),
                                details,
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        icon(
                          Icons.center_focus_strong_outlined,
                          'Outline the control during replay',
                          actions
                              ? () {
                                  setState(() => director.locate = !director.locate);
                                  select(study, reset: missing);
                                }
                              : null,
                          active: director.locate,
                        ),
                        PopupMenuButton<double>(
                          tooltip: 'Playback speed',
                          color: _surface,
                          enabled: actions,
                          initialValue: director.speed,
                          itemBuilder: (_) => [
                            for (final speed in [1.0, .5, .25]) PopupMenuItem(value: speed, child: Text(speedLabel(speed))),
                          ],
                          onSelected: (v) {
                            setState(() => director.speed = v);
                            select(study, reset: missing);
                          },
                          child: SizedBox(
                            width: 57,
                            height: 36,
                            child: Center(
                              child: Text(speedLabel(director.speed), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                            ),
                          ),
                        ),
                        if (tight)
                          icon(
                            touring ? Icons.pause : Icons.play_arrow,
                            touring ? 'Pause' : 'Play all',
                            actions ? tour : null,
                            active: touring,
                          )
                        else
                          TextButton.icon(
                            onPressed: actions ? tour : null,
                            icon: Icon(touring ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 18),
                            style: TextButton.styleFrom(foregroundColor: touring ? _mint : Colors.white),
                            label: Text(touring ? 'Pause' : 'Play all'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String speedLabel(double v) => v == 1 ? '1×' : '$v×';
}

class _Library extends StatefulWidget {
  const _Library(this.current);
  final Study current;
  @override
  State<_Library> createState() => _LibraryState();
}

class _LibraryState extends State<_Library> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final filtered = studies.where((s) => '${s.scene} ${s.title} ${s.hint}'.toLowerCase().contains(query)).toList();
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 32),
      backgroundColor: _surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500, maxHeight: 640),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 6),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('Motion studies', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                  ),
                  IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, size: 18)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: TextField(
                autofocus: MediaQuery.sizeOf(context).width > 600,
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search, size: 19),
                  hintText: 'Search screens and interactions',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                  fillColor: const Color(0xff2a2b30),
                  filled: true,
                ),
                onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
                onSubmitted: (_) {
                  if (filtered.isNotEmpty) Navigator.pop(context, filtered.first);
                },
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? const Center(child: Text('No matching studies'))
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
                      children: [
                        for (final item in filtered)
                          ListTile(
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                            selectedColor: _mint,
                            selectedTileColor: _mint.withValues(alpha: .08),
                            selected: widget.current == item,
                            leading: Icon(item.icon, size: 20),
                            title: Text(item.title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
                            subtitle: Text(item.scene, style: const TextStyle(fontSize: 12, color: _muted)),
                            trailing: Text(
                              (studies.indexOf(item) + 1).toString().padLeft(2, '0'),
                              style: const TextStyle(fontSize: 12, color: _muted),
                            ),
                            onTap: () => Navigator.pop(context, item),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
