import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

/// Four notes from a stable account identifier and the same four drawn as arcs around a circle. Read
/// round from the top the mark is the tune: further out is higher, longer is longer.
class CallSign {
  CallSign(this.name) {
    final r = _Seeded('sign $name');
    final beats = const [[.14, .14, .14, .5], [.24, .12, .24, .46], [.12, .24, .12, .56], [.2, .2, .1, .5]][(r.next() * 3.99).floor()];
    var at = 0.0, step = (r.next() * 5).floor() + 1;
    for (var i = 0; i < 4; i++) {
      notes.add((at: at, long: beats[i], step: step));
      at += beats[i];
      var by = const [-5, -4, -3, -2, 2, 3, 4, 5][(r.next() * 7.99).floor()];
      if (step + by < 0 || step + by > 7) by = -by;
      step = (step + by).clamp(0, 7);
    }
    length = at;
  }
  final String name;

  /// The film also previews the mark on banners and QR codes. Those remain an experiment.
  static bool on = false;

  final notes = <({double at, double long, int step})>[];
  late final double length;

  /// Eight notes of the A major pentatonic scale in the Orbit sample bank.
  static double hertz(int step) => 440 * math.pow(2, const [0, 2, 4, 7, 9, 12, 14, 16][step] / 12).toDouble();

  static const pitchNames = ['A4', 'B4', 'C♯5', 'E5', 'F♯5', 'A5', 'B5', 'C♯6'];
  static const _frames = 14112, _header = 44;
  static ByteData? _bank;
  static final _strikes = <int, Uint8List>{};

  static Uint8List _blank(ByteData bank, int frames) {
    final wav = Uint8List(_header + frames * 4);
    wav.setRange(0, _header, Uint8List.sublistView(bank, 0, _header));
    final data = ByteData.sublistView(wav);
    data.setUint32(4, wav.length - 8, Endian.little);
    data.setUint32(40, frames * 4, Endian.little);
    return wav;
  }

  /// Stereo placement belongs to the note's position in the phrase. The
  /// fourth note uses the second set of eight strikes, with take 249's decay.
  static Uint8List _strike(ByteData bank, int step, int i) {
    final slot = step + (i == 3 ? 8 : 0);
    return _strikes.putIfAbsent(slot * 2 + (i % 2), () {
      final wav = _blank(bank, _frames);
      final data = ByteData.sublistView(wav);
      final source = _header + slot * _frames * 4;
      for (var j = 0; j < _frames * 4; j += 2) {
        final sample = bank.getInt16(source + (i.isOdd ? j ^ 2 : j), Endian.little);
        data.setInt16(_header + j, sample, Endian.little);
      }
      return wav;
    });
  }

  /// Prepare all four playable keys before the popup becomes interactive.
  /// The mixed phrase uses the very same buffers, including overlapping tails.
  Future<({Uint8List phrase, List<Uint8List> strikes})> prepare() async {
    final bank = _bank ??= await rootBundle.load('assets/callsign/orbit.wav');
    final strikes = [for (final (i, n) in notes.indexed) _strike(bank, n.step, i)];
    final wav = _blank(bank, (notes.last.at * 44100).round() + _frames);
    final data = ByteData.sublistView(wav);
    for (final (i, note) in notes.indexed) {
      final start = _header + (note.at * 44100).round() * 4;
      final strike = ByteData.sublistView(strikes[i]);
      for (var j = 0; j < _frames * 4; j += 2) {
        final mixed = strike.getInt16(_header + j, Endian.little) + data.getInt16(start + j, Endian.little);
        data.setInt16(start + j, mixed.clamp(-32768, 32767), Endian.little);
      }
    }
    return (phrase: wav, strikes: strikes);
  }

  Future<Uint8List> render() async => (await prepare()).phrase;
}

/// The mark, round [child] where there is one. It sounds once as it first shows: each arc is lit with its note.
class SignMark extends StatefulWidget {
  const SignMark({super.key, required this.name, required this.size, this.child, this.colour, this.wait = 0, this.still = false, this.showTracks = false, this.solo});
  final bool still;
  final int? solo;
  /// Give all eight pitch guides extra contrast in the popup.
  final bool showTracks;
  final String name;
  final double size;
  final Widget? child;
  final Color? colour;
  final int wait;

  /// When each one sounded, for the film's own sound.
  static void Function(String name, int wait)? sounded;

  @override
  State<SignMark> createState() => _SignMarkState();
}

class _SignMarkState extends State<SignMark> with SingleTickerProviderStateMixin {
  late CallSign _sign = CallSign(widget.name);
  late final _clock = AnimationController(vsync: this);

  void _play() {
    _clock
      ..duration = Duration(milliseconds: widget.wait + (_sign.length * 1000).round() + 700)
      ..value = widget.still ? 1 : 0;
    if (widget.still) return;
    _clock.forward();
    SignMark.sounded?.call(widget.name, widget.wait);
  }

  @override
  void initState() {
    super.initState();
    _play();
  }

  @override
  void didUpdateWidget(SignMark old) {
    super.didUpdateWidget(old);
    if (old.name == widget.name && old.still == widget.still && old.wait == widget.wait) return;
    _sign = CallSign(widget.name);
    _play();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return CustomPaint(
      painter: _SignPainter(_sign, _clock, widget.wait, widget.child != null, widget.showTracks, widget.solo, widget.colour ?? t.color('app-ink'), widget.colour ?? t.color('app-ink')),
      child: SizedBox.square(dimension: widget.size, child: widget.child == null ? null : Center(child: widget.child)),
    );
  }
}

class _SignPainter extends CustomPainter {
  _SignPainter(this.sign, this.clock, this.wait, this.round, this.showTracks, this.solo, this.colour, this.ink) : super(repaint: clock);
  final CallSign sign;
  final Animation<double> clock;
  final int wait;

  /// Round a face: all of it in the rim. By itself it has the whole circle.
  final bool round;
  final int? solo;
  final bool showTracks;
  final Color colour, ink;

  @override
  void paint(Canvas canvas, Size size) {
    final now = clock.value * ((clock as AnimationController).duration!.inMilliseconds / 1000) - wait / 1000;
    final middle = size.center(Offset.zero), out = size.shortestSide / 2;
    final inner = !round ? out * .3 : showTracks ? out * .48 : out * .77;
    final thick = !round ? out * .062 : math.max(1.7, out * (showTracks ? .043 : .042));
    double ring(int step) => inner + (out - inner - thick / 2) * step / 7;
    if (!round || showTracks) {
      final guide = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = showTracks ? .9 : .6
        ..color = ink.withValues(alpha: showTracks ? .18 : .09);
      for (var s = 0; s < 8; s++) {
        canvas.drawCircle(middle, ring(s), guide);
      }
    }
    if (!round) canvas.drawCircle(middle, out * .05, Paint()..color = ink.withValues(alpha: .8));
    const gap = .16;
    for (final (index, n) in sign.notes.indexed) {
      final from = -math.pi / 2 + n.at / sign.length * math.pi * 2 + gap / 2, sweep = n.long / sign.length * math.pi * 2 - gap;
      final said = solo != null ? 1.0 : ((now - n.at) / (n.long * .8)).clamp(0.0, 1.0);
      final rung = solo != null ? (solo == index ? 1.0 : 0.0) : now < n.at ? 0.0 : math.exp(-(now - n.at) * 4.2);
      final box = Rect.fromCircle(center: middle, radius: ring(n.step) + (round ? 0 : 1.6 * rung));
      Paint pen(double w, Color c) => Paint()..style = PaintingStyle.stroke..strokeWidth = w..strokeCap = StrokeCap.round..color = c;
      if (said <= 0) continue;
      final to = sweep * Curves.easeOut.transform(said);
      if (rung > .02) canvas.drawArc(box, from, to, false, pen(thick * 3.4, colour.withValues(alpha: .75 * rung))..maskFilter = MaskFilter.blur(BlurStyle.normal, round ? 3.5 : out * .06)..blendMode = BlendMode.plus);
      canvas.drawArc(box, from, to, false, pen(thick * (1 + .35 * rung), Color.lerp(ink.withValues(alpha: round ? .8 : .92), Color.lerp(colour, const Color(0xffffffff), .5)!, rung)!));
    }
  }

  @override
  bool shouldRepaint(_SignPainter old) => old.sign != sign || old.colour != colour || old.round != round || old.showTracks != showTracks || old.solo != solo;
}

/// The same numbers for the same words on every device, so a sign is the same wherever it is heard.
class _Seeded {
  _Seeded(String seed) : _at = _of(seed);
  int _at;
  static int _of(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      // Split the multiply to stay exact on web, where numbers use 53 bits.
      final x = h ^ c;
      h = ((x << 24) + x * 403) & 0xffffffff;
    }
    return h | 1;
  }

  double next() {
    _at ^= (_at << 13) & 0xffffffff;
    _at ^= _at >> 17;
    _at ^= (_at << 5) & 0xffffffff;
    return _at / 0xffffffff;
  }
}
