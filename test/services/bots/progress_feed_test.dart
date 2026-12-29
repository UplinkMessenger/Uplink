import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/progress/old_school.dart';

import '../../../services/bots/progress_feed.dart';
import '../../../services/bots/server.dart';
import '../../plugins/progress/fixtures.dart' show sample;

void main() {
  late Directory dir;
  late File file;
  late DateTime now;
  late int level, reads;
  late OldSchoolHiscores provider;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('uplink-feed-');
    file = File('${dir.path}/progress.json');
    now = DateTime.utc(2026);
    reads = 0;
    level = 91;
    provider = OldSchoolHiscores(
      fetch: (_) async {
        reads++;
        return sample(level);
      },
    );
  });
  tearDown(() => dir.deleteSync(recursive: true));
  Future<ProgressFeed> open([List<String> names = const ['Oak Leaf']]) =>
      ProgressFeed.open(state: file, provider: provider, players: names, clock: () => now);

  test('the worker needs no Uplink session, preserves pending cards and only accepts ordered acknowledgement', () async {
    final first = await open();
    expect(jsonDecode(first.events)['events'], isEmpty);
    level++;
    now = now.add(const Duration(minutes: 5));
    await first.poll();
    final pending = first.events;
    expect(jsonDecode(pending)['events'].single['card']['ti'], 'Oak Leaf reached 92 Fishing');
    first.close();
    final second = await open();
    expect(second.events, pending);
    now = now.add(const Duration(minutes: 5));
    await second.poll();
    expect(second.events, pending);
    level++;
    now = now.add(const Duration(minutes: 5));
    await second.poll();
    expect(second.acknowledge(2), isFalse);
    expect(second.acknowledge(1), isTrue);
    expect(second.acknowledge(1), isFalse);
    second.close();
    final third = await open();
    expect(jsonDecode(third.events)['events'].single['id'], 2);
    expect(third.acknowledge(2), isTrue);
    third.close();
    expect(jsonDecode((await open()).events)['events'], isEmpty);
  });

  test('invalid rosters never fetch, existing state cannot be reused for a different job', () async {
    for (final roster in <List<String>>[
      [],
      ['Demo, A'],
      ['https://url'],
      ['A', 'a'],
      ['A', 'B', 'C', 'D', 'E', 'F'],
    ]) {
      await expectLater(open(roster), throwsFormatException);
    }
    expect(reads, 0);
    (await open()).close();
    await expectLater(open(['Other']), throwsStateError);
    expect(reads, 1);
  });

  test('stopping an in-flight check drops its event, a storage error stops future work', () async {
    final response = Completer<Map<String, dynamic>>();
    provider = OldSchoolHiscores(fetch: (_) async => ++reads == 1 ? sample(91) : response.future);
    final feed = await open();
    now = now.add(const Duration(minutes: 5));
    final poll = feed.poll();
    feed.close();
    response.complete(sample(92));
    await poll;
    expect(jsonDecode(feed.events)['events'], isEmpty);
    final next = await open();
    Directory('${file.path}.tmp').createSync();
    await next.poll();
    expect(next.failed, isTrue);
    expect(jsonDecode(next.events)['events'], isEmpty);
    Directory('${file.path}.tmp').deleteSync();
    final restored = await open();
    await restored.poll();
    expect(jsonDecode(restored.events)['events'].single['id'], 1);
  });

  test('a full queue pauses polling until the oldest event is acknowledged', () async {
    level = 1;
    final feed = await open();
    Future<void> gain() async {
      level++;
      now = now.add(const Duration(minutes: 5));
      await feed.poll();
    }

    for (var i = 0; i < ProgressFeed.capacity; i++) {
      await gain();
    }
    final full = feed.events;
    expect(jsonDecode(full)['events'], hasLength(ProgressFeed.capacity));
    await gain();
    expect(feed.events, full);
    expect(reads, ProgressFeed.capacity + 1);
    expect(feed.acknowledge(1), isTrue);
    await feed.poll();
    final events = jsonDecode(feed.events)['events'] as List;
    expect(events.last['id'], ProgressFeed.capacity + 1);
    expect(events.first['id'], 2);
    feed.close();
  });

  test('loopback feed rejects unauthenticated reads and writes, calls and arbitrary URLs', () async {
    final feed = await open();
    level++;
    now = now.add(const Duration(minutes: 5));
    await feed.poll();
    final token = 'T' * 43;
    await expectLater(serveFeed(feed, ''), throwsFormatException);
    final server = await serveFeed(feed, token);
    expect(server.address.isLoopback, isTrue);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() async {
      client.close(force: true);
      await server.close(force: true);
      feed.close();
    });
    Future<int> request(String method, String path, [String? auth]) async {
      final request = await client.openUrl(method, Uri.http('127.0.0.1:${server.port}', path));
      if (auth != null) request.headers.set('Authorization', 'Bearer $auth');
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode == 200) {
        expect(body, feed.events);
        expect(body, isNot(contains('checkpoint')));
      } else {
        expect(body, isEmpty);
      }
      return response.statusCode;
    }

    expect(await request('GET', '/v1/events'), 401);
    expect(await request('DELETE', '/v1/events/1', 'invalid'), 401);
    expect(await request('POST', '/v1/jobs', token), 404);
    expect(await request('GET', '/v1/events', token), 200);
    expect(await request('DELETE', '/v1/events/2', token), 409);
    expect(await request('DELETE', '/v1/events/1', token), 204);
    expect(jsonDecode(feed.events)['events'], isEmpty);
    expect(reads, 2);
  });
}
