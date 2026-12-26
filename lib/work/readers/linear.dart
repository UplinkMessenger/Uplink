/// Linear's issues and projects. https://linear.app/developers/graphql.
library;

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
  @override
  bool looksLikeToken(String s) => RegExp(r'^lin_api_[A-Za-z0-9]{20,100}$').hasMatch(s);

  /// A personal key goes as it is, with no word before it.
  @override
  WorkAsk ask(WorkSend send, String token) => WorkAsk(send, 'api.linear.app', {'Authorization': token});

  @override
  Future<WorkAccount> who(WorkAsk ask, String token) async {
    final d = await ask.graph('/graphql', 'query { viewer { id name displayName } organization { id name urlKey } }');
    final me = workMap(d['viewer']), org = workMap(d['organization']);
    final id = workWords(me['id']), key = workWords(org['urlKey']).toLowerCase();
    if (id.isEmpty || key.isEmpty) throw const WorkError(WorkTrouble.odd);
    return WorkAccount(
      service: service, id: '${org['id']}/$id', token: token, name: workWords(org['name'], most: 60).isEmpty ? key : workWords(org['name'], most: 60),
      who: workWords(me['name'], most: 60), whoId: id, places: {key: ''},
    );
  }

  static const _priorities = [
    (4, WorkState('Low', WorkTone.quiet)),
    (3, WorkState('Medium', WorkTone.quiet)),
    (2, WorkState('High', WorkTone.attention)),
    (1, WorkState('Urgent', WorkTone.bad)),
    (0, WorkState('No priority', WorkTone.quiet)),
  ];

  static WorkTone _tone(Object? type) => switch (type) {
        'started' => WorkTone.going,
        'completed' => WorkTone.good,
        'triage' || 'paused' => WorkTone.attention,
        _ => WorkTone.quiet,
      };

  @override
  Future<WorkItem> read(WorkAsk ask, WorkAccount account, WorkLink link) async {
    if (!account.places.containsKey(link.place)) throw const WorkError(WorkTrouble.hidden);
    if (link.kind == WorkKind.project) return _project(ask, link);
    final i = workMap((await ask.graph('/graphql', r'''
query ($id: String!) { issue(id: $id) {
  id identifier title description priority dueDate updatedAt url
  state { id name type } assignee { id displayName } project { name }
  team { name states(first: 60) { nodes { id name type position } } }
} }''', {'id': link.id}))['issue']);
    if (i.isEmpty) throw const WorkError(WorkTrouble.hidden);
    final state = workMap(i['state']), team = workMap(i['team']), who = workMap(i['assignee']);
    final states = workList(workMap(team['states'])['nodes']).map(workMap).toList()..sort((a, b) => _place(a).compareTo(_place(b)));
    final now = state.isEmpty ? null : WorkState.theirs(workWords(state['name'], most: 60), _tone(state['type']), id: '${state['id']}');
    final n = (i['priority'] as num?)?.toInt() ?? 0;
    final priority = _priorities.where((p) => p.$1 == n).firstOrNull?.$2;
    final owner = who.isEmpty ? null : WorkPerson(workWords(who['displayName'], most: 60), id: '${who['id']}');
    final over = state['type'] == 'completed' || state['type'] == 'canceled' || state['type'] == 'duplicate';
    final url = workUrl(i['url']), due = workWords(i['dueDate']);
    return WorkItem(
      link: url.isEmpty ? link : link.opening(url),
      title: workWords(i['title'], most: 200),
      where: workWords(team['name'], most: 60),
      note: [workWords(i['identifier']), if (n > 0 && priority != null) priority.name.t.toLowerCase()].join(', '),
      words: workWords(i['description'], most: 280),
      state: now,
      fields: [
        WorkField('Status', now?.name ?? '', state: now, key: 'state', choices: [
          for (final s in states) WorkState.theirs(workWords(s['name'], most: 60), _tone(s['type']), id: '${s['id']}'),
        ]),
        WorkField('Priority', priority?.name.t ?? '', state: priority, key: 'priority', choices: [for (final p in _priorities) p.$2]),
        if (owner != null) WorkField('Assigned to', owner.name),
        if (due.isNotEmpty) WorkField('Due', due),
        if (workWords(workMap(i['project'])['name']).isNotEmpty) WorkField('Project', workWords(workMap(i['project'])['name'], most: 60)),
      ],
      owner: owner,
      ownable: true,
      at: workTime(i['updatedAt']),
      needs: !over && owner == null && (n == 1 || n == 2),
      acts: [
        if (owner?.id != account.whoId) const WorkAct('assign', label: 'Assign to me', icon: Lucide.userPlus, done: 'Assigned to you'),
        const WorkAct('comment', label: 'Comment', icon: Lucide.messageSquare, does: WorkDoes.comment, done: 'Comment added'),
      ],
    );
  }

  /// A team's states in the order work goes through them.
  static double _place(Map<String, Object?> s) {
    final kind = const ['triage', 'backlog', 'unstarted', 'started', 'completed', 'canceled', 'duplicate'].indexOf('${s['type']}');
    return kind * 100000.0 + ((s['position'] as num?)?.toDouble() ?? 0);
  }

  Future<WorkItem> _project(WorkAsk ask, WorkLink link) async {
    final p = workMap((await ask.graph('/graphql', r'''
query ($id: String!) { project(id: $id) {
  name description progress targetDate updatedAt url status { name type } lead { id displayName }
} }''', {'id': link.id}))['project']);
    if (p.isEmpty) throw const WorkError(WorkTrouble.hidden);
    final status = workMap(p['status']), lead = workMap(p['lead']), url = workUrl(p['url']), due = workWords(p['targetDate']);
    final done = (p['progress'] as num?)?.toDouble();
    return WorkItem(
      link: url.isEmpty ? link : link.opening(url),
      title: workWords(p['name'], most: 200),
      where: 'Project'.t,
      note: [if (done != null) '{n}% done'.tf({'n': (done * 100).round()}), if (due.isNotEmpty) 'due {date}'.tf({'date': due})].join(', '),
      words: workWords(p['description'], most: 280),
      state: status.isEmpty ? null : WorkState.theirs(workWords(status['name'], most: 60), _tone(status['type'])),
      progress: done?.clamp(0, 1).toDouble(),
      owner: lead.isEmpty ? null : WorkPerson(workWords(lead['displayName'], most: 60), id: '${lead['id']}'),
      at: workTime(p['updatedAt']),
      needs: false,
    );
  }

  static Future<void> _update(WorkAsk ask, WorkLink link, Map<String, Object?> input) async {
    final d = await ask.graph('/graphql', r'mutation ($id: String!, $input: IssueUpdateInput!) { issueUpdate(id: $id, input: $input) { success } }', {'id': link.id, 'input': input});
    if (workMap(d['issueUpdate'])['success'] != true) throw const WorkError(WorkTrouble.odd);
  }

  @override
  Future<void> change(WorkAsk ask, WorkAccount account, WorkItem item, WorkField field, WorkState to) =>
      _update(ask, item.link, field.key == 'priority' ? {'priority': _priorities.firstWhere((p) => p.$2 == to).$1} : {'stateId': to.id});

  @override
  Future<void> act(WorkAsk ask, WorkAccount account, WorkItem item, WorkAct act, String words) async {
    if (act.id == 'assign') return _update(ask, item.link, {'assigneeId': account.whoId});
    final d = await ask.graph('/graphql', r'mutation ($input: CommentCreateInput!) { commentCreate(input: $input) { success } }', {'input': {'issueId': item.link.id, 'body': words}});
    if (workMap(d['commentCreate'])['success'] != true) throw const WorkError(WorkTrouble.odd);
  }
}
