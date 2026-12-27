/// Notion, read as one person: a page of a database with its status, its people and its pictures, or a database as a
/// board. The circle-wide reader is another thing (lib/notion/notion.dart): one token a whole circle reads with.
///
/// https://developers.notion.com/reference. Written for the version of its API that knows a database may hold several
/// sources, which the older one answers with an error.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import '../../art/app_icon.dart';
import '../../l10n/words.dart';
import '../work_item.dart';
import '../work_link.dart';
import '../work_net.dart';
import '../work_reader.dart';

class NotionReader extends WorkReader {
  const NotionReader();

  @override
  WorkService get service => WorkService.notion;
  @override
  String get tokenPage => 'https://www.notion.so/developers/tokens';
  @override
  String get tokenStart => 'ntn_…';
  @override
  String get tokenHelp => 'Make a token for one workspace with the Notion API turned on. It opens what you can open there. Add another for each workspace.'.t;

  /// Notion's own names for its colours, as marks.
  static int hueOf(Object? colour) => switch (colour) {
        'blue' => 0xff3b82f6,
        'green' => 0xff22a565,
        'yellow' => 0xffd9a514,
        'orange' => 0xffe08a1e,
        'red' => 0xffd9534f,
        'purple' => 0xff8a5cf6,
        'pink' => 0xffd6579b,
        'brown' => 0xff9a6b4f,
        _ => 0xff8a8a8a,
      };

  static WorkTone toneOfColour(Object? colour) => WorkTone.values.byName(core.workNotionColour(colour is String ? colour : ''));
  static WorkTone toneOfPriority(String name) => WorkTone.values.byName(core.workPriority(name));
  static bool isPriority(String field) => core.workFieldIs(field, 'priority');
  static bool saysPriority(String value) => core.workFieldIs(value, 'rank');
  static bool isStage(String field) => core.workFieldIs(field, 'stage');
  static bool isOwner(String field) => core.workFieldIs(field, 'owner');

  static WorkState _choice(core.WorkChoice c) =>
      WorkState.theirs(c.name, WorkTone.values.byName(c.tone), id: c.id, tint: c.colour.isEmpty ? null : hueOf(c.colour));

  @override
  WorkItem show(WorkAccount account, WorkLink link, core.WorkPlan card) {
    if (card.board case final board?) return _board(account, link, board, workTime(card.at));
    final shown = card.page!;
    return WorkItem(
      link: link.opening(shown.url),
      title: shown.title.isEmpty ? 'Untitled'.t : shown.title,
      where: shown.source.isEmpty ? account.name : shown.source,
      note: shown.note,
      words: shown.words,
      state: shown.state == null ? null : _choice(shown.state!),
      fields: [
        for (final f in shown.fields)
          WorkField.theirs(f.name, f.value, state: f.state == null ? null : _choice(f.state!), key: f.key, choices: f.choices.map(_choice).toList()),
      ],
      pictures: [for (final p in shown.pictures) WorkPicture(p.url, name: p.name, own: p.own)],
      owner: shown.owner == null ? null : WorkPerson(shown.owner!, id: shown.ownerId),
      ownable: shown.ownable,
      at: workTime(card.at),
      acts: [
        if (shown.assign case final id?) WorkAct(id, label: 'Assign to me', icon: Lucide.userPlus, done: 'Assigned to you'),
        const WorkAct('comment', label: 'Comment', icon: Lucide.messageSquare, does: WorkDoes.comment, done: 'Comment added'),
      ],
      needs: shown.needs,
    );
  }

  WorkItem _board(WorkAccount account, WorkLink link, core.WorkBoard board, DateTime? edited) {
    WorkState label(core.WorkLane lane) {
      if (lane.choice case final c?) return _choice(c);
      return lane.name.isEmpty ? const WorkState('Not set', WorkTone.quiet) : WorkState.theirs(lane.name, WorkTone.quiet);
    }
    return WorkItem(
      link: link,
      title: board.title.isEmpty ? 'Untitled'.t : board.title,
      where: account.name,
      note: board.more ? 'More than {n} pages'.tf({'n': board.count}) : board.count == 1 ? '1 page'.t : '{n} pages'.tf({'n': board.count}),
      at: edited,
      columns: [
        for (final lane in board.lanes) WorkColumn(label(lane), [for (final row in lane.rows) row.isEmpty ? 'Untitled'.t : row], count: lane.count),
      ],
    );
  }
}
