/// Vercel's deployments: which branch, how it went, how long it took, and the site it made.
/// https://vercel.com/docs/rest-api. It offers no picture of the site, so none is drawn.
library;

import 'dart:convert';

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
  bool looksLikeToken(String s) => core.workToken('vercel', s);

  @override
  WorkAsk ask(WorkSend send, String token) => WorkAsk(send, 'api.vercel.com', {'Authorization': 'Bearer $token'});

  @override
  Future<WorkAccount> who(WorkAsk ask, String token) async {
    // A token for one team may not say who made it, and one for a person may have no team: either is enough.
    var user = const <String, Object?>{};
    var teams = const <Map<String, Object?>>[];
    WorkError? refused;
    try {
      user = workMap((await ask.map('GET', '/v2/user'))['user']);
    } on WorkError catch (e) {
      if (e.trouble != WorkTrouble.hidden) rethrow;
      refused = e;
    }
    try {
      teams = workList((await ask.map('GET', '/v2/teams', query: {'limit': '60'}))['teams']).map(workMap).toList();
    } on WorkError catch (e) {
      if (e.trouble != WorkTrouble.hidden) rethrow;
      refused = e;
    }
    return identity(token, user, places: teams, unavailable: refused?.trouble ?? WorkTrouble.odd);
  }

  @override
  Future<WorkItem> read(WorkAsk ask, WorkAccount account, WorkLink link) async {
    for (final team in core.workScopes(places: jsonEncode(account.places), place: link.place, host: link.id)) {
      final scope = {if (team.isNotEmpty) 'teamId': team};
      try {
        var id = link.id;
        if (link.kind == WorkKind.project) {
          // A project is shown by how its last deployment went.
          final last = workMap(workList((await ask.map('GET', '/v7/deployments', query: {...scope, 'projectId': link.part, 'limit': '1'}))['deployments']).firstOrNull);
          id = '${last['uid'] ?? last['id'] ?? ''}';
          if (!core.workDeployment(id)) throw const WorkError(WorkTrouble.hidden);
        }
        return _shape(link, await ask.map('GET', '/v13/deployments/$id', query: {...scope, 'withGitRepoInfo': 'true'}), team);
      } on WorkError catch (e) {
        if (e.trouble != WorkTrouble.hidden) rethrow;
      }
    }
    throw const WorkError(WorkTrouble.hidden);
  }

  static WorkItem _shape(WorkLink link, Map<String, Object?> d, String team) {
    final deploy = core.workDeploy(jsonEncode(d), team);
    final from = workTime(d['buildingAt']), to = workTime(d['ready']);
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
      at: to ?? workTime(d['createdAt']),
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

  @override
  Future<void> act(WorkAsk ask, WorkAccount account, WorkItem item, WorkAct act, String words) async {
    final change = core.workRedeploy(act.id, item.title);
    if (change == null) throw const WorkError(WorkTrouble.readOnly);
    await ask.map('POST', '/v13/deployments', query: {'teamId': ?change.team}, body: jsonDecode(change.body));
  }
}
