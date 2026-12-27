/// A circle's own Notion (lib/plugins/notion.dart), read with the circle's token for everyone in it, as a [WorkItem], so
/// both looks draw it as they draw the rest.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import '../l10n/words.dart';
import '../notion/notion.dart';
import 'readers/notion.dart';
import 'work_item.dart';
import 'work_link.dart';
import 'work_net.dart';

WorkItem workOfNotion(WorkLink link, NotionCard c) {
  final shown = core.workSharedPage([for (final f in c.facts) (name: f.name, value: f.value, colour: f.colour)]);
  final fields = <WorkField>[];
  for (final (i, f) in c.facts.indexed) {
    final tone = shown.tones[i];
    final state = tone == null ? null : WorkState.theirs(f.value, WorkTone.values.byName(tone));
    fields.add(WorkField.theirs(f.name, f.value, state: state));
  }
  return WorkItem(
    link: link.opening(c.url),
    title: c.icon == null ? c.title : '${c.icon} ${c.title}',
    note: c.isBoard
        ? c.more ? 'More than {n} pages'.tf({'n': c.count}) : c.count == 1 ? '1 page'.t : '{n} pages'.tf({'n': c.count})
        : shown.note,
    words: c.excerpt,
    state: shown.stage == null ? null : fields[shown.stage!].state,
    fields: fields,
    owner: shown.owner == null ? null : WorkPerson(shown.owner!),
    columns: c.columns == null
        ? null
        : [for (final k in c.columns!) WorkColumn(WorkState.theirs(k.name, NotionReader.toneOfColour(k.colour), tint: NotionReader.hueOf(k.colour)), [for (final r in k.rows.take(shown.rows)) r.icon == null ? r.title : '${r.icon} ${r.title}'], count: k.rows.length)],
    needs: false,
  );
}

WorkError workNotionError(Object? e) => e is NotionError
    ? WorkError(WorkTrouble.values.byName(core.workPreviewTrouble('notion', e.problem.name)), e.words)
    : const WorkError(WorkTrouble.offline);
