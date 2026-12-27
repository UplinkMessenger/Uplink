// Requests recorded by hand from the six readers at 8ddf90d43. The same
// link examples, statuses and results are in work_v1, work_reads_v1,
// work_device_v1 and work_test. All answers below come from this file.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/work/work.dart';
import 'package:ghost_messaging/work/work_item.dart';
import 'package:ghost_messaging/work/work_link.dart';
import 'package:ghost_messaging/work/work_net.dart';
import 'package:ghost_messaging/work/work_reader.dart';

typedef _Call = ({String method, Uri url, Object? body});

class _App {
  _App(this.replies);
  final List<(int, Object?)> replies;
  final calls = <_Call>[];

  Future<WorkAnswer> send(String method, Uri url, Map<String, String> headers, String? text) async {
    calls.add((method: method, url: url, body: text == null ? null : jsonDecode(text)));
    final (status, answer) = replies.removeAt(0);
    return (status: status, body: jsonEncode(answer), wait: Duration.zero);
  }

  List<String> get paths => [for (final c in calls) '${c.method} ${c.url.path}'];

  Future<WorkItem> read(String url, {Map<String, String> places = const {}}) {
    final link = WorkLink.parse(url)!;
    final account = WorkAccount(service: link.service, id: '1', name: 'Example', token: 'sample', places: places);
    final reader = workReader(link.service)!;
    return reader.read(reader.ask(send, account.token), account, link);
  }

  Future<WorkAccount> who(WorkService service) {
    final reader = workReader(service)!;
    return reader.who(reader.ask(send, 'sample'), 'sample');
  }
}

Matcher _trouble(WorkTrouble t) => throwsA(isA<WorkError>().having((e) => e.trouble, 'trouble', t));

void main() {
  const page = 'https://www.notion.so/The-map-page-0123456789abcdef0123456789abcdef';
  const id = '01234567-89ab-cdef-0123-456789abcdef';
  final source = 'd' * 32;
  const team = 'team_abcdefgh12';
  const preview = 'https://web-git-main-harbor.vercel.app/pricing';
  const places = {'first': 'team_12345678', 'harbor': team};

  test('a hidden Notion page tries the board once and takes its first source and first page of rows', () async {
    final app = _App([
      (404, null),
      (200, {'data_sources': [{'id': source}, {'id': 'e' * 32}]}),
      (200, {}),
      (200, {'results': [{}, {}, {}, {}, {}], 'has_more': true, 'next_cursor': 'later'}),
    ]);
    final board = await app.read(page);
    expect(app.paths, ['GET /v1/pages/$id', 'GET /v1/databases/$id', 'GET /v1/data_sources/$source', 'POST /v1/data_sources/$source/query']);
    expect(app.calls.last.body, {
      'page_size': 60,
      'sorts': [{'timestamp': 'last_edited_time', 'direction': 'descending'}],
    });
    expect(board.note, 'More than 5 pages');
    expect(board.columns!.single.count, 5);
    expect(board.columns!.single.rows, List.filled(4, 'Untitled'));
  });

  test('a missing board source tries a page, hiding only its optional details', () async {
    final app = _App([
      (200, {'data_sources': [{'id': 'invalid'}]}),
      (200, {'parent': {'data_source_id': source}}),
      (401, null),
      (502, null),
    ]);
    final row = await app.read('$page?v=x');
    expect(app.paths, ['GET /v1/databases/$id', 'GET /v1/pages/$id', 'GET /v1/data_sources/$source', 'GET /v1/blocks/$id/children']);
    expect(app.calls.last.url.queryParameters, {'page_size': '12'});
    expect(row.title, 'Untitled');
    expect(row.where, 'Example');
    final busy = _App([(429, null), (429, null)]);
    await expectLater(busy.read(page), _trouble(WorkTrouble.busy));
    expect(busy.paths, ['GET /v1/pages/$id', 'GET /v1/pages/$id']);
  });

  test('Vercel asks the named team before the personal account, then the remaining teams', () async {
    final app = _App([(404, null), (403, null), (200, {'name': 'web', 'readyState': 'BUILDING'})]);
    expect((await app.read(preview, places: places)).moving, isTrue);
    expect([for (final c in app.calls) c.url.queryParameters['teamId']], [team, null, 'team_12345678']);
    expect(app.calls.every((c) => c.url.queryParameters['withGitRepoInfo'] == 'true'), isTrue);
    final refused = _App([(401, null)]);
    await expectLater(refused.read(preview, places: places), _trouble(WorkTrouble.signedOut));
    expect(refused.calls, hasLength(1));
  });

  test('a team token alone is enough; a project asks for just its latest deployment', () async {
    const deployment = 'dpl_7Hk2mQpXv9TzRb4LnWc8JdYf3s';
    final app = _App([
      (403, null),
      (200, {'teams': [{'id': team, 'slug': 'harbor', 'name': 'Harbor'}]}),
      (200, {'deployments': [{'uid': deployment}, {'id': 'ignored'}]}),
      (200, {'name': 'web', 'readyState': 'READY'}),
    ]);
    final account = await app.who(WorkService.vercel);
    expect(account.id, team);
    await app.read('https://vercel.com/harbor/web', places: account.places);
    expect(app.paths, ['GET /v2/user', 'GET /v2/teams', 'GET /v7/deployments', 'GET /v13/deployments/$deployment']);
    expect(app.calls[1].url.queryParameters, {'limit': '60'});
    expect(app.calls[2].url.queryParameters, {'teamId': team, 'projectId': 'web', 'limit': '1'});
  });

  test('Figma can fall back to the thumbnail and Sentry to the first organization', () async {
    final app = _App([
      (200, {'file': {'name': 'Plan', 'thumbnail_url': 'https://s3-alpha.figma.com/thumb.png'}}),
      (404, null),
      (200, [{'slug': 'harbor'}]),
      (403, null),
    ]);
    final item = await app.read('https://www.figma.com/design/AbCdEfGhIjKlMnOp/Map?node-id=12-345');
    expect(item.pictures.single.url, 'https://s3-alpha.figma.com/thumb.png');
    expect(app.calls[1].url.queryParameters, {'ids': '12:345', 'format': 'png', 'scale': '1'});
    expect((await app.who(WorkService.sentry)).id, 'harbor');
    expect(app.paths.skip(2), ['GET /api/0/organizations/', 'GET /api/0/users/me/']);
  });

  test('Expo uses the first update and ordered unique platforms; Linear mutations require success', () async {
    final app = _App([
      (200, {'data': {'updatesByGroup': [
        {'platform': 'IOS', 'message': 'First', 'branch': {'name': 'main'}},
        {'platform': 'ANDROID', 'message': 'Second'},
        {'platform': 'IOS'},
      ]}}),
      (200, {'data': {'commentCreate': {'success': false}}}),
    ]);
    final update = await app.read('https://expo.dev/accounts/harbor/projects/mobile/updates/0a1b2c3d-0000-4000-8000-000000000001', places: places);
    expect((update.title, update.note), ('First', 'main, Android, iOS'));
    final reader = workReader(WorkService.linear)!;
    const account = WorkAccount(service: WorkService.linear, id: '1', name: 'Example', token: 'sample');
    final issue = WorkItem(link: WorkLink.parse('https://linear.app/harbor/issue/mob-412')!, title: 'Test');
    final act = WorkAct('comment', label: 'Comment', icon: update.acts.single.icon);
    await expectLater(reader.act(reader.ask(app.send, account.token), account, issue, act, 'Text'), _trouble(WorkTrouble.odd));
    expect((app.calls.last.body as Map)['variables'], {'input': {'issueId': 'MOB-412', 'body': 'Text'}});
  });
}
