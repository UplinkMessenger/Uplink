import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/live/providers/youtube.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ghost_messaging/google_authorization');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const provider = YouTubeLiveProvider();
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('Android uses Play services and renews a refused access token without prompting', () async {
    final f = Fixture();
    final requests = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      requests.add(call);
      return requests.length == 1 ? 'previous' : 'renewed';
    });
    final client = MockClient((req) async {
      expect(req.method, 'GET');
      expect(req.url.host, 'youtube.googleapis.com');
      expect(req.headers['X-Goog-Api-Key'], isNull);
      if (req.headers['Authorization'] == 'Bearer previous') return http.Response('{}', 401);
      expect(req.headers['Authorization'], 'Bearer renewed');
      return f.service(req);
    });
    final job = f.runtime(provider, android: true, desktop: false, client: client, open: (_) => fail('No browser on Android'));
    await job.restore();
    expect(job.configuredClient, isNot(job.auth!.clientId));
    await job.connect({'videoId': video});
    await pumpEventQueue();
    expect(job.error, isNull);
    expect(job.view?.rows, hasLength(3));
    expect(requests.map((c) => c.method), ['authorize', 'authorize']);
    expect(requests.map((c) => c.arguments), [
      {'scope': 'https://www.googleapis.com/auth/youtube.readonly', 'interactive': true},
      {'scope': 'https://www.googleapis.com/auth/youtube.readonly', 'interactive': false, 'invalidToken': 'previous'},
    ]);
    expect(jsonDecode(f.saved!)['client'], job.configuredClient);
    expect(f.saved, isNot(contains('previous')));
    job.dispose();
    final restored = f.runtime(provider, android: true, desktop: false);
    addTearDown(restored.dispose);
    await restored.restore();
    await pumpEventQueue();
    expect(restored.view?.rows, hasLength(3));
    expect(requests, hasLength(2));
    await restored.disconnect();
    expect(f.saved, isEmpty);
  });

  test('a missing Google service leaves API key mode available without contacting Google sign-in again', () async {
    final f = Fixture();
    final job = f.runtime(provider, android: true, desktop: false);
    addTearDown(job.dispose);
    await job.restore();
    await job.connect({'videoId': video});
    expect(job.connected, isFalse);
    expect(job.error, isNotNull);
    expect(f.calls, 0);
    await job.connect({'videoId': video, 'apiKey': 'test-key'});
    await pumpEventQueue();
    expect(job.error, isNull);
    expect(job.view?.rows, hasLength(3));
  });

  test('resuming and cancelling an Android account picker cannot start a poll or grant Space access', () async {
    final f = Fixture();
    final result = Completer<String>();
    messenger.setMockMethodCallHandler(channel, (_) => result.future);
    final job = f.runtime(provider, android: true, desktop: false);
    addTearDown(job.dispose);
    await job.restore();
    final connect = job.connect({'videoId': video}, target: destination);
    await pumpEventQueue();
    job.visibility(false);
    job.visibility(true);
    expect(job.working, isFalse);
    await job.disconnect();
    result.complete('late');
    await connect;
    expect(f.calls, 0);
    expect(job.connected, isFalse);
    expect(job.grant, isNull);
    expect(f.saved, isEmpty);
  });
}
