/// Sentry's issues: what broke, where in the code, how often in the last day, and who has it.
/// https://docs.sentry.io/api/events/.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import '../../art/app_icon.dart';
import '../../l10n/words.dart';
import '../work_item.dart';
import '../work_link.dart';
import '../work_net.dart';
import '../work_reader.dart';

class SentryReader extends WorkReader {
  const SentryReader();

  @override
  WorkService get service => WorkService.sentry;
  @override
  String get tokenPage => 'https://sentry.io/settings/account/api/auth-tokens/';
  @override
  String get tokenStart => 'sntryu_…';
  @override
  String get tokenHelp => 'Make a personal token that may read your organization and read and write issues and events. Without write, issues can be read here and not resolved.'.t;

  @override
  WorkItem show(WorkAccount account, WorkLink link, core.WorkPlan plan) {
    final card = plan.issue!;
    final events = card.events, people = card.people, issue = card.status;
    final said = events == 1 ? '1 event'.t : '{n} events'.tf({'n': _short(events)});
    final whom = people == 1 ? '1 person'.t : '{n} people'.tf({'n': _short(people)});
    final version = card.version;
    return WorkItem(
      link: link.opening(card.url),
      title: card.title,
      where: card.project,
      note: people > 0 ? '$said, $whom' : said,
      code: card.culprit,
      state: WorkState(issue.name, WorkTone.values.byName(issue.tone)),
      facts: [
        said,
        if (people > 0) whom,
        if (version.isNotEmpty) 'Since {version}'.tf({'version': version}),
      ],
      bars: issue.bars,
      owner: card.owner == null ? null : WorkPerson(card.owner!, id: card.ownerId),
      ownable: true,
      at: workTime(plan.at),
      needs: issue.needs,
      acts: [
        if (issue.open)
          const WorkAct('resolve', label: 'Resolve', icon: Lucide.circleCheck, done: 'Resolved in Sentry')
        else
          const WorkAct('unresolve', label: 'Reopen', icon: Lucide.undo2, done: 'Open again in Sentry'),
        if (issue.assign) const WorkAct('assign', label: 'Assign to me', icon: Lucide.userPlus, done: 'Assigned to you'),
      ],
    );
  }

  static String _short(int n) => n < 10000 ? '$n' : n < 1000000 ? '${n ~/ 1000}k' : '${(n / 1000000).toStringAsFixed(1)}m';
}
