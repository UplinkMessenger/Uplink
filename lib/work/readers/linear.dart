/// Linear's issues and projects. https://linear.app/developers/graphql.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import '../../art/app_icon.dart';
import '../../l10n/words.dart';
import '../work_item.dart';
import '../work_link.dart';
import '../work_net.dart';
import '../work_reader.dart';

class LinearReader extends WorkReader {
  const LinearReader();

  @override
  WorkService get service => WorkService.linear;
  @override
  String get tokenPage => 'https://linear.app/settings/account/security';
  @override
  String get tokenStart => 'lin_api_…';
  @override
  String get tokenHelp => 'Make a personal API key. Each key opens one workspace, so add another for each.'.t;

  static WorkState _priority(core.WorkChoice p) => WorkState(p.name, WorkTone.values.byName(p.tone));
  static final _priorities = core.workPriorities().map(_priority).toList();
  static WorkState _state(core.WorkChoice s) => WorkState.theirs(s.name, WorkTone.values.byName(s.tone), id: s.id);

  @override
  WorkItem show(WorkAccount account, WorkLink link, core.WorkPlan card) {
    final item = card.linear!;
    final owner = item.owner == null ? null : WorkPerson(item.owner!, id: item.ownerId);
    final now = item.status == null ? null : _state(item.status!);
    final at = workTime(card.at);
    final opening = link.opening(item.url);
    if (link.kind == WorkKind.project) {
      return WorkItem(
        link: opening,
        title: item.title,
        where: 'Project'.t,
        note: [
          if (item.percent case final n?) '{n}% done'.tf({'n': n}),
          if (item.due.isNotEmpty) 'due {date}'.tf({'date': item.due}),
        ].join(', '),
        words: item.description,
        state: now,
        progress: item.progress,
        owner: owner,
        at: at,
        needs: item.needs,
      );
    }

    final priority = item.priority == null ? null : _priority(item.priority!);
    return WorkItem(
      link: opening,
      title: item.title,
      where: item.team,
      note: [item.identifier, if (priority != null && item.priority!.id != '0') priority.name.t.toLowerCase()].join(', '),
      words: item.description,
      state: now,
      fields: [
        WorkField('Status', now?.name ?? '', state: now, key: 'state', choices: item.states.map(_state).toList()),
        WorkField('Priority', priority?.name.t ?? '', state: priority, key: 'priority', choices: _priorities),
        if (owner != null) WorkField('Assigned to', owner.name),
        if (item.due.isNotEmpty) WorkField('Due', item.due),
        if (item.project.isNotEmpty) WorkField('Project', item.project),
      ],
      owner: owner,
      ownable: true,
      at: at,
      needs: item.needs,
      acts: [
        if (item.assign) const WorkAct('assign', label: 'Assign to me', icon: Lucide.userPlus, done: 'Assigned to you'),
        const WorkAct('comment', label: 'Comment', icon: Lucide.messageSquare, does: WorkDoes.comment, done: 'Comment added'),
      ],
    );
  }
}
