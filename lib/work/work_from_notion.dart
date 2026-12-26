/// A circle's own Notion (lib/plugins/notion.dart), read with the circle's token for everyone in it, as a [WorkItem], so
/// both looks draw it as they draw the rest.
library;

import '../l10n/words.dart';
import '../notion/notion.dart';
import 'readers/notion.dart';
import 'work_item.dart';
import 'work_link.dart';
import 'work_net.dart';

WorkItem workOfNotion(WorkLink link, NotionCard c) {
  WorkState? stage;
  WorkPerson? owner;
  final fields = <WorkField>[];
  for (final f in c.facts) {
    WorkState? as;
    if (NotionReader.isPriority(f.name)) {
      as = WorkState.theirs(f.value, NotionReader.toneOfPriority(f.value));
    } else if (f.colour != null) {
      as = WorkState.theirs(f.value, NotionReader.toneOfColour(f.colour));
      if (NotionReader.isStage(f.name)) stage ??= as;
    } else if (NotionReader.isOwner(f.name)) {
      owner ??= WorkPerson(f.value);
    }
    fields.add(WorkField.theirs(f.name, f.value, state: as));
  }
  return WorkItem(
    link: c.url.isEmpty ? link : link.opening(c.url),
    title: c.icon == null ? c.title : '${c.icon} ${c.title}',
    note: c.isBoard
        ? c.more ? 'More than {n} pages'.tf({'n': c.count}) : c.count == 1 ? '1 page'.t : '{n} pages'.tf({'n': c.count})
        : [for (final f in fields) if (f.state != stage) f.value].take(2).join(', '),
    words: c.excerpt,
    state: stage,
    fields: fields,
    owner: owner,
    columns: c.columns == null
        ? null
        : [for (final k in c.columns!) WorkColumn(WorkState.theirs(k.name, NotionReader.toneOfColour(k.colour), tint: NotionReader.hueOf(k.colour)), [for (final r in k.rows.take(4)) r.icon == null ? r.title : '${r.icon} ${r.title}'], count: k.rows.length)],
    needs: false,
  );
}

WorkError workNotionError(Object? e) => e is NotionError
    ? WorkError(switch (e.problem) { NotionProblem.token => WorkTrouble.odd, NotionProblem.notShared => WorkTrouble.odd, NotionProblem.busy => WorkTrouble.busy, NotionProblem.other => WorkTrouble.offline }, e.words)
    : const WorkError(WorkTrouble.offline);
