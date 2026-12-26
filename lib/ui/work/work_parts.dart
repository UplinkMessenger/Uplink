/// The pieces the two looks are made of (lib/ui/work): an app's mark, a word in its colour, whoever has it, how much of
/// it there was, a board, a button.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_icons/svg_path.dart';

import '../../appearance/backgrounds.dart' show lookCorner;
import '../../art/app_icon.dart';
import '../../kit/graphite.dart';
import '../../kit/picture_decode.dart' show fittedPicture, wholeDecodeHeight;
import '../../kit/semantic_colors.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../plugins/embeds.dart' show Embeds;
import '../../work/work_item.dart';
import '../../work/work_link.dart';
import '../../work/work_marks.g.dart';
import '../chat/skeleton.dart' show SkeletonPicture;
import '../common/avatar.dart' show hueFor, initials;
import '../common/boned.dart';

/// What a thing is called where its own name is not known: "Sentry issue", "Notion page".
String workKindName(WorkLink l) {
  final app = {'app': l.service.label};
  return switch (l.kind) {
    WorkKind.page => '{app} page'.tf(app),
    WorkKind.board => '{app} database'.tf(app),
    WorkKind.issue => '{app} issue'.tf(app),
    WorkKind.deployment => '{app} deployment'.tf(app),
    WorkKind.project => '{app} project'.tf(app),
    WorkKind.build => '{app} build'.tf(app),
    WorkKind.update => '{app} update'.tf(app),
    WorkKind.submission => '{app} submission'.tf(app),
    WorkKind.file => '{app} file'.tf(app),
    WorkKind.pull => '{app} pull request'.tf(app),
    WorkKind.commit => '{app} commit'.tf(app),
    WorkKind.repository => '{app} repository'.tf(app),
  };
}

/// An app's mark on a tile of its own ground, as its icon has it.
class WorkMark extends StatelessWidget {
  const WorkMark(this.service, {super.key, this.size = 22});
  final WorkService service;
  final double size;

  /// The tile and the mark on it, as each app's own icon is.
  static (Color, Color) _inks(WorkService s) => switch (s) {
        WorkService.notion => (const Color(0xFFFFFFFF), const Color(0xFF191919)),
        WorkService.sentry => (const Color(0xFF6A5FC1), const Color(0xFFFFFFFF)),
        WorkService.vercel => (const Color(0xFF000000), const Color(0xFFFFFFFF)),
        WorkService.expo => (const Color(0xFFFFFFFF), const Color(0xFF000020)),
        WorkService.linear => (const Color(0xFF5E6AD2), const Color(0xFFFFFFFF)),
        WorkService.figma => (const Color(0xFF2C2C2C), const Color(0xFFFFFFFF)),
        WorkService.github => (const Color(0xFF0D1117), const Color(0xFFFFFFFF)),
      };

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final (ground, ink) = _inks(service);
    return Semantics(
      label: service.label,
      image: true,
      child: SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: ground,
            borderRadius: BorderRadius.circular(size * .26),
            // A black tile on a dark page and a white one on a light page still have an edge.
            border: Border.all(color: t.color('app-ink').withValues(alpha: .12), width: .5),
          ),
          child: Padding(padding: EdgeInsets.all(size * .19), child: CustomPaint(painter: _Mark(workMarks[service.name]!, ink))),
        ),
      ),
    );
  }
}

class _Mark extends CustomPainter {
  const _Mark(this.mark, this.color);
  final String mark;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    canvas.drawPath(svgPath(mark), Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Mark old) => old.mark != mark || old.color != color;
}

Color workInk(Tokens t, WorkTone tone) => switch (tone) {
      WorkTone.good => t.hueSwatch('green'),
      WorkTone.going => t.hueSwatch('blue'),
      WorkTone.attention => t.hueSwatch('amber'),
      WorkTone.bad => t.hueSwatch('red'),
      WorkTone.quiet => t.color('app-ink-2'),
    };

String workStateWords(WorkState s) => s.theirs ? s.name : s.name.t;
String workFieldWords(WorkField f) => f.theirs ? f.name : f.name.t;

/// "In progress", in its colour; pressed, the other words it may be ([onPressed]).
class WorkPill extends StatelessWidget {
  const WorkPill(this.state, {super.key, this.onPressed, this.label, this.busy = false});
  final WorkState state;
  final VoidCallback? onPressed;

  /// What is being chosen, for a reader of the screen: "Priority".
  final String? label;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = workInk(t, state.tone), words = workStateWords(state);
    Widget pill(PressState? pressed) => Opacity(
          opacity: busy ? .5 : 1,
          child: Container(
            padding: EdgeInsetsDirectional.fromSTEB(t.space(2), 3, onPressed == null ? t.space(2) : t.space(1), 3),
            decoration: BoxDecoration(color: ink.withValues(alpha: pressed?.pressed ?? false ? .28 : .16), borderRadius: BorderRadius.circular(lookCorner(t, '0.45rem'))),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Container(width: 6, height: 6, decoration: BoxDecoration(color: ink, shape: BoxShape.circle)),
              const SizedBox(width: 6),
              Flexible(child: Text(words, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'medium', color: ink, height: 1.25))),
              if (onPressed != null) ...[const SizedBox(width: 3), AppIcon(Lucide.chevronDown, size: 12, color: ink, wash: false)],
            ]),
          ),
        );
    if (onPressed == null) return pill(null);
    return GlacierPressable(
      onPressed: busy ? null : onPressed,
      semanticLabel: label == null ? words : '$label, $words',
      excludeSemantics: true,
      builder: (context, state) => pill(state),
    );
  }
}

/// Whoever has it, by their letters; an empty ring where nobody does.
class WorkFace extends StatelessWidget {
  const WorkFace(this.person, {super.key, this.size = 22});
  final WorkPerson? person;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final p = person;
    if (p == null) {
      return Semantics(
        label: 'Nobody yet'.t,
        child: Container(width: size, height: size, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: t.color('app-ink-4'), width: 1.4))),
      );
    }
    final ink = t.hueSwatch(hueFor(p.name)), letters = initials(p.name);
    return Semantics(
      label: p.name,
      excludeSemantics: true,
      child: Container(
        width: size, height: size, alignment: Alignment.center,
        decoration: BoxDecoration(color: ink.withValues(alpha: .2), shape: BoxShape.circle),
        child: Text(letters.isEmpty && p.name.isNotEmpty ? p.name.characters.first.toUpperCase() : letters, textScaler: TextScaler.noScaling, style: pageText(t, size * .4, weight: 'semibold', color: ink, height: 1)),
      ),
    );
  }
}

/// How much of it there was, an hour to a bar, the newest at the end.
class WorkBars extends StatelessWidget {
  const WorkBars(this.values, {super.key, required this.color, this.height = 40});
  final List<int> values;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'The last {n} hours'.tf({'n': values.length}),
        child: SizedBox(height: height, width: double.infinity, child: CustomPaint(painter: _Bars(values, color, context.tokens.color('app-ink-4'), Directionality.of(context)))),
      );
}

class _Bars extends CustomPainter {
  const _Bars(this.values, this.color, this.none, this.way);
  final List<int> values;
  final Color color, none;
  final TextDirection way;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final top = values.fold(1, math.max), step = size.width / values.length, wide = math.max(1.0, step - 3);
    for (final (i, v) in values.indexed) {
      final x = way == TextDirection.rtl ? size.width - (i + 1) * step : i * step;
      final h = v == 0 ? 2.0 : math.max(4.0, size.height * v / top);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, size.height - h, wide, h), Radius.circular(math.min(2, wide / 2))), Paint()..color = v == 0 ? none.withValues(alpha: .5) : color);
    }
  }

  @override
  bool shouldRepaint(_Bars old) => old.values != values || old.color != color || old.none != none || old.way != way;
}

class WorkButton extends StatelessWidget {
  const WorkButton({super.key, required this.label, required this.icon, required this.onPressed, this.busy = false});
  final String label;
  final LucideIcon icon;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlacierPressable(
      onPressed: busy ? null : onPressed,
      semanticLabel: label,
      excludeSemantics: true,
      builder: (context, state) => Opacity(
        opacity: busy ? .5 : 1,
        child: Container(
          constraints: BoxConstraints(minHeight: t.touchLayout ? 40 : 32),
          padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(1)),
          decoration: BoxDecoration(
            color: t.color('app-paper-3').withValues(alpha: state.pressed ? .6 : 1),
            borderRadius: BorderRadius.circular(lookCorner(t, '0.6rem')),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            AppIcon(icon, size: 15, color: t.color('app-ink'), wash: false),
            SizedBox(width: t.space(2)),
            Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink'), height: 1.25))),
          ]),
        ),
      ),
    );
  }
}

/// Its pictures side by side, each opened by a press. One in the app's own store is asked for there; any other goes through
/// the relay, as a link's picture does, so its host never sees who looked.
class WorkPictures extends StatelessWidget {
  const WorkPictures(this.pictures, {super.key, required this.onOpen, this.height = 132, this.wide = false});
  final List<WorkPicture> pictures;
  final VoidCallback onOpen;
  final double height;

  /// One picture across the card (a design), not a strip of phones' screenshots.
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final corner = BorderRadius.circular(lookCorner(t, '0.6rem'));
    if (Boned.within(context)) return const SizedBox.shrink();
    Widget one(WorkPicture p) {
      final url = p.own ? p.url : Embeds.pictureAt(p.url);
      if (url == null) return const SizedBox.shrink();
      return GlacierPressable(
        onPressed: onOpen,
        semanticLabel: p.name.isEmpty ? 'Open picture'.t : p.name,
        builder: (context, state) => ClipRRect(
          borderRadius: corner,
          child: Image(
            image: fittedPicture(NetworkImage(url), wide ? 1200 : 480, wholeDecodeHeight(context, height)),
            height: height,
            width: wide ? double.infinity : null,
            fit: wide ? BoxFit.cover : BoxFit.contain,
            excludeFromSemantics: true,
            frameBuilder: SkeletonPicture.sized(wide ? 320 : height * .5, height),
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
      );
    }

    if (wide) return one(pictures.first);
    return Wrap(spacing: t.space(2), runSpacing: t.space(2), children: [for (final p in pictures.take(3)) one(p)]);
  }
}

/// A database by its statuses: a column each, side by side, pulled along where there are more than there is room for.
class WorkBoard extends StatelessWidget {
  const WorkBoard(this.columns, {super.key});
  final List<WorkColumn> columns;

  static const _least = 168.0, _rows = 4;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final small = pageText(t, t.fontSize('sm'), color: t.color('app-ink'), height: 1.3), muted = pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'));
    if (columns.isEmpty) return Text('Nothing in it yet'.t, style: muted);
    return LayoutBuilder(builder: (context, box) {
      final gap = t.space(2), n = columns.length;
      final wide = math.max(_least, (box.maxWidth - gap * (n - 1)) / n);
      Widget column(WorkColumn c) => SizedBox(
            key: ValueKey('work-column-${c.state.name}'),
            width: wide,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: EdgeInsets.only(bottom: t.space(1) + 1),
                child: Row(children: [
                  Container(width: 7, height: 7, decoration: BoxDecoration(color: c.state.tint == null ? workInk(t, c.state.tone) : Color(c.state.tint!), shape: BoxShape.circle)),
                  const SizedBox(width: 6),
                  Expanded(child: Text(workStateWords(c.state), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink')))),
                  Text('${c.count}', style: muted),
                ]),
              ),
              for (final r in c.rows.take(_rows))
                Container(
                  margin: const EdgeInsets.only(bottom: 4),
                  padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: 6),
                  decoration: BoxDecoration(color: t.color('app-paper-3'), borderRadius: BorderRadius.circular(lookCorner(t, '0.45rem'))),
                  child: Text(r, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                ),
              if (c.count > _rows) Text('and {n} more'.tf({'n': c.count - _rows}), style: muted),
            ]),
          );
      final row = Row(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        for (final (i, c) in columns.indexed) Padding(padding: EdgeInsetsDirectional.only(start: i == 0 ? 0 : gap), child: column(c)),
      ]);
      return wide * n + gap * (n - 1) <= box.maxWidth + 1 ? row : SingleChildScrollView(scrollDirection: Axis.horizontal, child: row);
    });
  }
}

/// How far along it is.
class WorkProgress extends StatelessWidget {
  const WorkProgress(this.value, {super.key, required this.color});
  final double value;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
        value: '${(value * 100).round()}%',
        child: ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: SizedBox(
            height: 5,
            width: double.infinity,
            child: ColoredBox(
              color: context.tokens.color('app-paper-3'),
              child: FractionallySizedBox(alignment: AlignmentDirectional.centerStart, widthFactor: value.clamp(0, 1), child: ColoredBox(color: color)),
            ),
          ),
        ),
      );
}
