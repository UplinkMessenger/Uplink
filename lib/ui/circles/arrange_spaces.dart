/// Arranging a circle's spaces: dragged into a new order by their handles, renamed, given a heading or another kind,
/// or taken out. For whoever may change the circle (its owner and the admins they made); each change is a new
/// manifest, said to everyone in it (Circles.moveSpace and the rest).
library;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../analytics/analytics.dart';
import '../../art/app_icon.dart';
import '../../circles/circles.dart';
import '../../kit/settings_type.dart';
import '../common/common.dart';
import '../dialup/bevel.dart';
import 'blend_ui.dart' show BlendBadge;
import 'circle_face.dart';
import 'new_circle.dart';
import '../../l10n/words.dart';

/// The page: the circle with [seed]'s spaces in their order, read again each time the circle changes.
class ArrangeCircleSpacesScreen extends StatelessWidget implements UsagePage {
  const ArrangeCircleSpacesScreen({super.key, required this.seed});
  final String seed;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'circle/arrange-spaces';

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final circles = Circles.instance;
    return ListenableBuilder(
      listenable: circles,
      builder: (context, _) {
        final c = circles.bySeed(seed);
        if (c == null) return GhostPage(title: 'Spaces', body: const Center(child: Tr('You left this circle.')));
        final spaces = c.spaces;
        final edit = circles.can(c, CirclePerm.spaces);
        final bevel = isBevelChrome(t);
        final muted = t.color('app-ink-3');
        final vertical = t.space(2);
        final rowStyle = (
          vertical: vertical,
          gap: SizedBox(width: t.space(3)),
          name: pageText(t, t.fontSize('md'), weight: 'semibold'),
          detail: pageText(t, t.fontSize('xs'), color: muted),
          grip: Padding(padding: EdgeInsets.all(vertical), child: AppIcon(Lucide.gripVertical, size: 20, color: muted)),
        );
        return GhostPage(
          title: 'Spaces in ${c.name}',
          actions: [
            if (edit) IconTap(key: const ValueKey('arrange-new-space'), icon: Lucide.plus, label: 'New space', size: 20, onPressed: () => push<void>(context, (_) => NewCircleSpaceScreen(circle: c))),
          ],
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(t.space(4), vertical, t.space(4), vertical),
              child: Text(
                edit ? 'Drag a space by its handle to move it. Press one to rename it, give it a grouping or another kind, or take it out.' : 'Only the circle\'s owner and the admins they made can arrange its spaces.',
                style: pageText(t, t.fontSize('sm'), color: muted, height: 1.4),
              ),
            ),
            Expanded(
              child: ReorderableList(
                padding: EdgeInsets.only(bottom: t.space(8) + MediaQuery.paddingOf(context).bottom),
                itemCount: spaces.length,
                // The space dragged, lifted on the page's raised paper (Dial-Up's: on its silver).
                proxyDecorator: (child, _, _) => ColoredBox(color: bevel ? DialupColors.of(t).chrome : t.color('app-paper-3'), child: child),
                onReorderItem: (from, to) {
                  if (!edit || to == from) return;
                  circles.moveSpace(c, spaces[from].seed, to);
                },
                itemBuilder: (context, i) {
                  final s = spaces[i];
                  return _ArrangeRow(key: ValueKey('arrange-${s.seed}'), index: i, circle: c, space: s, edit: edit, style: rowStyle);
                },
              ),
            ),
          ]),
        );
      },
    );
  }
}

/// A space's row has a drag handle and opens a menu when the user can edit.
class _ArrangeRow extends StatelessWidget {
  const _ArrangeRow({super.key, required this.index, required this.circle, required this.space, required this.edit, required this.style});
  final int index;
  final Circle circle;
  final CircleSpace space;
  final bool edit;
  final ({double vertical, Widget gap, TextStyle name, TextStyle detail, Widget grip}) style;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final line = [spaceKindTitle(space.kind), if (space.section != null) space.section!].join(' · ');
    final open = edit ? () => showArrangeSpaceMenu(context, circle, space) : null;
    // Hover, press and focus only change the surrounding highlight.
    final contents = Row(children: [
      if (space.isBlended) const BlendBadge(size: 32) else SpaceKindBadge(kind: space.kind, size: 32),
      style.gap,
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(space.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: style.name),
          Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: style.detail),
        ]),
      ),
      if (edit) ReorderableDragStartListener(index: index, child: Semantics(label: 'Move ${space.name}', child: style.grip)),
    ]);
    return GlacierPressable(
      onPressed: open,
      onLongPress: open,
      semanticLabel: '${space.name}, $line',
      builder: (context, state) => insetRow(t, state, vertical: style.vertical, child: contents),
    );
  }
}

/// A space's choices while arranging: rename, heading, kind, take out.
void showArrangeSpaceMenu(BuildContext context, Circle c, CircleSpace s) {
  final circles = Circles.instance;
  showChoices(context, title: '${s.name} · ${spaceKindTitle(s.kind)}', choices: [
    Choice('Rename', Lucide.pencil, () => askCircleWords(context, title: 'Rename ${s.name}', initial: s.name, then: (name) => circles.updateSpace(c, s.seed, name: name))),
    Choice('Grouping', Lucide.listTree, () => askCircleWords(context, title: 'Grouping for ${s.name}', initial: s.section ?? '', hint: 'Spaces in the same grouping are listed together. Leave it empty for none.', then: (h) => circles.updateSpace(c, s.seed, section: h.isEmpty ? null : h, clearSection: h.isEmpty))),
    for (final k in spaceKindsOffered)
      if (k != s.kind) Choice('Make it ${spaceKindTitle(k).toLowerCase()}', spaceKindIcon(k), () => circles.updateSpace(c, s.seed, kind: k), hint: spaceKindBlurb(k)),
    Choice('Delete space', Lucide.trash2, () => confirmRemoveCircleSpace(context, c, s), danger: true),
  ]);
}

/// Asks first, then takes [s] out of [c] for everyone.
void confirmRemoveCircleSpace(BuildContext context, Circle c, CircleSpace s) {
  showChoices(context, title: 'Delete ${s.name}? It goes from ${c.name} for everyone; messages already there stay on the phones that have them.', choices: [
    Choice('Delete space', Lucide.trash2, () async {
      final ok = await Circles.instance.removeSpace(c, s.seed);
      if (context.mounted) toast(context, ok ? '${s.name} deleted' : 'Couldn\'t delete ${s.name}', tone: ok ? GlacierToastTone.neutral : GlacierToastTone.danger);
    }, danger: true),
  ]);
}
