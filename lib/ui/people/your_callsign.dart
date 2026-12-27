import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show PointMode;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/graphite.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../me/me.dart';
import '../../app/sounds.dart';
import '../calls/call_sign.dart';
import '../account/computers.dart' show PairButton;
import 'profile_card.dart' show ProfileFace;
import '../inbox/signal_entry.dart' show SignalLink;

/// Only the four pitches and their timing are displayed. A rename doesn't
/// change a signed-in account's tune. A local profile can use its handle.
String get _callsignOwner => Me.instance.callsignOwner;
String get myCallsignKey => Me.instance.callsignKey(_callsignOwner);

Future<void> showYourCallsign(NavigatorState navigator, {bool welcome = false, bool once = false}) async {
  if (!navigator.mounted) return;
  final me = Me.instance;
  await me.refreshCallsignOwner();
  if (!navigator.mounted || myCallsignKey.isEmpty) return;
  final key = myCallsignKey;
  final owner = _callsignOwner;
  if ((once || welcome) && me.hasSeenCallsign(owner)) return;
  final name = me.shownName.isEmpty ? me.username ?? 'You'.t : me.shownName;
  final closed = navigator.push(PageRouteBuilder<void>(
    settings: const RouteSettings(name: 'your-callsign'),
    opaque: false,
    barrierColor: navigator.context.tokens.sheetScrim,
    barrierDismissible: !welcome,
    barrierLabel: welcome ? null : 'Close'.t,
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 160),
    transitionsBuilder: (context, animation, _, child) =>
        MediaQuery.disableAnimationsOf(context) || context.tokens.reducedMotion
            ? child : FadeTransition(opacity: animation, child: child),
    pageBuilder: (_, _, _) => SafeArea(
      key: const ValueKey('callsign-popup'),
      child: _Reveal(sign: CallSign(key), name: name, welcome: welcome),
    ),
  ));
  // Claim the introduction synchronously so the signup and delayed app
  // startup paths cannot present it twice. Manual replays are always allowed.
  await me.markCallsignSeen(owner);
  await closed;
}

/// The same miniature score is used in the editor and Settings › Me.
class YourCallsign extends StatelessWidget implements PaneFindable {
  const YourCallsign({super.key});

  @override
  List<(String, String)> get findable => [('Your callsign'.t, 'Play callsign'.t)];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Me.instance,
    builder: (context, _) => _tile(context),
  );

  Widget _tile(BuildContext context) {
    final t = context.tokens;
    final accent = t.color('app-accent');
    final me = Me.instance;
    final sign = CallSign(myCallsignKey);
    return SettingsFindableMark(name: 'Your callsign'.t, child: GlacierPressable(
      key: const ValueKey('profile-callsign'),
      semanticLabel: 'Play callsign'.t,
      onPressed: () => unawaited(showYourCallsign(Navigator.of(context, rootNavigator: true))),
      builder: (context, state) => GlacierFocusRing(
        visible: state.focused, radius: 16,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: t.color('app-paper-2'),
            border: Border.all(color: state.pressed ? accent : t.controlRule),
          ),
          child: Row(children: [
            SignMark(name: sign.name, size: 66, colour: accent, still: true,
              child: ProfileFace(name: me.shownName, picture: me.pictureSharp, size: 44)),
            const SizedBox(width: 16),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Your callsign'.t, style: pageText(t, 16, weight: 'bold', color: t.color('app-ink'))),
              const SizedBox(height: 6),
              _Score(sign, accent),
            ])),
            const SizedBox(width: 12),
            DecoratedBox(
              decoration: BoxDecoration(shape: BoxShape.circle, color: accent),
              child: Padding(padding: const EdgeInsets.all(11), child: AppIcon(Lucide.play, size: 18, color: t.color('app-on-accent'), wash: false)),
            ),
          ]),
        ),
      ),
    ));
  }
}

class _Reveal extends StatefulWidget {
  const _Reveal({required this.sign, required this.name, required this.welcome});
  final CallSign sign;
  final String name;
  final bool welcome;

  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> with TickerProviderStateMixin {
  late CallSign _sign = widget.sign;
  late final _clock = AnimationController(vsync: this, duration: _duration);
  Duration get _duration => Duration(milliseconds: (_sign.length * 1000).round());
  final _owner = _callsignOwner;
  final _history = <String>[];
  late final _dust = AnimationController(vsync: this, duration: const Duration(seconds: 48));
  ({Uint8List phrase, List<Uint8List> strikes})? _audio;
  int? _solo;
  Timer? _release;
  Timer? _start;
  int _play = 0;
  bool _ready = false;
  bool get _muted => !Sounds.instance.on || Sounds.instance.quiet == 0;
  bool get _still => MediaQuery.disableAnimationsOf(context) || context.tokens.reducedMotion;

  @override
  void initState() {
    super.initState();
    Me.instance.addListener(_syncSign);
    unawaited(_prepare(initial: true));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_still) {
      _dust.stop();
    } else if (!_dust.isAnimating) {
      _dust.repeat();
    }
  }

  Future<void> _prepare({bool initial = false, bool save = false}) async {
    final current = _sign;
    // The sample bank can already be in memory. Wait for the profile change
    // before checking ownership, or a quick render leaves Undo disabled.
    if (save) {
      await Me.instance.setCallsignKey(_owner, current.name);
      if (!mounted || !identical(current, _sign) || !_ownsSign) return;
    }
    ({Uint8List phrase, List<Uint8List> strikes})? audio;
    try {
      audio = await current.prepare();
    } catch (_) {
      // The mark remains available offline even if the sample could not load.
    }
    if (!mounted || !identical(current, _sign) || !_ownsSign) return;
    setState(() {
      _audio = audio;
      _ready = true;
    });
    // Only automatic playback waits for the entrance transition. Pressing a
    // key or replaying cancels that timer and plays the prepared PCM directly.
    if (initial) {
      _start = Timer(const Duration(milliseconds: 260), _replay);
    } else {
      _replay();
    }
  }

  void _note(int index) {
    if (!_ready || !_ownsSign) return;
    _start?.cancel();
    _release?.cancel();
    _clock.stop();
    final strike = _audio?.strikes[index];
    if (strike != null && !_muted) Sounds.instance.playCallsign(strike);
    setState(() {
      _solo = index;
      _play = 0;
    });
    _release = Timer(const Duration(milliseconds: 320), () => setState(() => _solo = null));
  }

  bool get _ownsSign => _owner == _callsignOwner && myCallsignKey == _sign.name;

  void _change({bool undo = false}) {
    final change = core.screenSignChange(current: _sign.name, history: _history, undo: undo, ready: _ready, owns: _ownsSign);
    if (change == null) return;
    _history..clear()..addAll(change.history);
    _replaceSign(CallSign(change.next), local: true);
  }

  void _syncSign() {
    if (!mounted || _owner != _callsignOwner || _sign.name == myCallsignKey) return;
    _history.clear();
    _replaceSign(CallSign(myCallsignKey), local: false);
  }

  void _replaceSign(CallSign next, {required bool local}) {
    _start?.cancel();
    _release?.cancel();
    Sounds.instance.stopCallsign();
    _clock.stop();
    setState(() {
      _sign = next;
      _clock.duration = _duration;
      _solo = null;
      _audio = null;
      _ready = false;
    });
    unawaited(_prepare(save: local));
  }

  void _replay() {
    if (!_ownsSign || ModalRoute.of(context)?.isCurrent != true) return;
    _start?.cancel();
    _release?.cancel();
    setState(() {
      _solo = null;
      _play++;
    });
    if (!_still) _clock.forward(from: 0);
    final wav = _audio?.phrase;
    if (wav != null && !_muted) Sounds.instance.playCallsign(wav);
  }

  @override
  void dispose() {
    Me.instance.removeListener(_syncSign);
    _start?.cancel();
    _release?.cancel();
    if (_play > 0 || _solo != null) Sounds.instance.stopCallsign();
    _dust.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final accent = t.color('app-accent');
    final still = _still;
    return LayoutBuilder(builder: (context, box) {
      final size = (box.maxHeight * .33).clamp(144.0, 242.0).clamp(0.0, box.maxWidth * .64);
      return Center(child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Container(
          key: const ValueKey('callsign-panel'),
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          decoration: BoxDecoration(
            color: t.color('app-raised'),
            borderRadius: BorderRadius.circular(32),
            border: Border.all(color: t.controlRule),
            boxShadow: t.shadow('glacier-shadow-2'),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Semantics(header: true, child: Text('Your callsign'.t, textAlign: TextAlign.center,
                style: pageText(t, 16, weight: 'semibold', color: t.color('app-ink')))),
            SizedBox(width: double.infinity, height: size + 36, child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(child: RepaintBoundary(child: CustomPaint(painter: _OrbitDust(_dust, _clock, _sign, _solo, still, accent)))),
                SignMark(
                  key: ValueKey(_play), name: _sign.name, size: size, colour: accent,
                  still: still || _play == 0, showTracks: true,
                  solo: _solo,
                ),
              ],
            )),
            Text(widget.name, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: pageText(t, 32, height: 1.15, weight: 'bold', color: t.color('app-ink'))),
            const SizedBox(height: 10),
            _Keys(sign: _sign, clock: still || _play == 0 ? null : _clock, solo: _solo, press: _ready ? _note : null),
            const SizedBox(height: 16),
            Text('These four notes are your audio fingerprint. Friends hear them when you send a direct message on Uplink.'.t,
                textAlign: TextAlign.center, style: pageText(t, 15, height: 1.45, color: t.color('app-ink-2'))),
            const SizedBox(height: 18),
            if (_muted) Text('Sounds are off'.t, style: pageText(t, 14, color: t.color('app-ink-2'))),
            Wrap(alignment: WrapAlignment.center, spacing: 18, children: [
              SignalLink(key: const ValueKey('callsign-replay'), label: 'Replay'.t, onPressed: _ready ? _replay : null),
              SignalLink(key: const ValueKey('callsign-regenerate'), label: 'Regenerate callsign'.t, onPressed: _ready ? () => _change() : null),
              if (_history.isNotEmpty)
                SignalLink(key: const ValueKey('callsign-undo'), label: 'Undo'.t, onPressed: _ready ? () => _change(undo: true) : null),
            ]),
            const SizedBox(height: 12),
            PairButton(key: const ValueKey('callsign-done'), label: widget.welcome ? 'Continue'.t : 'Done'.t,
                icon: widget.welcome ? Lucide.arrowRight : Lucide.check, onPressed: () => Navigator.of(context).pop()),
          ]),
        )),
      ));
    });
  }
}

/// A quiet band of dust behind the pitch rings.
/// Build the point clouds once and draw each brightness in a single batch.
class _OrbitDust extends CustomPainter {
  _OrbitDust(this.drift, this.phrase, this.sign, this.solo, this.still, this.accent) : super(repaint: Listenable.merge([drift, phrase]));
  final Animation<double> drift, phrase;
  final CallSign sign;
  final int? solo;
  final bool still;
  final Color accent;

  static final _clouds = _scatter();

  static List<Float32List> _scatter() {
    final random = math.Random(108);
    final groups = List.generate(6, (_) => <double>[]);
    for (var i = 0; i < 8800; i++) {
      final a = random.nextDouble() * math.pi * 2;
      final r = 94 + 63 * math.pow(random.nextDouble(), 1.7).toDouble();
      final d = r + 9 * math.sin(2 * a + r / 18) + 3 * math.cos(3 * a);
      if (d >= 149) continue;
      final light = math.pow(random.nextDouble(), 2) * ((149 - d) / 51).clamp(0.0, 1.0);
      groups[(light * 5).round()].addAll([d * math.cos(a), .88 * d * math.sin(a)]);
    }
    return groups.map(Float32List.fromList).toList();
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(size.shortestSide / 300);
    canvas.drawCircle(Offset.zero, 150, Paint()..shader = RadialGradient(
      colors: [accent.withValues(alpha: .12), accent.withValues(alpha: .06), accent.withValues(alpha: 0)],
      stops: const [0, .5, 1],
    ).createShader(const Rect.fromLTWH(-150, -150, 300, 300)));
    final turn = drift.value * 2 * math.pi;
    var pulse = 0.0;
    if (!still && solo != null) {
      pulse = .65;
    } else if (!still && phrase.isAnimating) {
      final time = phrase.value * sign.length;
      final note = sign.notes.lastWhere((note) => note.at <= time);
      pulse = math.exp(-9 * (time - note.at));
    }
    for (final (i, points) in _clouds.indexed) {
      canvas.save();
      canvas.rotate(turn * (i.isEven ? 1 : -2));
      canvas.scale(.964 + .025 * math.sin(i + turn * 4) + .036 * pulse);
      final shimmer = .84 + .16 * math.sin(i * 2 + turn * (12 + i));
      canvas.drawRawPoints(PointMode.points, points, Paint()
        ..strokeWidth = .36 + i * .13 + pulse * .3
        ..color = accent.withValues(alpha: (.08 + i * .105) * shimmer + pulse * .2));
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OrbitDust old) => old.sign != sign || old.solo != solo || old.still != still || old.accent != accent;
}

/// Keep a separate key for each beat, even when a pitch occurs twice.
class _Keys extends StatelessWidget {
  const _Keys({required this.sign, required this.clock, required this.solo, required this.press});
  final CallSign sign;
  final Animation<double>? clock;
  final int? solo;
  final ValueChanged<int>? press;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return AnimatedBuilder(animation: clock ?? kAlwaysCompleteAnimation, builder: (context, _) {
      final time = (clock?.value ?? 1) * sign.length;
      return Wrap(alignment: WrapAlignment.center, textDirection: TextDirection.ltr, spacing: 7, runSpacing: 6, children: [
        for (final (i, n) in sign.notes.indexed)
          GlacierPressable(
            key: ValueKey('callsign-note-$i'),
            onPressed: press == null ? null : () => press!(i),
            semanticLabel: CallSign.pitchNames[n.step],
            builder: (context, state) {
              final lit = state.pressed || state.focused || (solo == null ? time >= n.at && time < n.at + n.long : solo == i);
              final ink = t.color(lit ? 'app-on-accent' : 'app-ink');
              return Container(
                constraints: const BoxConstraints(minWidth: 52, minHeight: 52),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
                decoration: BoxDecoration(
                  color: t.color(lit ? 'app-accent' : 'app-paper-3'),
                  borderRadius: BorderRadius.circular(12), border: Border.all(color: t.controlRule),
                ),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(width: 40, height: 19, child: Align(alignment: Alignment(0, 1 - n.step / 3.5),
                    child: Container(width: 10 + 52 * n.long, height: 3.5,
                      decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(2))))),
                  const SizedBox(height: 5),
                  Text(CallSign.pitchNames[n.step], style: pageText(t, 13, weight: 'semibold', color: ink)),
                ]),
              );
            },
          ),
      ]);
    });
  }
}

/// A static copy of the four notes for the profile tile.
class _Score extends StatelessWidget {
  const _Score(this.sign, this.accent);
  final CallSign sign;
  final Color accent;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 204),
    child: SizedBox(height: 24, child: Row(textDirection: TextDirection.ltr, children: [
      for (final n in sign.notes)
        Expanded(flex: (n.long * 100).round(), child: Align(
          alignment: Alignment(0, 1 - n.step / 3.5),
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 2), height: 4,
            decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(2)),
          ),
        )),
    ])),
  );
}
