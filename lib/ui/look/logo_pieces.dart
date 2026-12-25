/// Other apps' logos drawn in lines, and one of them becoming another ([LogoChange]): each logo is eight pieces, which
/// come apart, turn and slide past each other, and close up as the next one. Matt picked it out of five on 2026-12-25.
library;

import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/widgets.dart';
import 'package:uplink_icons/svg_path.dart';

import '../motion/pace.dart';

/// The logos by their network's id ([InboxNetwork.id]), as the middle of each line, on the 256 by 256 square the app's
/// icons are drawn on and with their line ([LogoLines.thick]). They are Phosphor's (MIT) but for three drawn here to
/// match, from each app's own page on 2026-12-25: Signal's, which it has none of; Discord's, whose there is the one from
/// before 2021 (discord.com/branding); and Telegram's, whose there is the old plane, with no circle (telegram.org). A line
/// this thick round something small leaves a hole in it: a lens is a small cross gone over once, and Discord's eyes and
/// Telegram's plane have a line across them that fills it. The marks are trademarks of their owners.
const _logos = <String, List<String>>{
  'discord': [
    'M77.5 190C74 198 70 204.5 66.1 210.3C48.4 203.4 31.6 194.8 15.66 184.6C13.2 143 27.1 100.8 49.2 58C62.3 52.7 75.8 48.45 89.5 45.18C90.66 47.57 91.79 49.97 92.84 52.39A8 8 0 0 0 101.39 57.17C110.2 55.86 119.1 55.2 128 55.2C136.9 55.2 145.8 55.86 154.61 57.17A8 8 0 0 0 163.16 52.39C164.21 49.97 165.34 47.57 166.5 45.18C180.2 48.45 193.7 52.7 206.8 58C228.9 100.8 242.8 143 240.34 184.6C224.4 194.8 207.6 203.4 189.9 210.3C186 204.5 182 198 178.5 190',
    'M62 178.6C82 188 104 191 128 191C152 191 174 188 194 178.6',
    'M88 126A9 11 0 1 1 88 148A9 11 0 1 1 88 126V148V126',
    'M168 126A9 11 0 1 1 168 148A9 11 0 1 1 168 126V148V126',
  ],
  'slack': [
    'M128 128V56a24 24 0 0 1 48 0v48a24 24 0 0 1-24 24Z',
    'M176 104a24 24 0 1 1 24 24H176Z',
    'M128 128h72a24 24 0 0 1 0 48H152a24 24 0 0 1-24-24Z',
    'M152 176a24 24 0 1 1-24 24V176Z',
    'M128 128v72a24 24 0 0 1-48 0V152a24 24 0 0 1 24-24Z',
    'M80 152a24 24 0 1 1-24-24H80Z',
    'M128 128H56a24 24 0 0 1 0-48h48a24 24 0 0 1 24 24Z',
    'M104 80a24 24 0 1 1 24-24V80Z',
  ],
  'telegram': [
    'M224 128A96 96 0 1 1 32 128A96 96 0 1 1 224 128Z',
    'M128.4 113.5L94.5 136.3L73 133.3L175.5 92.1L161.9 177L124.8 152.8L161.5 112.7L150 161.2L142.6 147.3',
  ],
  'whatsapp': [
    _bubble,
    'M152 184a80 80 0 0 1-80-80a32 32 0 0 1 32-32l16 32-12.32 18.47a48.19 48.19 0 0 0 25.85 25.85L152 136l32 16A32 32 0 0 1 152 184Z',
  ],
  'signal': [
    'M80.5 157.5L73.5 178.5a3 3 0 0 0 4 4L98.5 175.5A56 56 0 1 0 80.5 157.5Z',
    'M81.99 41.47A98 98 0 0 1 174.01 41.47',
    'M196.08 57.5A98 98 0 0 1 225.94 131.42',
    'M221.2 158.28A98 98 0 0 1 174.01 214.53',
    'M148.38 223.86A98 98 0 0 1 94.48 220.09',
    'M76 211.2L42.54 223.58a8 8 0 0 1-10.12-10.12L44.8 180',
    'M34.8 158.28A98 98 0 0 1 32.14 107.62',
    'M41.47 81.99A98 98 0 0 1 59.92 57.5',
  ],
  'messenger': [_bubble, 'M80 144L112 112L144 144L176 112'],
  'instagram': [
    'M80 32H176a48 48 0 0 1 48 48V176a48 48 0 0 1-48 48H80a48 48 0 0 1-48-48V80A48 48 0 0 1 80 32Z',
    'M168 128a40 40 0 1 1-80 0a40 40 0 1 1 80 0Z',
    'M176 76H184H180V72V80V76Z',
  ],
  'twitter': ['M48 40H96L208 216H160Z', 'M113.88 143.53L48 216', 'M142.12 112.47L208 40'],
  'matrix': [
    'M64 40H40V216H64',
    'M192 40H216V216H192',
    'M80 96V160',
    'M80 120a24 24 0 0 1 48 0V160',
    'M128 120a24 24 0 0 1 48 0V160',
  ],
};

/// WhatsApp's and Messenger's bubble.
const _bubble = 'M44.89 176.07L32.42 213.46a8 8 0 0 0 10.12 10.12l37.39-12.47A96 96 0 1 0 44.89 176.07Z';

/// How many pieces a logo is, and how many points each is drawn through.
const _pieces = 8, _points = 26;

/// One logo in lines.
class LogoLines {
  LogoLines._(this.path, this._parts);

  /// The logo as it stands, on the square it is drawn on.
  final Path path;
  final List<_Piece> _parts;

  /// The square's side, and how thick the line is on it.
  static const side = 256.0, thick = 16.0;

  static final _made = <String, LogoLines>{};

  /// Whether there is one for the network [id].
  static bool has(String id) => _logos.containsKey(id);

  /// The logo of the network [id], which [has] one.
  static LogoLines of(String id) => _made[id] ??= _make(_logos[id]!);

  static LogoLines _make(List<String> lines) {
    final path = Path();
    final metrics = <PathMetric>[];
    for (final line in lines) {
      final one = svgPath(line);
      path.addPath(one, Offset.zero);
      metrics.addAll(one.computeMetrics());
    }
    // One piece to each line, and what is left to the lines with the longest pieces.
    final cuts = [for (final _ in metrics) 1];
    double piece(int i) => metrics[i].length / cuts[i];
    for (var n = metrics.length; n < _pieces; n++) {
      var longest = 0;
      for (var i = 1; i < cuts.length; i++) {
        if (piece(i) > piece(longest)) longest = i;
      }
      cuts[longest]++;
    }
    return LogoLines._(path, [
      for (final (i, m) in metrics.indexed)
        for (var j = 0; j < cuts[i]; j++)
          _Piece([for (var p = 0; p < _points; p++) m.getTangentForOffset(m.length * (j + p / (_points - 1)) / cuts[i])!.position]),
    ]);
  }
}

/// A piece of a logo: the points along it, their middle, how long it is and which way it lies (null for one that comes
/// back to where it began, as a dot does).
class _Piece {
  _Piece(this.points) {
    middle = points.fold(Offset.zero, (sum, p) => sum + p) / points.length.toDouble();
    for (var i = 1; i < points.length; i++) {
      length += (points[i] - points[i - 1]).distance;
    }
    final across = points.last - points.first;
    lies = across.distance < length * .2 ? null : across.direction;
  }

  final List<Offset> points;
  late final Offset middle;
  double length = 0;
  late final double? lies;

  _Piece get reversed => _Piece(points.reversed.toList());

  /// Its points about its middle, turned to lie flat from [turn], for a length of one.
  List<Offset> flat(double turn) => [for (final p in points) _turned((p - middle) / length, -turn)];
}

Offset _turned(Offset p, double by) {
  final c = math.cos(by), s = math.sin(by);
  return Offset(p.dx * c - p.dy * s, p.dx * s + p.dy * c);
}

/// One logo becoming another. [at] is what is drawn on the way.
class LogoChange {
  LogoChange._(this.from, this.to, this._ways);

  final LogoLines from, to;
  final List<_Way> _ways;

  static final _made = <(String, String), LogoChange>{};

  static LogoChange of(String from, String to) => _made[(from, to)] ??= _make(LogoLines.of(from), LogoLines.of(to));

  static LogoChange _make(LogoLines from, LogoLines to) {
    final a = from._parts, b = to._parts;
    final pick = _nearest([
      for (final p in a)
        [
          for (final q in b) (p.middle - q.middle).distanceSquared + (p.length - q.length) * (p.length - q.length) * .3,
        ],
    ]);
    final ways = [for (var i = 0; i < _pieces; i++) _Way(a[i], b[pick[i]])]
      // They set out one after the other, from the top left.
      ..sort((x, y) => (x.from.middle.dx + x.from.middle.dy).compareTo(y.from.middle.dx + y.from.middle.dy));
    return LogoChange._(from, to, ways);
  }

  /// Which piece each of the first becomes, for the least way to go in all.
  static List<int> _nearest(List<List<double>> cost) {
    // The least each piece from here on can still add, to give up early on what can't be the best.
    final least = List.filled(_pieces + 1, 0.0);
    for (var i = _pieces - 1; i >= 0; i--) {
      least[i] = least[i + 1] + cost[i].reduce(math.min);
    }
    var best = double.infinity;
    var pick = const <int>[];
    final taken = <int>[];
    void go(double sum) {
      final i = taken.length;
      if (sum + least[i] >= best) return;
      if (i == _pieces) {
        best = sum;
        pick = [...taken];
        return;
      }
      for (var j = 0; j < _pieces; j++) {
        if (taken.contains(j)) continue;
        taken.add(j);
        go(sum + cost[i][j]);
        taken.removeLast();
      }
    }

    go(0);
    return pick;
  }

  /// How much later the last piece sets out than the first, of the time one takes.
  static const _late = .28;

  /// The lines at [t], from 0 to 1.
  Path at(double t) {
    if (t <= 0) return from.path;
    if (t >= 1) return to.path;
    final path = Path();
    for (final (i, way) in _ways.indexed) {
      path.addPolygon(way.at(Pace.follow.transform((t * (1 + _late) - i / (_pieces - 1) * _late).clamp(0.0, 1.0))), false);
    }
    return path;
  }
}

/// One piece's way from its place in a logo to its place in the next.
class _Way {
  factory _Way(_Piece from, _Piece to) {
    double short(double by) => (by + 3 * math.pi) % (2 * math.pi) - math.pi;
    final lies = from.lies ?? to.lies ?? 0;
    var end = to, by = short((to.lies ?? lies) - lies);
    // A line has no front: it is turned the shorter way round.
    if (by.abs() > math.pi / 2) {
      end = to.reversed;
      by = short((end.lies ?? lies) - lies);
    }
    return _Way._(from, end, lies, by, from.flat(lies), end.flat(end.lies ?? lies));
  }
  _Way._(this.from, this.to, this.lies, this.by, this._before, this._after);

  final _Piece from, to;

  /// How it lies as it sets out, and how far it turns.
  final double lies, by;
  final List<Offset> _before, _after;

  /// How much of it is let go at each end half way, and how much further from the middle it is there.
  static const _gap = .17, _out = .16;
  static const _centre = Offset(LogoLines.side / 2, LogoLines.side / 2);

  List<Offset> at(double k) {
    final half = math.sin(math.pi * k), turn = lies + by * k, length = from.length + (to.length - from.length) * k;
    final middle = _centre + (Offset.lerp(from.middle, to.middle, k)! - _centre) * (1 + _out * half);
    final c = math.cos(turn) * length, s = math.sin(turn) * length;
    final gap = _gap * half;
    return [
      for (var i = 0; i < _points; i++)
        () {
          final u = (gap + (1 - 2 * gap) * i / (_points - 1)) * (_points - 1);
          final n = math.min(u.floor(), _points - 2);
          final p = Offset.lerp(Offset.lerp(_before[n], _before[n + 1], u - n), Offset.lerp(_after[n], _after[n + 1], u - n), k)!;
          return middle + Offset(p.dx * c - p.dy * s, p.dx * s + p.dy * c);
        }(),
    ];
  }
}

/// Draws [change] as far as [clock] has got, its colour going over from [before] to [after] in the middle of it.
class LogoChangePainter extends CustomPainter {
  const LogoChangePainter(this.change, this.clock, this.before, this.after) : super(repaint: clock);
  final LogoChange change;
  final Animation<double> clock;
  final Color before, after;

  @override
  void paint(Canvas canvas, Size size) {
    final t = clock.value;
    canvas
      ..save()
      ..scale(size.width / LogoLines.side)
      ..drawPath(
        change.at(t),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = LogoLines.thick
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = Color.lerp(before, after, ((t - .3) / .4).clamp(0.0, 1.0))!,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(LogoChangePainter old) => old.change != change || old.clock != clock || old.before != before || old.after != after;
}
