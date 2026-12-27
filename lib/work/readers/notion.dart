/// Notion, read as one person: a page of a database with its status, its people and its pictures, or a database as a
/// board. The circle-wide reader is another thing (lib/notion/notion.dart): one token a whole circle reads with.
///
/// https://developers.notion.com/reference. Written for the version of its API that knows a database may hold several
/// sources, which the older one answers with an error.
library;

import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;

import '../../art/app_icon.dart';
import '../../l10n/words.dart';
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
  bool looksLikeToken(String s) => core.workToken('notion', s);

  @override
  WorkAsk ask(WorkSend send, String token) => WorkAsk(send, 'api.notion.com', {'Authorization': 'Bearer $token', 'Notion-Version': version});

  @override
  Future<WorkAccount> who(WorkAsk ask, String token) async {
    final me = await ask.map('GET', '/v1/users/me');
    return identity(token, me);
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

  Future<Map<String, Object?>> _source(WorkAsk ask, String id) =>
      core.workSource(id) ? ask.once('source/$id', () => ask.map('GET', '/v1/data_sources/$id')) : Future.value(const {});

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

  static WorkTone toneOfColour(Object? colour) => WorkTone.values.byName(core.workNotionColour(colour is String ? colour : ''));
  static WorkTone toneOfPriority(String name) => WorkTone.values.byName(core.workPriority(name));
  static bool isPriority(String field) => core.workFieldIs(field, 'priority');
  static bool saysPriority(String value) => core.workFieldIs(value, 'rank');
  static bool isStage(String field) => core.workFieldIs(field, 'stage');
  static bool isOwner(String field) => core.workFieldIs(field, 'owner');

  static WorkState _choice(core.WorkChoice c) =>
      WorkState.theirs(c.name, WorkTone.values.byName(c.tone), id: c.id, tint: c.colour.isEmpty ? null : hueOf(c.colour));

  Future<WorkItem> _page(WorkAsk ask, WorkAccount account, WorkLink link, Map<String, Object?> page) async {
    final sourceId = workWords(workMap(page['parent'])['data_source_id']);
    final asked = await Future.wait([
      _source(ask, sourceId).catchError((_) => const <String, Object?>{}),
      ask.map('GET', '/v1/blocks/${link.id}/children', query: {'page_size': '12'}).catchError((_) => const <String, Object?>{}),
    ]);
    final shown = core.workPersonalPage(row: jsonEncode(page), source: jsonEncode(asked[0]), blocks: jsonEncode(asked[1]), who: account.whoId);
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
      at: workTime(page['last_edited_time']),
      acts: [
        if (shown.assign case final id?) WorkAct(id, label: 'Assign to me', icon: Lucide.userPlus, done: 'Assigned to you'),
        const WorkAct('comment', label: 'Comment', icon: Lucide.messageSquare, does: WorkDoes.comment, done: 'Comment added'),
      ],
      needs: shown.needs,
    );
  }

  Future<WorkItem> _board(WorkAsk ask, WorkAccount account, WorkLink link, Map<String, Object?> db) async {
    final sourceId = workWords(workMap(workList(db['data_sources']).firstOrNull)['id']);
    if (!core.workSource(sourceId)) throw const WorkError(WorkTrouble.hidden);
    final source = await _source(ask, sourceId);
    final answer = await ask.map('POST', '/v1/data_sources/$sourceId/query', body: {
      'page_size': 60,
      'sorts': [{'timestamp': 'last_edited_time', 'direction': 'descending'}],
    });
    final board = core.workPersonalBoard(db: jsonEncode(db), source: jsonEncode(source), rows: jsonEncode(answer));
    WorkState label(core.WorkLane lane) {
      if (lane.choice case final c?) return _choice(c);
      return lane.name.isEmpty ? const WorkState('Not set', WorkTone.quiet) : WorkState.theirs(lane.name, WorkTone.quiet);
    }
    return WorkItem(
      link: link,
      title: board.title.isEmpty ? 'Untitled'.t : board.title,
      where: account.name,
      note: board.more ? 'More than {n} pages'.tf({'n': board.count}) : board.count == 1 ? '1 page'.t : '{n} pages'.tf({'n': board.count}),
      at: workTime(board.edited),
      columns: [
        for (final lane in board.lanes) WorkColumn(label(lane), [for (final row in lane.rows) row.isEmpty ? 'Untitled'.t : row], count: lane.count),
      ],
    );
  }

  @override
  Future<void> change(WorkAsk ask, WorkAccount account, WorkItem item, WorkField field, WorkState to) async {
    final patch = core.workNotionChange(key: field.key, id: to.id, name: to.name);
    if (patch == null) throw const WorkError(WorkTrouble.readOnly);
    await ask.map('PATCH', '/v1/pages/${item.link.id}', body: jsonDecode(patch));
  }

  @override
  Future<void> act(WorkAsk ask, WorkAccount account, WorkItem item, WorkAct act, String words) async {
    if (act.id == 'comment') {
      await ask.map('POST', '/v1/comments', body: jsonDecode(core.workNotionComment(item.link.id, words)));
      return;
    }
    // Assignment needs the latest page so that it keeps everyone already named there.
    final page = await ask.map('GET', '/v1/pages/${item.link.id}');
    final patch = core.workNotionAssign(body: jsonEncode(page), action: act.id, who: account.whoId);
    if (patch == null) throw const WorkError(WorkTrouble.readOnly);
    await ask.map('PATCH', '/v1/pages/${item.link.id}', body: jsonDecode(patch));
  }
}
