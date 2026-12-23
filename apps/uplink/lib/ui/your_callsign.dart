import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show PointMode;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../account/account.dart';
import '../art/app_icon.dart';
import '../kit/semantic_colors.dart';
import '../kit/settings_kit.dart';
import '../l10n/words.dart';
import '../me/me.dart';
import '../sounds.dart';
import 'call_sign.dart';
import 'computers.dart' show PairButton;
import 'profile_card.dart' show ProfileFace;
import 'signal_entry.dart';

const _mist = Color(0xff90faff);
const _night = Color(0xff0d194a);
const _white = Color(0xffefffff);

/// Only the four pitches and their timing are displayed. A rename doesn't
/// change a signed-in account's tune. A local profile can use its handle.
String get _callsignOwner => Account.instance.address?.toLowerCase() ?? Me.instance.username ?? '';
String get myCallsignKey => Me.instance.callsignKey(_callsignOwner);

Future<void> showYourCallsign(NavigatorState navigator, {bool welcome = false}) async {
  if (!navigator.mounted || myCallsignKey.isEmpty) return;
  final key = myCallsignKey;
  final me = Me.instance;
  final name = me.shownName.isEmpty ? me.username ?? 'You'.t : me.shownName;
  await navigator.push(PageRouteBuilder<void>(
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
    pageBuilder: (_, _, _) => OrbitEntryTheme(builder: (_) => SafeArea(
      key: const ValueKey('callsign-popup'),
      child: _Reveal(sign: CallSign(key), name: name, picture: me.pictureSharp, welcome: welcome),
    )),
  ));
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
            border: Border.all(color: state.pressed ? _mist : const Color(0x445ebaff)),
            gradient: const LinearGradient(colors: [Color(0xff1e3973), _night, Color(0xff181f55)]),
          ),
          child: Row(children: [
            SignMark(name: sign.name, size: 66, colour: _mist, still: true,
              child: ProfileFace(name: me.shownName, picture: me.pictureSharp, size: 44)),
            const SizedBox(width: 16),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Your callsign'.t, style: pageText(t, 16, weight: 'bold', color: _white)),
              const SizedBox(height: 6),
              _Score(sign),
            ])),
            const SizedBox(width: 12),
            const DecoratedBox(
              decoration: BoxDecoration(shape: BoxShape.circle, color: _mist),
              child: Padding(padding: EdgeInsets.all(11), child: AppIcon(Lucide.play, size: 18, color: _night, wash: false)),
            ),
          ]),
        ),
      ),
    ));
  }
}

class _Reveal extends StatefulWidget {
  const _Reveal({required this.sign, required this.name, required this.picture, required this.welcome});
  final CallSign sign;
  final String name;
  final String? picture;
  final bool welcome;

  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> with SingleTickerProviderStateMixin {
  late CallSign _sign = widget.sign;
  late final _clock = AnimationController(vsync: this, duration: _duration);
  Duration get _duration => Duration(milliseconds: (_sign.length * 1000).round());
  final _owner = _callsignOwner;
  final _history = <CallSign>[];
  final _random = math.Random();
  Uint8List? _wav;
  Timer? _start;
  int _play = 0;
  bool _ready = false;
  bool get _muted => !Sounds.instance.on || Sounds.instance.quiet == 0;
  bool get _still => MediaQuery.disableAnimationsOf(context) || context.tokens.reducedMotion;

  @override
  void initState() {
    super.initState();
    _start = Timer(const Duration(milliseconds: 260), _prepare);
  }

  Future<void> _prepare() async {
    // Let the page settle before striking the first note. A missing sound
    // must never keep someone out of their account.
    final current = _sign;
    Uint8List? wav;
    try {
      wav = await current.render();
    } catch (_) {
      // The mark remains available offline even if the sample could not load.
    }
    if (!mounted || !identical(current, _sign) || !_ownsSign) return;
    _wav = wav;
    if (ModalRoute.of(context)?.isCurrent != true) {
      setState(() => _ready = true);
      return;
    }
    _replay();
  }

  bool get _ownsSign => _owner == _callsignOwner && myCallsignKey == _sign.name;

  void _change({bool undo = false}) {
    if (!_ready || !_ownsSign || (undo && _history.isEmpty)) return;
    late CallSign next;
    if (undo) {
      next = _history.removeLast();
    } else {
      // A different seed can yield the same melody. Require a pitch change.
      do {
        next = CallSign('orbit-${_random.nextInt(1 << 30)}');
      } while (next.notes.indexed.every((pair) => pair.$2.step == _sign.notes[pair.$1].step));
      if (_history.length >= 20) _history.removeAt(0);
      _history.add(_sign);
    }
    Sounds.instance.stopCallsign();
    _clock.stop();
    setState(() {
      _sign = next;
      _clock.duration = _duration;
      _wav = null;
      _ready = false;
    });
    Me.instance.setCallsignKey(_owner, next.name);
    unawaited(_prepare());
  }

  void _replay() {
    if (!_ownsSign) return;
    setState(() {
      _ready = true;
      _play++;
    });
    if (!_still) _clock.forward(from: 0);
    final wav = _wav;
    if (wav != null && !_muted) Sounds.instance.playCallsign(wav);
  }

  @override
  void dispose() {
    _start?.cancel();
    if (_play > 0) Sounds.instance.stopCallsign();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final still = _still;
    return LayoutBuilder(builder: (context, box) {
      final size = (box.maxHeight * .33).clamp(144.0, 242.0).clamp(0.0, box.maxWidth * .64);
      return Center(child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Container(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          decoration: BoxDecoration(
            gradient: const RadialGradient(center: Alignment(0, -.57), radius: .84,
              colors: [Color(0xff1a3863), Color(0xff101e3c)]),
            borderRadius: BorderRadius.circular(32),
            border: Border.all(color: const Color(0x4290faff)),
            boxShadow: const [BoxShadow(color: Color(0x55030b29), blurRadius: 48)],
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Semantics(header: true, child: Text('Your callsign'.t, textAlign: TextAlign.center,
                style: pageText(t, 16, weight: 'semibold', color: _mist))),
            SizedBox(width: double.infinity, height: size + 36, child: Stack(
              alignment: Alignment.center,
              children: [
                const Positioned.fill(child: RepaintBoundary(child: CustomPaint(painter: _OrbitDust()))),
                SignMark(
                  key: ValueKey(_play), name: _sign.name, size: size, colour: const Color(0xff9cebd7),
                  still: still || _play == 0, showTracks: true,
                  child: ProfileFace(name: widget.name, picture: widget.picture, size: size * .38, ground: _night),
                ),
              ],
            )),
            Text(widget.name, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: pageText(t, 32, height: 1.15, weight: 'bold', color: _white)),
            const SizedBox(height: 10),
            _Score(_sign, clock: still ? null : _clock),
            const SizedBox(height: 16),
            Text('These four notes are your audio fingerprint on Uplink. They’re designed to help friends recognize your messages by ear.'.t,
                textAlign: TextAlign.center, style: pageText(t, 15, height: 1.45, color: const Color(0xffd5e5ff))),
            const SizedBox(height: 18),
            if (_muted) Text('Sounds are off'.t, style: pageText(t, 14, color: _white)),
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

/// A quiet band of dust under the portrait, independent of the animated arcs.
/// Build the point clouds once and draw each brightness in a single batch.
class _OrbitDust extends CustomPainter {
  const _OrbitDust();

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
    canvas.drawCircle(Offset.zero, 150, Paint()..shader = const RadialGradient(
      colors: [Color(0x9a3584e3), Color(0x60447bd7), Color(0x00447bd7)],
      stops: [0, .5, 1],
    ).createShader(const Rect.fromLTWH(-150, -150, 300, 300)));
    for (final (i, points) in _clouds.indexed) {
      canvas.drawRawPoints(PointMode.points, points, Paint()
        ..strokeWidth = .36 + i * .11
        ..color = const Color(0xff90dfff).withValues(alpha: .08 + i * .073));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OrbitDust oldDelegate) => false;
}

/// Width encodes duration and height encodes pitch, in playback order.
class _Score extends StatelessWidget {
  const _Score(this.sign, {this.clock});
  final CallSign sign;
  final Animation<double>? clock;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 204),
    child: AnimatedBuilder(animation: clock ?? kAlwaysCompleteAnimation, builder: (context, _) {
      final now = (clock?.value ?? 1) * sign.length;
      return SizedBox(height: 24, child: Row(textDirection: TextDirection.ltr, children: [
        for (final n in sign.notes)
          Expanded(flex: (n.long * 100).round(), child: Align(
            alignment: Alignment(0, 1 - n.step / 3.5),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 2), height: 4,
              decoration: BoxDecoration(
                color: now < n.at ? const Color(0x5587c8ff) : now < n.at + n.long ? _white : _mist,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          )),
      ]));
    }),
  );
}
