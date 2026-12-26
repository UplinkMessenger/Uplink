/// Notion, read as one person: a page of a database with its status, its people and its pictures, or a database as a
/// board. The circle-wide reader is another thing (lib/notion/notion.dart): one token a whole circle reads with.
///
/// https://developers.notion.com/reference. Written for the version of its API that knows a database may hold several
/// sources, which the older one answers with an error.
library;

import '../../art/app_icon.dart';
import '../../l10n/words.dart';
import '../../notion/notion.dart' show Notion;
import '../work_item.dart';
import '../work_link.dart';
import '../work_net.dart';
import '../work_reader.dart';

class NotionReader extends WorkReader {
  const NotionReader();
  static const version = '2025-09-03';

  @override
  WorkService get service => WorkService.notion;
  @override
  String get tokenPage => 'https://www.notion.so/developers/tokens';
  @override
  String get tokenStart => 'ntn_…';
  @override
  String get tokenHelp => 'Make a token for one workspace with the Notion API turned on. It opens what you can open there. Add another for each workspace.'.t;
  @override
  bool looksLikeToken(String s) => Notion.looksLikeToken(s);

  @override
  WorkAsk ask(WorkSend send, String token) => WorkAsk(send, 'api.notion.com', {'Authorization': 'Bearer $token', 'Notion-Version': version});

  @override
  Future<WorkAccount> who(WorkAsk ask, String token) async {
    final me = await ask.map('GET', '/v1/users/me');
    final bot = workMap(me['bot']), owner = workMap(bot['owner']);
    // A person's own token says whose it is; one made for a team says only the workspace.
    final user = workMap(owner['user']);
    final whoId = workWords(user['id']), space = workWords(bot['workspace_id']), id = workWords(me['id']);
    final name = workWords(bot['workspace_name'], most: 60), bots = workWords(me['name'], most: 60);
    final known = whoId.isNotEmpty ? whoId : id;
    if (known.isEmpty) throw const WorkError(WorkTrouble.odd);
    return WorkAccount(
      service: service, id: '$space/$known', token: token,
      name: name.isNotEmpty ? name : bots.isNotEmpty ? bots : 'Notion',
      who: workWords(user['name'], most: 60).isNotEmpty ? workWords(user['name'], most: 60) : whoId.isEmpty ? bots : '',
      whoId: whoId,
      places: {if (name.isNotEmpty) name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), ''): ''},
    );
  }

  @override
  Future<WorkItem> read(WorkAsk ask, WorkAccount account, WorkLink link) async {
    Future<WorkItem> page() async => _page(ask, account, link, await ask.map('GET', '/v1/pages/${link.id}'));
    Future<WorkItem> board() async => _board(ask, account, link, await ask.map('GET', '/v1/databases/${link.id}'));
    // A link doesn't say which it is: the likelier first, then the other.
    final first = link.kind == WorkKind.board ? board : page, other = link.kind == WorkKind.board ? page : board;
    try {
      return await first();
    } on WorkError catch (e) {
      if (e.trouble != WorkTrouble.hidden) rethrow;
      return other();
    }
  }

  static String _plain(Object? rich) => [for (final x in workList(rich)) workMap(x)['plain_text']].whereType<String>().join().trim();

  static String _titleOf(Map<String, Object?> props) {
    for (final p in props.values) {
      final m = workMap(p);
      if (m['type'] == 'title') return workWords(_plain(m['title']));
    }
    return '';
  }

  Future<Map<String, Object?>> _source(WorkAsk ask, String id) =>
      RegExp(r'^[0-9a-fA-F-]{32,36}$').hasMatch(id) ? ask.once('source/$id', () => ask.map('GET', '/v1/data_sources/$id')) : Future.value(const {});

  /// What Notion's own colour for a word means here, where its group doesn't say.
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

  static WorkTone toneOfColour(Object? colour) => switch (colour) {
        'red' => WorkTone.bad,
        'orange' || 'yellow' => WorkTone.attention,
        'green' => WorkTone.good,
        'blue' || 'purple' || 'pink' => WorkTone.going,
        _ => WorkTone.quiet,
      };

  static final _urgent = RegExp(r'^\W*(?:p0|p1|sev ?[01]|urgent|critical|blocker|highest)\b', caseSensitive: false);
  static final _high = RegExp(r'^\W*(?:p2|sev ?2|high)\b', caseSensitive: false);
  static final _low = RegExp(r'^\W*(?:p[3-9]|low|lowest|medium|normal|none)\b', caseSensitive: false);
  static final _priority = RegExp(r'priority|severity|urgency', caseSensitive: false);
  static final _stage = RegExp(r'^(?:status|state|stage|progress)$', caseSensitive: false);
  static final _owner = RegExp(r'assign|owner|person|who|lead|dri', caseSensitive: false);

  /// A priority says what it is by its name: a team's own colour for "High" may be any.
  static WorkTone toneOfPriority(String name) => _urgent.hasMatch(name) ? WorkTone.bad : _high.hasMatch(name) ? WorkTone.attention : WorkTone.quiet;
  static bool isPriority(String field) => _priority.hasMatch(field);
  static bool saysPriority(String value) => _urgent.hasMatch(value) || _high.hasMatch(value) || _low.hasMatch(value);
  static bool isStage(String field) => _stage.hasMatch(field.trim());
  static bool isOwner(String field) => _owner.hasMatch(field);

  /// The words a status or a choice may be, in the database's own order, each with its colour.
  static List<WorkState> _choices(Map<String, Object?> column, String field) {
    final type = column['type'];
    if (type != 'status' && type != 'select') return const [];
    final inner = workMap(column[type]);
    // A status stands in one of three groups, made in this order: to do, in progress, complete.
    final groups = workList(inner['groups']);
    WorkTone? grouped(Object? id) {
      for (final (i, g) in groups.indexed) {
        if (workList(workMap(g)['option_ids']).contains(id)) return i == 0 ? WorkTone.quiet : i == groups.length - 1 ? WorkTone.good : WorkTone.going;
      }
      return null;
    }

    return [
      for (final o in workList(inner['options']).map(workMap).take(40))
        if (workWords(o['name'], most: 80) case final name when name.isNotEmpty)
          WorkState.theirs(name, isPriority(field) ? toneOfPriority(name) : grouped(o['id']) ?? toneOfColour(o['color']), id: '${o['id'] ?? ''}', tint: hueOf(o['color'])),
    ];
  }

  static String _day(Object? d) {
    final at = workMap(d), start = at['start'];
    if (start is! String || start.length < 10) return '';
    final end = at['end'];
    return end is String && end.length >= 10 ? '${start.substring(0, 10)} – ${end.substring(0, 10)}' : start.substring(0, 10);
  }

  Future<WorkItem> _page(WorkAsk ask, WorkAccount account, WorkLink link, Map<String, Object?> page) async {
    final props = workMap(page['properties']);
    final parent = workMap(page['parent']);
    final sourceId = workWords(parent['data_source_id']);
    // The database it is a row of, and how it begins: neither is needed to say what the page is.
    final asked = await Future.wait([
      sourceId.isEmpty ? Future.value(const <String, Object?>{}) : _source(ask, sourceId).catchError((_) => const <String, Object?>{}),
      ask.map('GET', '/v1/blocks/${link.id}/children', query: {'page_size': '12'}).catchError((_) => const <String, Object?>{}),
    ]);
    final columns = workMap(asked[0]['properties']);
    final blocks = workList(asked[1]['results']).map(workMap);

    WorkState? state;
    final fields = <WorkField>[], acts = <WorkAct>[], pictures = <WorkPicture>[];
    WorkPerson? owner;
    var ownable = false, urgent = false, code = '', ownerKey = '', mine = false;
    final stage = props.entries.where((e) => workMap(e.value)['type'] == 'status').firstOrNull ??
        props.entries.where((e) => workMap(e.value)['type'] == 'select' && isStage(e.key)).firstOrNull;
    final people = [for (final e in props.entries) if (workMap(e.value)['type'] == 'people') e];
    final holder = people.where((e) => isOwner(e.key)).firstOrNull ?? people.firstOrNull;
    // The stage first, then the priority, as a card leads with them; the rest as Notion gives them.
    int rank(MapEntry<String, Object?> e) => e.key == stage?.key ? 0 : isPriority(e.key) ? 1 : e.key == holder?.key ? 2 : 3;
    final order = [for (var n = 0; n < 4; n++) for (final e in props.entries) if (rank(e) == n) e];
    for (final e in order) {
      final p = workMap(e.value), type = p['type'];
      switch (type) {
        case 'status' || 'select':
          final v = workMap(p[type]), name = workWords(v['name'], most: 80);
          final choices = _choices(workMap(columns[e.key]), e.key);
          if (name.isEmpty && choices.isEmpty) continue;
          final said = choices.where((c) => c.name == name).firstOrNull ?? (name.isEmpty ? null : WorkState.theirs(name, isPriority(e.key) ? toneOfPriority(name) : toneOfColour(v['color']), id: '${v['id'] ?? ''}'));
          if (e.key == stage?.key) state = said;
          if (isPriority(e.key) && said != null) urgent = said.tone == WorkTone.bad || said.tone == WorkTone.attention;
          fields.add(WorkField.theirs(e.key, name, state: said, key: '$type/${e.key}', choices: choices));
        case 'multi_select':
          final names = [for (final x in workList(p['multi_select'])) workWords(workMap(x)['name'], most: 60)].where((n) => n.isNotEmpty);
          if (names.isNotEmpty) fields.add(WorkField.theirs(e.key, names.take(4).join(', ')));
        case 'people':
          final list = workList(p['people']).map(workMap);
          final names = [for (final x in list) if (workWords(x['name'], most: 60) case final n when n.isNotEmpty) n];
          if (e.key == holder?.key) {
            ownable = true;
            ownerKey = e.key;
            mine = account.whoId.isNotEmpty && list.any((x) => x['id'] == account.whoId);
            if (list.isNotEmpty) owner = WorkPerson(names.firstOrNull ?? '', id: '${list.first['id'] ?? ''}');
          }
          if (names.isNotEmpty) fields.add(WorkField.theirs(e.key, names.take(3).join(', ')));
        case 'date':
          final d = _day(p['date']);
          if (d.isNotEmpty) fields.add(WorkField.theirs(e.key, d));
        case 'number':
          if (p['number'] is num) fields.add(WorkField.theirs(e.key, '${p['number']}'));
        case 'unique_id':
          final u = workMap(p['unique_id']);
          if (u['number'] is num) code = [if (u['prefix'] is String && u['prefix'] != '') u['prefix'], '${u['number']}'].join('-');
        case 'rich_text' || 'url' || 'email' || 'phone_number':
          final w = workWords(type == 'rich_text' ? _plain(p[type]) : p[type], most: 80);
          if (w.isNotEmpty) fields.add(WorkField.theirs(e.key, w));
        case 'files':
          pictures.addAll([for (final f in workList(p['files'])) ?_picture(workMap(f))]);
      }
    }
    final lines = <String>[];
    for (final b in blocks) {
      final inner = workMap(b[b['type']]);
      if (b['type'] == 'image') {
        final shown = _picture({...inner, 'name': 'image.png'});
        if (shown != null && !pictures.any((p) => p.url == shown.url)) pictures.add(shown);
      } else if (_plain(inner['rich_text']) case final w when w.isNotEmpty) {
        lines.add(w);
      }
    }
    final url = workUrl(page['url']);
    final done = state?.tone == WorkTone.good;
    if (ownable && account.whoId.isNotEmpty && !mine) acts.add(WorkAct('assign/$ownerKey', label: 'Assign to me', icon: Lucide.userPlus, done: 'Assigned to you'));
    acts.add(const WorkAct('comment', label: 'Comment', icon: Lucide.messageSquare, does: WorkDoes.comment, done: 'Comment added'));
    final title = _titleOf(props);
    final source = workWords(_plain(asked[0]['title']), most: 60);
    final loud = fields.where((f) => isPriority(f.name)).firstOrNull;
    return WorkItem(
      link: url.isEmpty ? link : link.opening(url),
      title: title.isEmpty ? 'Untitled'.t : title,
      where: source.isNotEmpty ? source : account.name,
      note: [if (code.isNotEmpty) code, if (loud != null && loud.value.isNotEmpty) loud.value, if (code.isEmpty && loud == null) source].where((w) => w.isNotEmpty).join(', '),
      words: workWords(lines.join(' '), most: 280),
      state: state,
      fields: fields.take(8).toList(),
      pictures: pictures.take(4).toList(),
      owner: owner,
      ownable: ownable,
      at: workTime(page['last_edited_time']),
      acts: acts,
      needs: urgent && ownable && owner == null && !done,
    );
  }

  static final _isPicture = RegExp(r'\.(?:png|jpe?g|webp|gif)$', caseSensitive: false);

  /// A file that is a picture. One of Notion's own is behind an address good for an hour.
  static WorkPicture? _picture(Map<String, Object?> f) {
    final name = workWords(f['name'], most: 120), own = f['type'] == 'file';
    final url = workUrl(workMap(f[f['type']])['url']);
    if (url.isEmpty) return null;
    final u = Uri.parse(url);
    if (!_isPicture.hasMatch(name) && !_isPicture.hasMatch(u.path)) return null;
    final store = u.host.endsWith('.amazonaws.com') || u.host.endsWith('.notion.so') || u.host.endsWith('.notion.com') || u.host.endsWith('.notionusercontent.com');
    return WorkPicture(url, name: name, own: own && store);
  }

  Future<WorkItem> _board(WorkAsk ask, WorkAccount account, WorkLink link, Map<String, Object?> db) async {
    final sourceId = workWords(workMap(workList(db['data_sources']).firstOrNull)['id']);
    if (sourceId.isEmpty) throw const WorkError(WorkTrouble.hidden);
    final source = await _source(ask, sourceId);
    final columns = workMap(source['properties']);
    // What it stands by: its status where it has one, else its first single choice.
    final by = columns.entries.where((e) => workMap(e.value)['type'] == 'status').firstOrNull ?? columns.entries.where((e) => workMap(e.value)['type'] == 'select').firstOrNull;
    final options = by == null ? const <WorkState>[] : _choices(workMap(by.value), by.key);
    final answer = await ask.map('POST', '/v1/data_sources/$sourceId/query', body: {
      'page_size': 60,
      'sorts': [{'timestamp': 'last_edited_time', 'direction': 'descending'}],
    });
    final under = <String, List<String>>{};
    DateTime? last;
    var count = 0;
    for (final r in workList(answer['results']).map(workMap)) {
      final props = workMap(r['properties']);
      final p = by == null ? const <String, Object?>{} : workMap(props[by.key]);
      final title = _titleOf(props);
      (under[workWords(workMap(p[p['type']])['name'], most: 80)] ??= []).add(title.isEmpty ? 'Untitled'.t : title);
      last ??= workTime(r['last_edited_time']);
      count++;
    }
    final more = answer['has_more'] == true;
    final named = _plain(db['title']);
    return WorkItem(
      link: link,
      title: named.isEmpty ? 'Untitled'.t : workWords(named),
      where: account.name,
      note: more ? 'More than {n} pages'.tf({'n': count}) : count == 1 ? '1 page'.t : '{n} pages'.tf({'n': count}),
      at: last,
      columns: [
        for (final o in options)
          if (under.remove(o.name) case final rows?) WorkColumn(o, rows.take(4).toList(), count: rows.length),
        for (final e in under.entries)
          WorkColumn(e.key.isEmpty ? const WorkState('Not set', WorkTone.quiet) : WorkState.theirs(e.key, WorkTone.quiet), e.value.take(4).toList(), count: e.value.length),
      ],
    );
  }

  @override
  Future<void> change(WorkAsk ask, WorkAccount account, WorkItem item, WorkField field, WorkState to) async {
    final at = field.key.indexOf('/'), type = field.key.substring(0, at), name = field.key.substring(at + 1);
    await ask.map('PATCH', '/v1/pages/${item.link.id}', body: {
      'properties': {name: {type: {if (to.id.isNotEmpty) 'id': to.id else 'name': to.name}}},
    });
  }

  @override
  Future<void> act(WorkAsk ask, WorkAccount account, WorkItem item, WorkAct act, String words) async {
    if (act.id == 'comment') {
      await ask.map('POST', '/v1/comments', body: {
        'parent': {'page_id': item.link.id},
        'rich_text': [{'text': {'content': words.length > 2000 ? words.substring(0, 2000) : words}}],
      });
      return;
    }
    // Added to whoever has it: nobody is taken off by a press here. Read again first, as it may be an old card.
    final name = act.id.substring('assign/'.length);
    final page = await ask.map('GET', '/v1/pages/${item.link.id}');
    final had = [for (final p in workList(workMap(workMap(page['properties'])[name])['people']).map(workMap)) if (p['id'] is String) p['id'] as String];
    await ask.map('PATCH', '/v1/pages/${item.link.id}', body: {
      'properties': {name: {'people': [for (final id in {...had, account.whoId}) {'id': id}]}},
    });
  }
}
