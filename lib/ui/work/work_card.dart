/// The Working card: one page, issue or build with everything on it at once, its fields changed and its buttons pressed
/// where it stands. The other of the two looks (WorkLook).
library;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../appearance/backgrounds.dart' show lookCorner;
import '../../art/app_icon.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../sms.dart';
import '../../work/work_item.dart';
import '../../work/work_net.dart';
import '../common/boned.dart';
import '../common/common.dart';
import 'work_details.dart';
import 'work_parts.dart';
import 'work_settings.dart';
import 'work_watch.dart';

class WorkCard extends StatelessWidget {
  const WorkCard({super.key, required this.entry, this.onSeen});
  final WorkEntry entry;
  final void Function(WorkEntry entry, WorkSeen seen)? onSeen;

  @override
  Widget build(BuildContext context) => WorkWatch(
        entry: entry,
        onSeen: onSeen,
        builder: (context, seen, again) {
          final item = seen.item;
          if (item == null && seen.waiting) {
            return Boned(
              label: 'Loading'.t,
              child: _card(context, WorkItem(link: entry.link, title: boneWords(24), where: boneWords(12), words: boneWords(70), state: WorkState.theirs(boneWords(8), WorkTone.quiet)), null),
            );
          }
          return MenuTarget(
            open: () => workMenu(context, entry, item),
            child: item == null
                ? _card(context, WorkItem(link: entry.link, title: workKindName(entry.link)), WorkTroubled(entry: entry, error: seen.error ?? const WorkError(WorkTrouble.hidden), again: again))
                : _card(context, item, WorkDetails(entry: entry, item: item, error: seen.error, titled: true), error: seen.error),
          );
        },
      );

  Widget _card(BuildContext context, WorkItem item, Widget? under, {WorkError? error}) {
    final t = context.tokens, gap = t.space(2);
    final muted = pageText(t, t.fontSize('xs'), color: t.color('app-ink-2'), height: 1.35);
    // A field that says its state says it with the others, where it can be changed.
    final said = item.fields.any((f) => f.state != null && f.state == item.state);
    final place = item.where.isEmpty ? item.link.service.label : item.where;
    return Container(
      constraints: const BoxConstraints(maxWidth: 560),
      padding: EdgeInsets.all(t.space(3)),
      decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(lookCorner(t, '0.85rem')), border: Border.all(color: t.color('app-rule'))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          BoneWhole(child: WorkMark(item.link.service, size: 20)),
          SizedBox(width: gap),
          Expanded(child: Text(place, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted)),
          // Which of the person's accounts opened it.
          if (item.accountName.isNotEmpty && item.accountName != place) ...[
            SizedBox(width: gap),
            ConstrainedBox(constraints: const BoxConstraints(maxWidth: 170), child: Text(item.accountName, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'), height: 1.35))),
          ],
          // In its place where none did: said small, since a channel is many such cards.
          if (under is WorkDetails) if (workSignInWords(context, entry, item, error) case final words?)
            GlacierPressable(
              key: const ValueKey('work-connect'),
              onPressed: () => openWorkAccounts(context, item.link.service),
              builder: (context, state) => Opacity(
                opacity: state.buttonOpacity(),
                child: Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(gap, 6, 0, 6),
                  child: Text(words, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'medium', color: t.color('app-ink-2'), height: 1.35)),
                ),
              ),
            ),
          IconTap(key: const ValueKey('work-card-open'), icon: Lucide.externalLink, label: 'Open', size: 15, box: 30, color: t.color('app-ink-2'), onPressed: () => Sms.instance.openLink(item.link.url)),
        ]),
        const SizedBox(height: 2),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: GlacierPressable(
              onPressed: () => Sms.instance.openLink(item.link.url),
              onLongPress: () => workMenu(context, entry, item),
              builder: (context, state) => Opacity(
                opacity: state.buttonOpacity(),
                child: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'semibold', color: t.color('app-ink'), height: 1.3)),
              ),
            ),
          ),
          if (item.state != null && !said) ...[SizedBox(width: gap), ConstrainedBox(constraints: const BoxConstraints(maxWidth: 150), child: WorkPill(item.state!))],
        ]),
        // The details keep their own distance: a post may say nothing beyond its title.
        if (under != null) under is WorkDetails ? under : Padding(padding: EdgeInsets.only(top: gap), child: under),
      ]),
    );
  }
}
