/// The day over its first message. One with a conversation in it opens as a chapter does: its number large, and beside
/// it the hours it was talked in. A quieter one is the small line it always was.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../kit/settings_type.dart' show bigText, pageText;
import '../../l10n/words.dart';
import '../common/common.dart' show dayHeading, monthName, weekdayName;
import '../motion/motion.dart';

/// How much was said in a day, and when in it.
@immutable
class DayTalk {
  const DayTalk._(this.day, this.count, this.quarters);

  /// The day of the message at [first], the oldest of it, in a list that is newest first: read from there down to the
  /// newest, and no further than the day goes. [at] is when each came, in milliseconds, and [quiet] what is no message.
  /// Null where there is too little for a chapter ([fewest]).
  static DayTalk? of(int first, int Function(int i) at, {bool Function(int i)? quiet}) {
    final from = DateTime.fromMillisecondsSinceEpoch(at(first)), day = DateTime(from.year, from.month, from.day);
    final start = day.millisecondsSinceEpoch, end = DateTime(from.year, from.month, from.day + 1).millisecondsSinceEpoch;
    core.DaySample? part;
    // Work a screenful at a time. The next day can start anywhere, including inside the first batch.
    for (var i = first; i >= 0; i -= 32) {
      final stop = math.max(-1, i - 32);
      part = core.railDay(
        start: start, end: end, prior: part,
        times: [for (var j = i; j > stop; j--) at(j)],
        quiet: [for (var j = i; j > stop; j--) quiet?.call(j) ?? false],
      );
      if (part.finished) break;
    }
    return part == null || !part.show ? null : DayTalk._(day, part.count, part.buckets);
  }

  /// Fewer messages than this are not a chapter.
  static const fewest = 5;

  /// A line for each quarter of an hour.
  static const parts = 96;

  final DateTime day;
  final int count;
  final List<int> quarters;

  /// How high each line stands, 0 to 1: a little of its neighbours in each, so that one message is seen too.
  List<double> get levels {
    double at(int i) => i < 0 || i >= parts ? 0 : quarters[i].toDouble();
    final soft = [for (var i = 0; i < parts; i++) at(i) * .6 + (at(i - 1) + at(i + 1)) * .3 + (at(i - 2) + at(i + 2)) * .12];
    final most = math.max(3.0, soft.reduce(math.max));
    return [for (final s in soft) math.sqrt(s / most)];
  }

  @override
  bool operator ==(Object other) => other is DayTalk && other.day == day && other.count == count && listEquals(other.quarters, quarters);
  @override
  int get hashCode => Object.hash(day, count);
}

/// [talk], in a chat known as [chat]: it is drawn the first time that day is seen there, and from then on is simply
/// there. [color] is what the busiest hours have.
class DayChapter extends StatefulWidget {
  const DayChapter({super.key, required this.chat, required this.talk, required this.color, this.now});
  final String chat;
  final DayTalk talk;
  final Color color;
  final DateTime? now;

  static final _seen = <(String, DateTime)>{};
  static bool _first(String chat, DateTime day) {
    if (_seen.length > 400) _seen.clear();
    return _seen.add((chat, day));
  }

  @override
  State<DayChapter> createState() => _DayChapterState();
}

class _DayChapterState extends State<DayChapter> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this, duration: const Duration(milliseconds: 600), value: 1);
  late List<double> _to = widget.talk.levels, _from = List.filled(DayTalk.parts, 0);

  /// It is opening: its number comes up too, and not only its lines.
  bool _opening = false, _begun = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_begun) return;
    _begun = true;
    if (!DayChapter._first(widget.chat, widget.talk.day) || Pace.still(context)) return;
    _opening = true;
    unawaited(_clock.forward(from: 0));
  }

  @override
  void didUpdateWidget(DayChapter old) {
    super.didUpdateWidget(old);
    if (old.talk == widget.talk) return;
    _from = _clock.isAnimating ? _from : _to;
    _to = widget.talk.levels;
    if (_clock.isAnimating || Pace.still(context)) return;
    _opening = false;
    unawaited(_clock.forward(from: 0));
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens, ink = t.color('app-ink'), talk = widget.talk, day = talk.day, now = widget.now ?? DateTime.now();
    final heading = dayHeading(day, now), name = day.isAfter(DateTime(now.year, now.month, now.day - 7)) ? heading : weekdayName(day);
    final count = '{n} messages'.tf({'n': '${talk.count}'});
    final month = '${heading == 'Today' || heading == 'Yesterday' ? '${weekdayName(day)}, ' : ''}${monthName(day)}${day.year == now.year ? '' : ' ${day.year}'}';
    final big = bigText(t, 68, 280, ink, height: 1), scale = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    // How far its foot stands under the line it is written on: the hours stand on that line.
    final measure = TextPainter(text: TextSpan(text: '${day.day}', style: big), textDirection: TextDirection.ltr, textScaler: scale)..layout();
    final under = measure.height - measure.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    measure.dispose();
    return Semantics(
      container: true,
      header: true,
      label: '$name, $month ${day.day}. $count',
      excludeSemantics: true,
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(1), t.space(5), t.space(1), t.space(2)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          ClipRect(child: Posed(
            clock: _opening ? _clock : null,
            way: (v) => Pose(by: Offset(0, 68 * (1 - Pace.arrive.transform((v / .8).clamp(0, 1))))),
            child: Text('${day.day}', key: const ValueKey('day-number'), textScaler: scale, style: big),
          )),
          SizedBox(width: t.space(4)),
          Expanded(child: Padding(
            padding: EdgeInsets.only(bottom: under),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                Text(name, maxLines: 1, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)),
                SizedBox(width: t.space(2)),
                Flexible(child: Text(month, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')))),
              ]),
              SizedBox(height: t.space(2)),
              SizedBox(height: 26, width: double.infinity, child: RepaintBoundary(child: CustomPaint(painter: _HoursPainter(_clock, _from, _to, ink: ink, color: widget.color, back: Directionality.of(context) == TextDirection.rtl)))),
            ]),
          )),
        ]),
      ),
    );
  }
}

class _HoursPainter extends CustomPainter {
  _HoursPainter(this.clock, this.from, this.to, {required this.ink, required this.color, required this.back}) : super(repaint: clock);
  final Animation<double> clock;
  final List<double> from, to;
  final Color ink, color;

  /// Read from the right.
  final bool back;

  @override
  void paint(Canvas canvas, Size size) {
    // One line for each quarter of an hour, or for each half where there is no room for them all.
    final every = size.width < 260 ? 2 : 1, n = DayTalk.parts ~/ every, step = size.width / n;
    final pen = Paint()..strokeCap = StrokeCap.round..strokeWidth = 1.4;
    for (var i = 0; i < n; i++) {
      double level(List<double> of) => every == 1 ? of[i] : math.max(of[i * 2], of[i * 2 + 1]);
      // From the morning to the night, one after the other.
      final v = Pace.arrive.transform(((clock.value - .5 * i / n) / .5).clamp(0.0, 1.0));
      final a = level(from), high = a + (level(to) - a) * v, x = (back ? n - i - .5 : i + .5) * step;
      pen.color = Color.lerp(ink.withValues(alpha: .2), color, math.min(1, high * 1.3))!;
      canvas.drawLine(Offset(x, size.height - .7), Offset(x, size.height - .7 - 1.2 - (size.height - 3) * high), pen);
    }
  }

  @override
  bool shouldRepaint(_HoursPainter old) => old.to != to || old.from != from || old.ink != ink || old.color != color || old.back != back;
}

/// The day in a chat whose lines run from the one edge: a chapter where [talk] is one, [quiet] where there is too
/// little of it. It grows into the chapter as the message that makes it one arrives.
class DayOver extends StatelessWidget {
  const DayOver({super.key, required this.chat, required this.talk, required this.quiet, this.color});
  final String chat;
  final DayTalk? talk;
  final Widget quiet;

  /// The busiest hours' colour, on the page's ground; the circle's or the app's own without one.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens, day = talk;
    final over = day == null ? quiet : DayChapter(chat: chat, talk: day, color: color ?? t.colorOf('var(--hue, var(--app-accent))'));
    // In no time at all, which is also what a chat under another page has, a change of size would be over while it is
    // still being laid out.
    if (Pace.still(context)) return over;
    return AnimatedSize(
      alignment: Alignment.bottomCenter,
      duration: Pace.time(context, Pace.medium),
      curve: Pace.arrive,
      child: over,
    );
  }
}
