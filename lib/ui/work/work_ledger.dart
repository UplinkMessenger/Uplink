/// The Ledger: pages, issues and builds as the lines of one list, each opened in place by a press. How bots' posts and
/// links are drawn unless the person chose cards (WorkLook).
library;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../appearance/backgrounds.dart' show lookCorner;
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../work/work_item.dart';
import '../../work/work_net.dart';
import '../common/boned.dart';
import '../common/common.dart';
import '../motion/fold.dart';
import 'work_details.dart';
import 'work_parts.dart';
import 'work_watch.dart';

class WorkLedger extends StatefulWidget {
  const WorkLedger({super.key, required this.entries, this.onSeen, this.opened});
  final List<WorkEntry> entries;
  final void Function(WorkEntry entry, WorkSeen seen)? onSeen;

  /// The line that is open from the start: the example in Settings.
  final String? opened;

  @override
  State<WorkLedger> createState() => _WorkLedgerState();
}

class _WorkLedgerState extends State<WorkLedger> {
  late final _open = {?widget.opened};

  /// The lines it began with. One that comes after opens its own room.
  late final _first = {for (final e in widget.entries) _id(e)};

  /// A line's place among the others, where one thing was posted about twice.
  static String _id(WorkEntry e) => '${e.key}@${e.at?.millisecondsSinceEpoch ?? 0}';

  @override
  Widget build(BuildContext context) {
    final t = context.tokens, rule = BorderSide(color: t.color('app-rule'));
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(border: Border.fromBorderSide(rule), borderRadius: BorderRadius.circular(lookCorner(t, '0.85rem'))),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(lookCorner(t, '0.85rem')),
        child: ColoredBox(
          color: t.color('app-paper-2'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            for (final (i, e) in widget.entries.indexed)
              Unfold(
                key: ValueKey('work-line-${_id(e)}'),
                onInsert: !_first.contains(_id(e)),
                from: Alignment.topCenter,
                child: DecoratedBox(
                decoration: BoxDecoration(color: e.focused ? t.color('app-accent').withValues(alpha: .12) : null, border: i == 0 ? null : Border(top: rule)),
                child: WorkWatch(
                  entry: e,
                  onSeen: widget.onSeen,
                  builder: (context, seen, again) => _WorkLine(
                    entry: e, seen: seen, again: again, open: _open.contains(_id(e)),
                    onPressed: () => setState(() => _open.contains(_id(e)) ? _open.remove(_id(e)) : _open.add(_id(e))),
                  ),
                ),
              )),
          ]),
        ),
      ),
    );
  }
}

class _WorkLine extends StatelessWidget {
  const _WorkLine({required this.entry, required this.seen, required this.again, required this.open, required this.onPressed});
  final WorkEntry entry;
  final WorkSeen seen;
  final VoidCallback again, onPressed;
  final bool open;

  /// From this wide on, everything is on one line.
  static const _wide = 600.0;
  static const _none = WorkError(WorkTrouble.hidden);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (seen.waiting && seen.item == null) {
      final stand = WorkItem(link: entry.link, title: boneWords(26), note: boneWords(14), state: WorkState.theirs(boneWords(8), WorkTone.quiet), at: DateTime(2026));
      return Boned(label: 'Loading'.t, child: _line(context, t, stand));
    }
    final item = seen.item;
    final line = item == null
        ? _line(context, t, WorkItem(link: entry.link, title: workKindName(entry.link), note: workErrorWords(seen.error ?? _none, entry.link.service)), known: false)
        : _line(context, t, item);
    final pad = t.space(3);
    return MenuTarget(
      open: () => workMenu(context, entry, item),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        GlacierPressable(
          onPressed: onPressed,
          onLongPress: () => workMenu(context, entry, item),
          pressScale: null,
          semanticLabel: [
            entry.link.service.label, item?.title ?? workKindName(entry.link), if (item?.state != null) workStateWords(item!.state!), if (item != null) item.note,
          ].where((w) => w.isNotEmpty).join(', '),
          excludeSemantics: true,
          builder: (context, state) => ColoredBox(color: state.pressed ? t.color('app-paper-3') : const Color(0x00000000), child: line),
        ),
        Unfold(
          from: Alignment.topCenter,
          child: !open
              ? null
              : Padding(
                  // Under the title, clear of the mark.
                  padding: EdgeInsetsDirectional.fromSTEB(pad + 22 + t.space(3), 0, pad, pad),
                  child: item == null ? WorkTroubled(entry: entry, error: seen.error ?? _none, again: again) : WorkDetails(entry: entry, item: item, error: seen.error),
                ),
        ),
      ]),
    );
  }

  Widget _line(BuildContext context, Tokens t, WorkItem item, {bool known = true}) => LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= _wide, pad = t.space(3);
        final title = Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color(known ? 'app-ink' : 'app-ink-2'), height: 1.35));
        final note = Text(item.note, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2'), height: 1.35));
        final at = entry.at ?? item.at;
        // Among the posts of one run, whose day the chat has said, the hour.
        final when = at == null ? null : Text(entry.at == null ? listWhen(at) : clock(at), maxLines: 1, softWrap: false, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'), height: 1.35));
        final pill = item.state == null ? null : WorkPill(item.state!);
        // Someone, or that nobody has it. A thing nobody takes on (a file, a build a robot made) has neither.
        final face = item.owner != null || item.ownable ? WorkFace(item.owner, size: 20) : null;
        return Padding(
          padding: EdgeInsetsDirectional.fromSTEB(pad, t.space(2), pad, t.space(2)),
          child: Row(children: [
            BoneWhole(child: WorkMark(entry.link.service)),
            SizedBox(width: pad),
            if (wide) ...[
              Expanded(flex: 9, child: title),
              SizedBox(width: pad),
              Expanded(flex: 5, child: note),
              SizedBox(width: pad),
              SizedBox(width: 118, child: Align(alignment: AlignmentDirectional.centerStart, child: pill)),
              SizedBox(width: 30, child: Center(child: face)),
              SizedBox(width: 66, child: Align(alignment: AlignmentDirectional.centerEnd, child: when)),
            ] else
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                  Row(children: [Expanded(child: title), if (when != null) ...[SizedBox(width: t.space(2)), when]]),
                  if (pill != null || item.note.isNotEmpty || face != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Row(children: [
                        if (pill != null) ...[ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth * .5), child: pill), SizedBox(width: t.space(2))],
                        Expanded(child: note),
                        if (face != null) ...[SizedBox(width: t.space(2)), face],
                      ]),
                    ),
                ]),
              ),
          ]),
        );
      });
}

/// A run of bots' posts as one list, in the place of the posts: who, from when to when, and only what needs someone
/// where that is asked for.
class WorkRun extends StatefulWidget {
  const WorkRun({super.key, required this.entries});

  /// Oldest first.
  final List<WorkEntry> entries;

  @override
  State<WorkRun> createState() => _WorkRunState();
}

class _WorkRunState extends State<WorkRun> {
  /// The newest of a long run are shown, and the ones before them at a press.
  static const _most = 8;
  bool _all = false, _needy = false;

  /// What each came to, by its link: what needs someone is told by the app, once it has answered.
  final _needs = <String, bool>{};

  bool _needsSomeone(WorkEntry e) => _needs[e.key] ?? e.copy?.needs ?? false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens, all = widget.entries;
    final needy = all.where(_needsSomeone).toList();
    final filtered = _needy && needy.isNotEmpty;
    final wanted = filtered ? needy : all;
    final earlier = _all || wanted.length <= _most ? 0 : wanted.length - _most;
    final services = {for (final e in all.reversed) e.link.service}.toList();
    final from = all.first.at!, to = all.last.at!;
    final time = clock(from) == clock(to) ? clock(to) : '{from} to {to}'.tf({'from': clock(from), 'to': clock(to)});
    final name = services.length == 1 ? services.single.label : '{n} apps'.tf({'n': services.length});
    final face = t.lenOf('2rem');
    final head = Row(children: [
      Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.lenOf('0.875rem'), weight: 'semibold', color: t.color('app-ink')))),
      SizedBox(width: t.space(2)),
      Flexible(child: Text(time, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.lenOf('0.6875rem'), color: t.color('app-ink-3')))),
    ]);
    // Worth a choice only where some of it does and some doesn't.
    final filter = needy.isEmpty || needy.length == all.length
        ? null
        : GlacierSegmentedControl(
            key: const ValueKey('work-filter'),
            size: GlacierSegmentedSize.sm,
            ariaLabel: 'Which to show'.t,
            value: filtered ? 'needy' : 'all',
            onValueChange: (v) => setState(() => _needy = v == 'needy'),
            options: [
              GlacierSegmentedOption(value: 'all', label: Text('All {n}'.tf({'n': all.length}))),
              GlacierSegmentedOption(value: 'needy', label: Text('Needs someone {n}'.tf({'n': needy.length}))),
            ],
          );
    return Padding(
      padding: EdgeInsetsDirectional.only(top: t.space(5), start: t.space(1), end: t.space(1)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: face + t.space(3),
          child: Align(
            alignment: AlignmentDirectional.topStart,
            child: SizedBox.square(
              dimension: face,
              child: services.length == 1
                  ? WorkMark(services.single, size: face)
                  : Stack(children: [
                      PositionedDirectional(start: 0, top: 0, child: WorkMark(services[1], size: face * .66)),
                      PositionedDirectional(end: 0, bottom: 0, child: WorkMark(services[0], size: face * .66)),
                    ]),
            ),
          ),
        ),
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                LayoutBuilder(builder: (context, box) => filter == null
                    ? head
                    : box.maxWidth < 460
                        ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [head, SizedBox(height: t.space(1)), filter])
                        : Row(children: [Expanded(child: head), SizedBox(width: t.space(3)), filter])),
                SizedBox(height: t.space(1) + 2),
                if (earlier > 0)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Padding(
                      padding: EdgeInsets.only(bottom: t.space(1)),
                      child: GlacierPressable(
                        key: const ValueKey('work-earlier'),
                        onPressed: () => setState(() => _all = true),
                        builder: (context, state) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                          child: Text('Show {n} earlier'.tf({'n': earlier}), style: pageText(t, t.fontSize('xs'), weight: 'medium', color: t.color('app-ink-2'))),
                        ),
                      ),
                    ),
                  ),
                WorkLedger(
                  entries: wanted.sublist(earlier),
                  onSeen: (e, seen) {
                    final needs = seen.item?.needs ?? false;
                    if (_needsSomeone(e) != needs) setState(() => _needs[e.key] = needs);
                  },
                ),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}
