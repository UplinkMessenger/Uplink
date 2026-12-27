/// Vercel's deployments: which branch, how it went, how long it took, and the site it made.
/// https://vercel.com/docs/rest-api. It offers no picture of the site, so none is drawn.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import '../../art/app_icon.dart';
import '../../l10n/words.dart';
import '../work_item.dart';
import '../work_link.dart';
import '../work_net.dart';
import '../work_reader.dart';

class VercelReader extends WorkReader {
  const VercelReader();

  @override
  WorkService get service => WorkService.vercel;
  @override
  String get tokenPage => 'https://vercel.com/account/tokens';
  @override
  String get tokenStart => 'vcp_…';
  @override
  String get tokenHelp => 'Make a token for your account or for one team. It opens the deployments that it covers.'.t;

  @override
  WorkItem show(WorkAccount account, WorkLink link, core.WorkPlan card) {
    final deploy = card.deployment!;
    final from = workTime(card.started), to = workTime(card.at);
    final took = from != null && to != null && to.isAfter(from) ? workSpan(to.difference(from)) : '';
    final state = deploy.status, live = deploy.live, branch = deploy.branch, by = deploy.user, url = deploy.url;
    return WorkItem(
      link: link,
      title: deploy.title,
      where: live ? 'Production'.t : 'Preview'.t,
      note: [if (branch.isNotEmpty) branch, if (state.name == 'Ready' && took.isNotEmpty) 'built in {time}'.tf({'time': took}) else if (deploy.error.isNotEmpty) deploy.error].join(', '),
      words: deploy.words,
      state: state.name.isEmpty ? null : WorkState(state.name, WorkTone.values.byName(state.tone)),
      facts: [
        live ? 'Production'.t : 'Preview'.t,
        if (branch.isNotEmpty) branch,
        if (state.name == 'Ready' && took.isNotEmpty) 'Built in {time}'.tf({'time': took}),
      ],
      owner: by.isEmpty ? null : WorkPerson(by),
      at: to ?? workTime(card.made),
      moving: state.moving,
      needs: state.needs,
      acts: [
        if (state.visit) WorkAct('open', label: live ? 'Open site' : 'Open preview', icon: Lucide.externalLink, does: WorkDoes.open, url: url),
        if (deploy.action case final action?)
          WorkAct(action, label: 'Deploy again', icon: Lucide.refreshCw, ask: live ? 'This deploys {name} to production, where everyone sees it.'.tf({'name': deploy.title}) : null, done: 'Deploying again'),
        if (state.visit) WorkAct('copy', label: 'Copy link', icon: Lucide.copy, does: WorkDoes.copy, url: url),
      ],
    );
  }
}
