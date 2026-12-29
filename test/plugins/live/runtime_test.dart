import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/live/network.dart';
import 'package:ghost_messaging/plugins/live/provider.dart';
import 'package:ghost_messaging/plugins/live/providers/twitch.dart';
import 'package:ghost_messaging/plugins/live/providers/youtube.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'fixtures.dart';

const oauth = LiveOAuth(
  loginUrl: 'https://id.twitch.tv/oauth2/authorize',
  tokenUrl: 'https://id.twitch.tv/oauth2/token',
  clientId: 'unit-client',
  scope: '',
  loopback: 'localhost',
);

void main() {
  test('PKCE rejects stale callbacks, reserves an announcement once, restores and revokes', () async {
    final f = Fixture();
    late String challenge;
    final transport = MockClient((req) async {
      if (req.method == 'POST') {
        expect(req.bodyFields, isNot(contains('client_secret')));
        final verifier = req.bodyFields['code_verifier']!;
        expect(base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', ''), challenge);
      }
      return f.service(req);
    });
    final job = f.runtime(
      const TwitchProvider(),
      oauth: oauth,
      client: transport,
      open: (url) async {
        final params = Uri.parse(url).queryParameters;
        challenge = params['code_challenge']!;
        final redirect = Uri.parse(params['redirect_uri']!);
        expect(redirect.host, 'localhost');
        expect(params['code_challenge_method'], 'S256');
        for (final state in ['wrong', params['state']!]) {
          final reply = await http.get(redirect.replace(queryParameters: {'state': state, 'code': 'test-code'}));
          expect(reply.statusCode, state == 'wrong' ? 400 : 200);
          expect(reply.body, isNot(contains('test-code')));
        }
        return true;
      },
    );
    await job.restore();
    await job.connect({'channel': 'studio', 'invite': invite}, target: destination);
    await pumpEventQueue();
    expect(job.error, isNull);
    expect(job.view?.status, contains('Announcement sent'));
    expect(f.space.messages.single, contains(invite));
    job.dispose();
    final again = f.runtime(const TwitchProvider(), oauth: oauth);
    addTearDown(again.dispose);
    await again.restore();
    await pumpEventQueue();
    expect(again.error, isNull);
    expect(again.view?.status, contains('Already announced'));
    expect(f.space.messages, hasLength(1));
    f.space.allowedNow = false;
    again.recheck();
    await pumpEventQueue();
    expect(again.connected, isFalse);
    expect(f.space.revoked, 1);
    expect(f.saved, isNot(contains('fake')));
    expect(f.saved, isNot(contains(invite)));
  });
  test('a stale session cannot complete a grant or write after cancel', () async {
    final f = Fixture();
    final started = Completer<void>(), completion = Completer<bool>();
    final job = f.runtime(
      const TwitchProvider(),
      oauth: oauth,
      open: (_) async {
        started.complete();
        return completion.future;
      },
    );
    addTearDown(job.dispose);
    await job.restore();
    final connect = job.connect({'channel': 'studio', 'invite': invite}, target: destination);
    await started.future;
    await job.disconnect();
    completion.complete(true);
    await connect;
    expect(f.calls, 0);
    expect(f.saved, isEmpty);
    expect(job.error, isNull);
    expect(job.grant, isNull);
  });
  test('YouTube desktop requests read-only consent and loads the queue without a personal API key', () async {
    final f = Fixture();
    late Uri login;
    final job = f.runtime(
      const YouTubeLiveProvider(),
      open: (url) async {
        login = Uri.parse(url);
        final params = login.queryParameters;
        final callback = Uri.parse(params['redirect_uri']!);
        expect(callback.host, '127.0.0.1');
        expect(callback.port, greaterThan(0));
        final reply = await http.get(callback.replace(queryParameters: {'state': params['state']!, 'code': 'test-code'}));
        return reply.statusCode == 200;
      },
      client: MockClient((request) async {
        if (request.method == 'POST') {
          expect(request.url.toString(), 'https://oauth2.googleapis.com/token');
          expect(request.bodyFields['client_id'], login.queryParameters['client_id']);
          expect(request.bodyFields['redirect_uri'], login.queryParameters['redirect_uri']);
          expect(request.bodyFields, isNot(contains('client_secret')));
          return http.Response('{"access_token":"test-access","refresh_token":"test-refresh","expires_in":3600}', 200);
        }
        expect(request.url.host, 'youtube.googleapis.com');
        expect(request.headers['Authorization'], 'Bearer test-access');
        expect(request.headers['X-Goog-Api-Key'], isNull);
        return f.service(request);
      }),
    );
    addTearDown(job.dispose);
    await job.restore();
    await job.connect({'videoId': video});
    await pumpEventQueue();
    expect(job.error, isNull);
    expect(login.origin, 'https://accounts.google.com');
    expect(login.queryParameters['client_id'], job.auth!.clientId);
    expect(job.auth!.clientId, endsWith('.apps.googleusercontent.com'));
    expect(login.queryParameters['scope'], 'https://www.googleapis.com/auth/youtube.readonly');
    expect(login.queryParameters['code_challenge_method'], 'S256');
    expect(job.view?.rows, hasLength(3));
  });
  test('moderator commands and local actions share a queue. Mobile sleeps and clears saved settings', () async {
    final f = Fixture();
    final job = f.runtime(const YouTubeLiveProvider(), desktop: false);
    addTearDown(job.dispose);
    await job.restore();
    job.visibility(false);
    expect(job.canSignIn, isFalse);
    await job.connect({'videoId': video});
    expect(job.error, contains('API key'));
    await job.connect({'videoId': video, 'apiKey': 'sample-key'}, target: destination, moderators: {'mod'});
    expect(job.grant?.moderators, {'device', 'mod'});
    expect(f.calls, 0);
    f.space.todo.add((text: '!yt pick 2', id: 'one', thread: null));
    job.visibility(true);
    await pumpEventQueue();
    expect(f.space.messages.single, contains('lighting setup'));
    expect(job.view!.rows.first.detail, 'Picked #2');
    await job.act('done 2');
    expect(job.view!.rows, hasLength(2));
    expect(f.calls, 2);
    await job.disconnect();
    expect(f.saved, isEmpty);
    expect(f.space.revoked, 1);
    expect(job.view, isNull);
  });
  test('a tap during moderator delivery waits for the refresh and acts on the same question', () async {
    final f = Fixture();
    final job = f.runtime(const YouTubeLiveProvider(), desktop: false);
    addTearDown(job.dispose);
    await job.restore();
    await job.connect({'videoId': video, 'apiKey': 'sample-key'}, target: destination);
    await pumpEventQueue();
    expect(job.view!.rows, hasLength(3));
    final paused = Completer<void>();
    f.space.sending = paused.future;
    f.space.todo.add((text: '!yt queue', id: 'one', thread: null));
    job.visibility(false);
    job.visibility(true);
    await pumpEventQueue();
    expect(f.space.todo, isEmpty);
    expect(f.space.messages, isEmpty);
    final picking = job.act('pick 2');
    paused.complete();
    await picking;
    expect(f.space.messages, hasLength(1));
    expect(job.view!.rows.first.detail, 'Picked #2');
    expect(f.calls, 2);
  });
  test('block insecure URLs, redirects, oversized replies and preserve safe provider error codes', () async {
    final mock = MockClient((request) async {
      expect(request.followRedirects, isFalse);
      return switch (request.url.path) {
        '/redirect' => http.Response('redirect', 302, headers: {'location': 'https://other.test'}),
        '/large' => http.Response('a' * (4 * 1024 * 1024 + 1), 200),
        _ => http.Response('{"error":{"reason":"liveChatEnded"}}', 403),
      };
    });
    final net = LiveNetwork({'example.test'}, client: mock);
    addTearDown(net.close);
    for (final u in ['https://other.test/', 'http://example.test/', 'https://example.test:8443/', 'https://user@example.test/', 'https://example.test/large']) {
      await expectLater(Future.sync(() => net.getJson(Uri.parse(u))), throwsA(isA<LiveFailure>()));
    }
    expect((await net.getJson(Uri.parse('https://example.test/redirect'))).status, 302);
    expect((await net.getJson(Uri.parse('https://example.test/'))).data['error']['reason'], 'liveChatEnded');
  });
}
