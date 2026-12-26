/// Vercel's deployments: which branch, how it went, how long it took, and the site it made.
/// https://vercel.com/docs/rest-api. It offers no picture of the site, so none is drawn.
library;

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
  bool looksLikeToken(String s) => RegExp(r'^[A-Za-z0-9_]{20,200}$').hasMatch(s);

  @override
  WorkAsk ask(WorkSend send, String token) => WorkAsk(send, 'api.vercel.com', {'Authorization': 'Bearer $token'});

  static final _team = RegExp(r'^team_[A-Za-z0-9]{8,60}$');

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
      teams = [for (final t in workList((await ask.map('GET', '/v2/teams', query: {'limit': '60'}))['teams'])) if (_team.hasMatch('${workMap(t)['id']}')) workMap(t)];
    } on WorkError catch (e) {
      if (e.trouble != WorkTrouble.hidden) rethrow;
      refused = e;
    }
    if (user.isEmpty && teams.isEmpty) throw refused ?? const WorkError(WorkTrouble.odd);
    final names = [for (final t in teams) workWords(t['name'], most: 40)].where((n) => n.isNotEmpty).toList();
    final username = workWords(user['username'], most: 60), who = workWords(user['name'], most: 60);
    return WorkAccount(
      service: service, token: token,
      id: workWords(user['id'] ?? user['uid']).isNotEmpty ? workWords(user['id'] ?? user['uid']) : '${teams.first['id']}',
      name: names.length == 1 ? names.first : names.length > 1 ? '{name} and {n} more'.tf({'name': names.first, 'n': names.length - 1}) : who.isNotEmpty ? who : username.isNotEmpty ? username : 'Vercel',
      who: who.isNotEmpty ? who : username,
      whoId: workWords(user['id'] ?? user['uid']),
      places: {
        if (username.isNotEmpty) username.toLowerCase(): '',
        for (final t in teams) if (t['slug'] is String) '${t['slug']}'.toLowerCase(): '${t['id']}',
      },
    );
  }

  /// The teams a link may be in, the likeliest first: the one its address says, or whose name its site's ends with.
  static List<String> _scopes(WorkAccount a, WorkLink link) {
    if (link.place.isNotEmpty) return a.places.containsKey(link.place) ? [a.places[link.place]!] : const [];
    final host = link.id;
    final named = [for (final e in a.places.entries) if (host.endsWith('-${e.key}.vercel.app')) e.value];
    return {...named, '', ...a.places.values}.take(5).toList();
  }

  @override
  Future<WorkItem> read(WorkAsk ask, WorkAccount account, WorkLink link) async {
    for (final team in _scopes(account, link)) {
      final scope = {if (team.isNotEmpty) 'teamId': team};
      try {
        var id = link.id;
        if (link.kind == WorkKind.project) {
          // A project is shown by how its last deployment went.
          final last = workMap(workList((await ask.map('GET', '/v7/deployments', query: {...scope, 'projectId': link.part, 'limit': '1'}))['deployments']).firstOrNull);
          id = '${last['uid'] ?? last['id'] ?? ''}';
          if (!RegExp(r'^dpl_[A-Za-z0-9]{10,60}$').hasMatch(id)) throw const WorkError(WorkTrouble.hidden);
        }
        return _shape(link, await ask.map('GET', '/v13/deployments/$id', query: {...scope, 'withGitRepoInfo': 'true'}), team);
      } on WorkError catch (e) {
        if (e.trouble != WorkTrouble.hidden) rethrow;
      }
    }
    throw const WorkError(WorkTrouble.hidden);
  }

  static WorkItem _shape(WorkLink link, Map<String, Object?> d, String team) {
    final meta = workMap(d['meta']), git = workMap(d['gitSource']);
    String said(String what) {
      for (final from in const ['github', 'gitlab', 'bitbucket', 'git']) {
        final w = workWords(meta['$from$what'], most: 160);
        if (w.isNotEmpty) return w;
      }
      return '';
    }

    final live = d['target'] == 'production';
    final branch = workWords(git['ref'], most: 60).isNotEmpty ? workWords(git['ref'], most: 60) : said('CommitRef');
    final from = workTime(d['buildingAt']), to = workTime(d['ready']);
    final took = from != null && to != null && to.isAfter(from) ? workSpan(to.difference(from)) : '';
    final ready = d['readyState'] ?? d['status'];
    final state = switch (ready) {
      'READY' => const WorkState('Ready', WorkTone.good),
      'BUILDING' => const WorkState('Building', WorkTone.going),
      'QUEUED' || 'INITIALIZING' => const WorkState('Queued', WorkTone.quiet),
      'ERROR' => const WorkState('Failed', WorkTone.bad),
      'BLOCKED' => const WorkState('Blocked', WorkTone.attention),
      'CANCELED' => const WorkState('Canceled', WorkTone.quiet),
      _ => null,
    };
    final moving = ready == 'BUILDING' || ready == 'QUEUED' || ready == 'INITIALIZING';
    final site = workWords(d['url']), url = RegExp(r'^[a-z0-9.-]+$').hasMatch(site) ? 'https://$site' : '';
    final name = workWords(d['name'], most: 80).isNotEmpty ? workWords(d['name'], most: 80) : workWords(workMap(d['project'])['name'], most: 80);
    final by = workWords(workMap(d['creator'])['username'], most: 60);
    final about = said('CommitMessage');
    return WorkItem(
      link: link,
      title: name.isEmpty ? site : name,
      where: live ? 'Production'.t : 'Preview'.t,
      note: [if (branch.isNotEmpty) branch, if (ready == 'READY' && took.isNotEmpty) 'built in {time}'.tf({'time': took}) else if (ready == 'ERROR' && workWords(d['errorMessage']).isNotEmpty) workWords(d['errorMessage'], most: 90)].join(', '),
      words: ready == 'ERROR' && workWords(d['errorMessage']).isNotEmpty ? workWords(d['errorMessage']) : about,
      state: state,
      facts: [
        live ? 'Production'.t : 'Preview'.t,
        if (branch.isNotEmpty) branch,
        if (ready == 'READY' && took.isNotEmpty) 'Built in {time}'.tf({'time': took}),
      ],
      owner: by.isEmpty ? null : WorkPerson(by),
      at: to ?? workTime(d['createdAt']),
      moving: moving,
      needs: ready == 'ERROR',
      acts: [
        if (ready == 'READY' && url.isNotEmpty) WorkAct('open', label: live ? 'Open site' : 'Open preview', icon: Lucide.externalLink, does: WorkDoes.open, url: url),
        if ((ready == 'ERROR' || ready == 'CANCELED') && RegExp(r'^dpl_[A-Za-z0-9]{10,60}$').hasMatch('${d['id']}'))
          WorkAct('redeploy/${d['id']}/${live ? 'production' : ''}/$team', label: 'Deploy again', icon: Lucide.refreshCw, ask: live ? 'This deploys {name} to production, where everyone sees it.'.tf({'name': name}) : null, done: 'Deploying again'),
        if (ready == 'READY' && url.isNotEmpty) WorkAct('copy', label: 'Copy link', icon: Lucide.copy, does: WorkDoes.copy, url: url),
      ],
    );
  }

  @override
  Future<void> act(WorkAsk ask, WorkAccount account, WorkItem item, WorkAct act, String words) async {
    final parts = act.id.split('/');
    await ask.map('POST', '/v13/deployments', query: {if (parts[3].isNotEmpty) 'teamId': parts[3]}, body: {
      'name': item.title, 'deploymentId': parts[1], if (parts[2].isNotEmpty) 'target': parts[2],
    });
  }
}
