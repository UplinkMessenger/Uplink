// Signing in to Discord to prove a username (lib/inbox/discord_oauth.dart). A server on this machine stands in for
// Discord, and an answer that is forged, late or asks for more than the profile must be turned away.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/discord_oauth.dart';

void main() {
  late HttpServer provider;
  late HttpClient browser;
  late DiscordOAuth attempt;
  late Map<String, String> authorization;
  late Uri callback;
  late Map<String, String> exchange;
  late List<String> requests;
  late Map<String, dynamic> grant;

  Future<bool> open(String url) async {
    final uri = Uri.parse(url);
    expect(uri.path, '/oauth2/authorize');
    expect(uri.host, '127.0.0.1');
    authorization = uri.queryParameters;
    callback = Uri.parse(authorization['redirect_uri']!);
    return true;
  }

  Future<int> respond(String params, {String? path, String method = 'GET'}) async {
    final request = await browser.openUrl(method, callback.replace(path: path, query: params));
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    expect(response.headers.value('cache-control'), 'no-store');
    expect(body, isNot(contains('private-test-code')));
    expect(body, isNot(contains(authorization['state']!)));
    return response.statusCode;
  }

  Future<bool> approve(String url) async {
    await open(url);
    expect(await respond('state=${authorization["state"]}&code=private-test-code'), 200);
    return true;
  }

  setUp(() async {
    browser = HttpClient();
    provider = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    attempt = DiscordOAuth.forTest(provider.port);
    requests = [];
    grant = {'token_type': 'Bearer', 'scope': 'identify', 'access_token': 'mock-grant', 'refresh_token': 'not-kept'};
    provider.listen((r) async {
      requests.add('${r.method} ${r.uri.path}');
      r.response.headers.contentType = ContentType.json;
      if (r.uri.path == '/api/oauth2/token') {
        expect(r.headers.value('authorization'), isNull);
        expect(r.headers.contentType?.mimeType, 'application/x-www-form-urlencoded');
        exchange = Uri.splitQueryString(await utf8.decoder.bind(r).join());
        r.response.write(jsonEncode(grant));
      } else {
        expect(r.uri.toString(), '/api/v10/users/@me');
        expect(r.headers.value('authorization'), 'Bearer mock-grant');
        r.response.write(jsonEncode({'id': '42', 'username': 'mira', 'email': 'unused@example.com'}));
      }
      await r.response.close();
    });
  });

  tearDown(() async {
    attempt.cancel();
    browser.close(force: true);
    await provider.close(force: true);
  });

  test('profile only, with matching S256 proof and no client secret', () async {
    expect(await attempt.authorize(approve), '@mira');
    expect(requests, ['POST /api/oauth2/token', 'GET /api/v10/users/@me']);
    expect(authorization['scope'], 'identify');
    expect(authorization['response_type'], 'code');
    expect(authorization['code_challenge_method'], 'S256');
    expect(authorization['state']!.length, greaterThanOrEqualTo(43));
    expect(authorization, isNot(contains('code_verifier')));
    final verifier = exchange.remove('code_verifier')!;
    expect(
      authorization['code_challenge'],
      base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', ''),
    );
    expect(exchange, {
      'grant_type': 'authorization_code',
      'client_id': authorization['client_id'],
      'redirect_uri': callback.toString(),
      'code': 'private-test-code',
    });
    await expectLater(attempt.authorize(open), throwsA(DiscordSignInProblem.cancelled));
    await expectLater(browser.getUrl(callback), throwsA(isA<SocketException>()));
  });

  test('invalid callbacks do not consume consent or start an exchange', () async {
    final name = await attempt.authorize((url) async {
      await open(url);
      final state = authorization['state'];
      expect(await respond('state=other&code=wrong'), 400);
      expect(await respond('state=$state&code=a&code=b'), 400);
      expect(await respond('state=$state&state=$state&code=a'), 400);
      expect(await respond('state=$state&code=a&error=denied'), 400);
      expect(await respond('state=$state&code=a', path: '/other'), 400);
      expect(await respond('state=$state&code=a', method: 'POST'), 400);
      expect(requests, isEmpty);
      return approve(url);
    });
    expect(name, '@mira');
    expect(requests.length, 2);
  });

  test('declining consent never attempts a token exchange', () async {
    final opened = Completer<void>();
    final done = expectLater(
      attempt.authorize((url) async {
        await open(url);
        opened.complete();
        return true;
      }),
      throwsA(DiscordSignInProblem.denied),
    );
    await opened.future;
    expect(await respond('state=${authorization["state"]}&error=access_denied'), 200);
    await done;
    expect(requests, isEmpty);
  });

  test('cancelling stops the listener and no attempt can complete later', () async {
    final opened = Completer<void>();
    final done = expectLater(
      attempt.authorize((url) async {
        await open(url);
        opened.complete();
        return true;
      }),
      throwsA(DiscordSignInProblem.cancelled),
    );
    await opened.future;
    attempt.cancel();
    await done;
    await expectLater(browser.getUrl(callback), throwsA(isA<SocketException>()));
    expect(requests, isEmpty);
  });

  test('browser launch failure and timeout let the user start again', () async {
    await expectLater(attempt.authorize((_) async => false), throwsA(DiscordSignInProblem.browser));
    attempt = DiscordOAuth.forTest(provider.port);
    await expectLater(
      attempt.authorize(open, timeout: const Duration(milliseconds: 20)),
      throwsA(DiscordSignInProblem.expired),
    );
    expect(requests, isEmpty);
    final old = authorization;
    attempt = DiscordOAuth.forTest(provider.port);
    expect(await attempt.authorize(approve), '@mira');
    expect(authorization['state'], isNot(old['state']));
    expect(authorization['code_challenge'], isNot(old['code_challenge']));
  });

  test('a broader grant cannot be used even for a profile check', () async {
    grant['scope'] = 'identify guilds';
    await expectLater(attempt.authorize(approve), throwsA(DiscordSignInProblem.verification));
    expect(requests, ['POST /api/oauth2/token']);
  });

  test('the configured launch targets Discord and the registered callback without contacting Discord', () async {
    final real = DiscordOAuth();
    if (!DiscordOAuth.configured) {
      await expectLater(
        real.authorize((_) async => fail('opened with no client ID')),
        throwsA(DiscordSignInProblem.configuration),
      );
      return;
    }
    Uri? launch;
    await expectLater(
      real.authorize((url) async {
        launch = Uri.parse(url);
        return false;
      }),
      throwsA(DiscordSignInProblem.browser),
    );
    expect(launch!.origin, 'https://discord.com');
    expect(launch!.path, '/oauth2/authorize');
    expect(launch!.queryParameters['scope'], 'identify');
    expect(launch!.queryParameters['redirect_uri'], 'http://127.0.0.1:53942/discord/callback');
    expect(launch!.queryParameters.containsKey('client_secret'), isFalse);
  });
}
