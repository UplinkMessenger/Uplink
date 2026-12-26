// The person's accounts in the work apps and what is read with them (lib/work): several of one app, which is asked first,
// what is kept, what a refusal does, and each app's own answers.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/work/work.dart';
import 'package:ghost_messaging/work/work_item.dart';
import 'package:ghost_messaging/work/work_link.dart';
import 'package:ghost_messaging/work/work_net.dart';

typedef _Ask = ({String method, String url, String token, Map<String, Object?> body});

/// The apps, answered here: [answer] gives a status and a body for each request.
class _Apps {
  _Apps(this.answer);
  final (int, Object?) Function(_Ask) answer;
  final asked = <_Ask>[];
  String? vault;

  late final work = Work(read: () async => vault, write: (v) async => vault = v, send: (method, url, headers, body) async {
    final ask = (
      method: method, url: '${url.host}${url.path}', token: (headers['Authorization'] ?? headers['X-Figma-Token'] ?? '').replaceFirst('Bearer ', ''),
      body: body == null ? const <String, Object?>{} : (jsonDecode(body) as Map).cast<String, Object?>(),
    );
    asked.add(ask);
    final (status, said) = answer(ask);
    return (status: status, body: said == null ? '' : jsonEncode(said), wait: Duration.zero);
  });

  Future<void> add(WorkService s, String token) => work.connect(s, token, current: () => true);
}

final _notionA = 'ntn_${'a' * 43}', _notionB = 'ntn_${'b' * 43}';
const _id = '01234567-89ab-cdef-0123-456789abcdef';
final _page = WorkLink.parse('https://www.notion.so/The-map-page-0123456789abcdef0123456789abcdef')!;

Map<String, Object?> _me(String space, String who) => {
      'id': 'bot-$space', 'name': 'Uplink', 'bot': {'workspace_id': 'w-$space', 'workspace_name': space, 'owner': {'type': 'user', 'user': {'id': 'u-$who', 'name': who}}},
    };

List<Object?> _words(String s) => [{'plain_text': s}];

Map<String, Object?> _row({String status = 'In progress', List<Object?> people = const []}) => {
      'url': _page.url, 'last_edited_time': '2026-12-25T17:10:00.000Z', 'parent': {'type': 'data_source_id', 'data_source_id': 'd' * 32},
      'properties': {
        'Name': {'type': 'title', 'title': _words('The map page')},
        'Priority': {'type': 'select', 'select': {'id': 'p1', 'name': 'High', 'color': 'blue'}},
        'Assignee': {'type': 'people', 'people': people},
        'Status': {'type': 'status', 'status': {'id': 's2', 'name': status, 'color': 'pink'}},
        'Due': {'type': 'date', 'date': {'start': '2027-01-09'}},
      },
    };

final _source = {
  'title': _words('User Feedback'),
  'properties': {
    'Priority': {'type': 'select', 'select': {'options': [{'id': 'p0', 'name': 'Urgent', 'color': 'gray'}, {'id': 'p1', 'name': 'High', 'color': 'blue'}]}},
    'Status': {
      'type': 'status',
      'status': {
        'options': [{'id': 's1', 'name': 'Not started', 'color': 'default'}, {'id': 's2', 'name': 'In progress', 'color': 'pink'}, {'id': 's3', 'name': 'Shipped', 'color': 'pink'}],
        'groups': [{'name': 'To-do', 'option_ids': ['s1']}, {'name': 'In progress', 'option_ids': ['s2']}, {'name': 'Complete', 'option_ids': ['s3']}],
      },
    },
  },
};

(int, Object?) _notion(_Ask a, {Set<String> opens = const {}}) => switch (a) {
      (url: 'api.notion.com/v1/users/me', method: _, token: _, body: _) => a.token == _notionA ? (200, _me('Harbor', 'matt')) : a.token == _notionB ? (200, _me('Uplink', 'matt')) : (401, null),
      _ when opens.isNotEmpty && !opens.contains(a.token) => (404, {'code': 'object_not_found'}),
      (url: 'api.notion.com/v1/pages/$_id', method: _, token: _, body: _) => (200, _row()),
      _ when a.url.contains('/data_sources/') => (200, _source),
      _ when a.url.endsWith('/children') => (200, {'results': [{'type': 'paragraph', 'paragraph': {'rich_text': _words('It is too tight on a phone.')}}]}),
      _ => (404, {'code': 'object_not_found'}),
    };

Matcher _trouble(WorkTrouble t) => throwsA(isA<WorkError>().having((e) => e.trouble, 'trouble', t));

void main() {
  test('several accounts of one app stay apart, are kept in the vault, and a new token of one takes its place', () async {
    final h = _Apps(_notion);
    await h.add(WorkService.notion, _notionA);
    await h.add(WorkService.notion, _notionB);
    expect([for (final a in h.work.of(WorkService.notion)) a.name], ['Harbor', 'Uplink']);
    await h.add(WorkService.notion, _notionA);
    expect([for (final a in h.work.of(WorkService.notion)) a.name], ['Harbor', 'Uplink']);

    final again = Work(read: () async => h.vault, write: (_) async {});
    await again.load();
    expect([for (final a in again.accounts) (a.name, a.token)], [('Harbor', _notionA), ('Uplink', _notionB)]);

    await h.work.disconnect(h.work.accounts.first);
    expect(h.vault, isNot(contains(_notionA)));
    await h.work.disconnect(h.work.accounts.first);
    expect(h.vault, '');
  });

  test('a token the app does not take is not kept, and one that is no token of its is not sent', () async {
    final h = _Apps(_notion);
    await expectLater(h.add(WorkService.notion, 'ntn_${'x' * 43}'), _trouble(WorkTrouble.signedOut));
    expect(h.vault, isNull);
    final asked = h.asked.length;
    await expectLater(h.add(WorkService.notion, 'my password'), _trouble(WorkTrouble.signedOut));
    expect(h.asked.length, asked);
  });

  test('a page is opened by whichever account can, asked first the next time, and says whose it was', () async {
    final h = _Apps((a) => _notion(a, opens: {_notionB}));
    await h.add(WorkService.notion, _notionA);
    await h.add(WorkService.notion, _notionB);
    final item = await h.work.item(_page);
    expect((item.title, item.accountName, item.where), ('The map page', 'Uplink', 'User Feedback'));
    expect(item.state!.tone, WorkTone.going, reason: 'by the group the status stands in, not by its pink');
    expect(item.needs, isTrue);
    expect(item.words, 'It is too tight on a phone.');
    final status = item.fields.first;
    expect([for (final c in status.choices) (c.name, c.tone)], [('Not started', WorkTone.quiet), ('In progress', WorkTone.going), ('Shipped', WorkTone.good)]);
    final before = h.asked.length;
    await h.work.item(_page);
    expect(h.asked.length, before, reason: 'kept for three minutes');
    await h.work.disconnect(h.work.accounts.last);
    expect(h.work.shown(_page), isNull, reason: 'nothing of an account that is gone is shown');
    await expectLater(h.work.item(_page), _trouble(WorkTrouble.hidden));
  });

  test('a change goes to Notion as the account that opened the page, and the page is read again', () async {
    final h = _Apps((a) => a.method == 'PATCH' ? (200, const {}) : _notion(a));
    await h.add(WorkService.notion, _notionA);
    final item = await h.work.item(_page), status = item.fields.first;
    var told = 0;
    h.work.addListener(() => told++);
    await h.work.change(item, status, status.choices.last);
    final sent = h.asked.firstWhere((a) => a.method == 'PATCH');
    expect((sent.url, sent.token), ('api.notion.com/v1/pages/$_id', _notionA));
    expect(sent.body, {'properties': {'Status': {'status': {'id': 's3'}}}});
    await pumpEventQueue();
    expect(h.asked.last.method, 'GET');
    expect(told, greaterThan(0));
  });

  test('assigning keeps whoever has it already', () async {
    final h = _Apps((a) => a.method == 'PATCH' ? (200, const {}) : a.url.endsWith('/pages/$_id') ? (200, _row(people: [{'id': 'u-jo', 'name': 'Jo Park'}])) : _notion(a));
    await h.add(WorkService.notion, _notionA);
    final item = await h.work.item(_page);
    expect(item.owner!.name, 'Jo Park');
    await h.work.act(item, item.acts.firstWhere((a) => a.label == 'Assign to me'));
    expect(h.asked.firstWhere((a) => a.method == 'PATCH').body, {'properties': {'Assignee': {'people': [{'id': 'u-jo'}, {'id': 'u-matt'}]}}});
  });

  test('an account the app has signed out is asked no more, and says so', () async {
    var out = false;
    final h = _Apps((a) => out ? (401, null) : _notion(a));
    await h.add(WorkService.notion, _notionA);
    out = true;
    await expectLater(h.work.item(_page), _trouble(WorkTrouble.signedOut));
    expect(h.work.expired(h.work.accounts.single), isTrue);
    final asked = h.asked.length;
    await expectLater(h.work.item(_page, fresh: true), _trouble(WorkTrouble.signedOut));
    expect(h.asked.length, asked);
    out = false;
    await h.add(WorkService.notion, _notionA);
    expect((await h.work.item(_page)).title, 'The map page');
  });

  test('busy is waited for once, and then said', () async {
    var tries = 0, free = 1;
    final h = _Apps((a) => a.url.endsWith('/pages/$_id') && tries++ < free ? (429, null) : _notion(a));
    await h.add(WorkService.notion, _notionA);
    expect((await h.work.item(_page)).title, 'The map page');
    tries = 0;
    free = 9;
    await expectLater(h.work.item(_page, fresh: true), _trouble(WorkTrouble.busy));
    expect(tries, 2);
  });

  test('signing out of Uplink leaves nothing in memory', () async {
    Work.sendOverride = (method, url, headers, body) async => throw StateError('nobody is asked');
    addTearDown(() => Work.sendOverride = null);
    final one = Work.forUser('0xA');
    expect(identical(Work.forUser('0xa'), one), isTrue);
    await Work.leave('0xa');
    expect(one.active, isFalse);
    expect(identical(Work.forUser('0xa'), one), isFalse);
    await Work.leave('0xa');
  });

  test('Sentry: an issue in its own region, its last day, and Resolve', () async {
    final token = 'sntryu_${'c' * 64}';
    final h = _Apps((a) => switch (a.url) {
          'sentry.io/api/0/organizations/' => (200, [
              {'slug': 'harbor', 'name': 'Harbor', 'links': {'regionUrl': 'https://de.sentry.io'}},
              {'slug': 'odd', 'name': 'Odd', 'links': {'regionUrl': 'https://sentry.io.evil.example'}},
            ]),
          'sentry.io/api/0/users/me/' => (200, {'id': '77', 'name': 'Matt'}),
          'de.sentry.io/api/0/organizations/harbor/issues/4509/' => a.method == 'PUT' ? (200, const {}) : (200, {
              'id': '4509', 'title': 'TypeError: route is undefined', 'culprit': 'submit(RoutePlanner)', 'permalink': 'https://harbor.sentry.io/issues/4509/', 'project': {'name': 'mobile'},
              'count': '312', 'userCount': 47, 'level': 'error', 'status': 'unresolved', 'substatus': 'new', 'assignedTo': null, 'lastSeen': '2026-12-25T17:26:00Z',
              'stats': {'24h': [for (var i = 0; i < 24; i++) [i, i]]},
            }),
          _ => (404, null),
        });
    await h.add(WorkService.sentry, token);
    final item = await h.work.item(WorkLink.parse('https://harbor.sentry.io/issues/4509/')!);
    expect((item.title, item.note, item.state!.name, item.needs, item.bars.length), ('TypeError: route is undefined', '312 events, 47 people', 'New', true, 24));
    await h.work.act(item, item.acts.first);
    expect(h.asked.firstWhere((a) => a.method == 'PUT').body, {'status': 'resolved'});
    // Another organization's issue is asked of nobody, and the token goes to no host but Sentry's.
    await expectLater(h.work.item(WorkLink.parse('https://other.sentry.io/issues/1/')!), _trouble(WorkTrouble.hidden));
    await expectLater(h.work.item(WorkLink.parse('https://odd.sentry.io/issues/1/')!), _trouble(WorkTrouble.hidden));
    expect(h.asked.map((a) => a.url.split('/').first).toSet(), {'sentry.io', 'de.sentry.io'});
  });

  test('Vercel: a deployment by its address in the team it is of, and Deploy again asks first in production', () async {
    var state = 'ERROR';
    final h = _Apps((a) => switch (a.url) {
          'api.vercel.com/v2/user' => (200, {'user': {'id': 'u1', 'username': 'matt', 'name': 'Matt'}}),
          'api.vercel.com/v2/teams' => (200, {'teams': [{'id': 'team_abcdefgh12', 'slug': 'harbor', 'name': 'Harbor'}]}),
          'api.vercel.com/v13/deployments/dpl_7Hk2mQpXv9TzRb4LnWc8JdYf3s' => (200, {
              'id': 'dpl_7Hk2mQpXv9TzRb4LnWc8JdYf3s', 'name': 'web', 'url': 'web-abc.vercel.app', 'readyState': state, 'target': 'production', 'gitSource': {'ref': 'main'},
              'creator': {'username': 'matt'}, 'buildingAt': 1000000, 'ready': 1052000, 'meta': {'githubCommitMessage': 'Tighten the planner'}, 'errorMessage': state == 'ERROR' ? 'Command "next build" exited with 1' : null,
            }),
          'api.vercel.com/v13/deployments' => (200, const {}),
          _ => (404, null),
        });
    await h.add(WorkService.vercel, 'v' * 24);
    final link = WorkLink.parse('https://vercel.com/harbor/web/7Hk2mQpXv9TzRb4LnWc8JdYf3s')!;
    final failed = await h.work.item(link);
    expect((failed.title, failed.state!.name, failed.needs, failed.words), ('web', 'Failed', true, 'Command "next build" exited with 1'));
    final again = failed.acts.firstWhere((a) => a.label == 'Deploy again');
    expect(again.ask, contains('production'));
    await h.work.act(failed, again);
    expect(h.asked.firstWhere((a) => a.method == 'POST').body, {'name': 'web', 'deploymentId': 'dpl_7Hk2mQpXv9TzRb4LnWc8JdYf3s', 'target': 'production'});
    state = 'READY';
    final ready = await h.work.item(link, fresh: true);
    expect((ready.state!.name, ready.note, ready.acts.first.url), ('Ready', 'main, built in 52 s', 'https://web-abc.vercel.app'));
  });

  test('Expo: a build to install has its code to scan, and one still going is asked after', () async {
    var status = 'FINISHED';
    final h = _Apps((a) => (200, {
          'data': '${a.body['query']}'.contains('meActor')
              ? {'meActor': {'id': 'e1', 'displayName': 'matt', 'accounts': [{'id': '1', 'name': 'matt'}, {'id': '2', 'name': 'harbor'}]}}
              : {'builds': {'byId': {'id': 'x', 'status': status, 'platform': 'IOS', 'appVersion': '2.4.0', 'appBuildVersion': '118', 'buildProfile': 'preview', 'distribution': 'INTERNAL', 'createdAt': '2026-12-25T17:00:00Z', 'artifacts': {'applicationArchiveUrl': 'https://expo.dev/artifacts/x.ipa'}, 'app': {'name': 'Harbor'}}}},
        }));
    await h.add(WorkService.expo, 'e' * 40);
    expect(h.work.accounts.single.name, 'harbor');
    const url = 'https://expo.dev/accounts/harbor/projects/mobile/builds/0a1b2c3d-0000-4000-8000-000000000001';
    final done = await h.work.item(WorkLink.parse(url)!);
    expect((done.title, done.state!.name, done.scan, done.moving), ('iOS build 2.4.0 (118)', 'Finished', url, false));
    status = 'IN_PROGRESS';
    final going = await h.work.item(WorkLink.parse(url)!, fresh: true);
    expect((going.state!.name, going.scan, going.moving), ('Building', '', true));
  });

  test('Linear: an issue, its team\'s own states in order, and a change by the state\'s id', () async {
    final h = _Apps((a) {
      final q = '${a.body['query']}';
      return (200, {
        'data': q.contains('viewer')
            ? {'viewer': {'id': 'l1', 'name': 'Matt'}, 'organization': {'id': 'o1', 'name': 'Harbor', 'urlKey': 'harbor'}}
            : q.startsWith('mutation')
            ? {'issueUpdate': {'success': true}}
            : {'issue': {
                'id': 'i1', 'identifier': 'MOB-412', 'title': 'The switch closes the wrong side', 'priority': 1, 'updatedAt': '2026-12-25T16:00:00Z', 'url': 'https://linear.app/harbor/issue/MOB-412/the-switch',
                'state': {'id': 's2', 'name': 'Doing', 'type': 'started'}, 'assignee': null,
                'team': {'name': 'Mobile', 'states': {'nodes': [{'id': 's3', 'name': 'Done', 'type': 'completed', 'position': 1}, {'id': 's2', 'name': 'Doing', 'type': 'started', 'position': 2}, {'id': 's1', 'name': 'Todo', 'type': 'unstarted', 'position': 3}]}},
              }},
      });
    });
    await h.add(WorkService.linear, 'lin_api_${'k' * 40}');
    final item = await h.work.item(WorkLink.parse('https://linear.app/harbor/issue/MOB-412')!);
    expect((item.title, item.note, item.needs), ('The switch closes the wrong side', 'MOB-412, urgent', true));
    expect([for (final c in item.fields.first.choices) c.name], ['Todo', 'Doing', 'Done']);
    await h.work.change(item, item.fields.first, item.fields.first.choices.last);
    expect(h.asked.firstWhere((a) => '${a.body['query']}'.startsWith('mutation')).body['variables'], {'id': 'MOB-412', 'input': {'stateId': 's3'}});
  });

  test('Figma: a frame by its picture, and a wrong token told as one', () async {
    final h = _Apps((a) => a.token.contains('x')
        ? (403, {'err': 'Invalid token'})
        : switch (a.url) {
            'api.figma.com/v1/me' => (200, {'id': 'f1', 'handle': 'Matt'}),
            'api.figma.com/v1/files/AbCdEfGhIjKlMnOp/meta' => (200, {'file': {'name': 'Map page', 'folder_name': 'Mobile', 'last_touched_at': '2026-12-25T10:00:00Z', 'last_touched_by': {'handle': 'Ana'}, 'thumbnail_url': 'https://s3-alpha.figma.com/thumb.png'}}),
            'api.figma.com/v1/images/AbCdEfGhIjKlMnOp' => (200, {'images': {'12:345': 'https://figma-alpha-api.s3.us-west-2.amazonaws.com/images/a'}}),
            _ => (404, null),
          });
    await expectLater(h.add(WorkService.figma, 'figd_${'x' * 40}'), _trouble(WorkTrouble.signedOut));
    await h.add(WorkService.figma, 'figd_${'f' * 40}');
    final item = await h.work.item(WorkLink.parse('https://www.figma.com/design/AbCdEfGhIjKlMnOp/Map?node-id=12-345')!);
    expect((item.title, item.where, item.pictures.single.own), ('Map page', 'Mobile', true));
    expect(item.pictures.single.url, contains('amazonaws'));
  });
}
