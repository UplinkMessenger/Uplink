import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/github/link.dart' show GitHubPreview;
import 'package:ghost_messaging/work/work.dart';
import 'package:ghost_messaging/work/work_github.dart';
import 'package:ghost_messaging/work/work_item.dart';
import 'package:ghost_messaging/work/work_net.dart';
import 'package:ghost_messaging/work/work_reader.dart';
import 'package:ghost_messaging/work/work_link.dart';

void main() {
  test('GitHub status labels stay translatable until the preview is drawn', () {
    final link = WorkLink.parse('https://github.com/team/repo/pull/17')!;
    WorkState? status(String state) =>
        workOfGitHub(link, GitHubPreview('Topic', '', const [], 'Public', state: state)).state;
    expect(status('Open'), const WorkState('Open', WorkTone.going));
    expect(status('Merged'), const WorkState('Merged', WorkTone.good));
    expect(status('Closed'), const WorkState('Closed', WorkTone.quiet));
    expect(status('Draft'), const WorkState('Draft', WorkTone.quiet));
    expect(status('Archived'), const WorkState('Archived', WorkTone.quiet));
    expect(status('closed'), isNull);
    expect(status(''), isNull);
  });

  test('elapsed time keeps the original whole units and minimum', () {
    expect(workSpan(Duration.zero), '1 s');
    expect(workSpan(const Duration(seconds: 59)), '59 s');
    expect(workSpan(const Duration(minutes: 1)), '1 min');
    expect(workSpan(const Duration(hours: 1)), '1 h');
    expect(workSpan(const Duration(seconds: 3661)), '1 h 1 min');
  });

  test('service turns, reusable reads, and error retries match Dart', () async {
    final events = <Object>[];
    final turns = WorkTurns(2);
    final gates = List.generate(5, (_) => Completer<void>());
    final done = [
      for (var i = 0; i < gates.length; i++)
        turns.run(() async {
          events.add(['enter', i]);
          await gates[i].future;
          events.add(['leave', i]);
        }),
    ];
    for (final i in [1, 0, 3, 2, 4]) {
      gates[i].complete();
      await done[i];
      await Future<void>.delayed(Duration.zero);
    }
    final ask = WorkAsk((_, _, _, _) => throw UnimplementedError(), 'example.com', const {});
    var reads = 0;
    Future<Map<String, Object?>> read() async => {'n': ++reads};
    for (final key in ['a', 'a', 'b', for (var i=0;i<39;i++) 'k$i', 'a', 'k10']) {
      await ask.once(key, read);
    }
    events.add(['reads', reads]);
    for (var i = 0; i < 2; i++) {
      try {
        await ask.once('broken', () async {
          events.add('fail');
          throw const WorkError(WorkTrouble.offline);
        });
      } on WorkError catch (e) {
        events.add(e.trouble.name);
      }
    }
    await ask.once('broken', read);
    await ask.at('other.example.com').once('broken', read);
    events.add(['recovered', reads]);
    Future<void> card(String url, Map<String, Object?> answer) async {
      final link = WorkLink.parse(url)!;
      final reader = workReader(link.service)!;
      final account = WorkAccount(service: link.service, id: '1', name: 'Example', token: 'sample', places: const {'harbor': 'sentry.io'});
      final client = reader.ask((_, _, _, _) async => (status: 200, body: jsonEncode(answer), wait: null), 'sample');
      final item = await reader.read(client, account, link);
      events.add([link.service.name, item.title, item.where, item.note, item.words, item.owner?.name, item.facts, item.needs, item.moving]);
    }
    for (final status in ['FINISHED', 'ERRORED', 'IN_QUEUE']) {
      await card('https://expo.dev/accounts/harbor/projects/mobile/builds/0a1b2c3d-0000-4000-8000-000000000001', {
        'data': {'builds': {'byId': {
          'status': status, 'platform': 'IOS', 'appVersion': '2', 'buildProfile': 'preview',
          'gitCommitMessage': 'Small fix', 'error': {'message': 'Oops'}, 'queuePosition': 7,
          'app': {'name': 'Harbor'}, 'initiatingActor': {'displayName': 'Lee'},
        }}},
      });
    }
    await card('https://harbor.sentry.io/issues/4509/', {
      'count': '22', 'userCount': 2, 'firstRelease': {'version': 'v2'}, 'assignedTo': {'id':'2','name':'R'},
      'project': {'name':'Sample'}, 'title':'Oops', 'status': 'unresolved',
    });
    await card('https://www.figma.com/design/AbCdEfGhIjKlMnOp/Map', {
      'file': {'name':'Plan', 'folder_name':'Test', 'last_touched_by':{'handle':'Fran'}},
    });
    for (final reader in workReaders) {
      final client = reader.ask((_, _, _, _) => throw UnimplementedError(), 'sample');
      events.add([reader.service.name, client.host, client.headers]);
    }
    final file = File('native/core/vectors/work_device_v1.json');
    expect(events, jsonDecode(file.readAsStringSync()));
  });
}
