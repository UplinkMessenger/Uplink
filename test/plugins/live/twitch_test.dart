import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/live/provider.dart';
import 'package:ghost_messaging/plugins/live/providers/twitch.dart';
import 'package:ghost_messaging/plugins/pack/checked.dart';

const provider = TwitchProvider();
const _watch = 'https://www.twitch.tv/night_owl';
final _invite = 'https://uplinkmessenger.com/join/#${'a' * 64}.R2FtZSBuaWdodA';
const _stream = {'id': '123', 'type': 'live', 'user_id': '42', 'user_login': 'night_owl', 'title': '@everyone https://other.example'};

LiveResponse _response(Map<String, dynamic> data, {int status = 200, Map<String, String> headers = const {}}) => (status: status, headers: headers, data: data);

class _Host implements LiveContext {
  @override
  bool active = true;
  @override
  DateTime now = DateTime.utc(2026, 12, 28, 8);
  @override
  String clientId = 'client';
  final values = {'channel': 'Night_Owl', 'invite': _invite};
  final requests = <String>[];
  final tokens = <bool>[];
  final posts = <String, String>{};
  final replies = <String, LiveResponse Function()>{};
  String access = 'user-token';
  bool uncertain = false;
  Map<String, String>? stream = _stream;

  @override
  String field(String key) => values[key]!;

  @override
  Future<String> token({bool refresh = false}) async {
    tokens.add(refresh);
    if (refresh) access = 'renewed-token';
    return access;
  }

  @override
  Future<LiveResponse> getJson(Uri url, {Map<String, String> headers = const {}}) async {
    expect(active, isTrue);
    expect(headers['Authorization'], 'Bearer $access');
    expect(url.toString(), isNot(contains(_invite)));
    final method = url.pathSegments.last;
    requests.add(method);
    if (method == 'validate') {
      expect(url.toString(), 'https://id.twitch.tv/oauth2/validate');
      expect(headers.keys, ['Authorization']);
    } else {
      expect(url.origin, 'https://api.twitch.tv');
      expect(url.path, '/helix/$method');
      expect(url.queryParameters, method == 'users' ? {'login': 'night_owl'} : {'user_id': '42'});
      expect(headers['Client-Id'], clientId);
    }
    if (replies[method] case final reply?) return reply();
    return switch (method) {
      'validate' => _response({'client_id': clientId, 'user_id': '9', 'login': 'organizer'}),
      'users' => _response({
        'data': [
          {'id': '42', 'login': 'night_owl'},
        ],
      }),
      'streams' => _response({
        'data': [?stream],
      }),
      _ => throw StateError('Unexpected network call'),
    };
  }

  @override
  Future<PostResult> postOnce(String event, String text) async {
    expect(active, isTrue);
    if (posts.containsKey(event)) return PostResult.duplicate;
    posts[event] = text;
    return uncertain ? PostResult.uncertain : PostResult.sent;
  }

  @override
  void alert(String message) => fail('No local alerts expected');
}

void main() {
  late _Host host;
  late LiveSession session;
  setUp(() {
    host = _Host();
    session = provider.create();
  });

  test('trusted Twitch provider selects the 1.1.0 package with no portable network capabilities', () {
    final bytes = File('test/fixtures/live/twitch.uplinkplugin').readAsBytesSync();
    final parsed = parsePack(bytes, appVersion: '0.17.2', submission: true);
    expect(parsed.ok, isTrue);
    expect(parsed.sha256, provider.programHash);
    expect(parsed.canonical, bytes);
    final pack = parsed.pack!;
    expect(pack.id, provider.id);
    expect(pack.version, provider.version);
    expect(pack.developer, provider.publisher);
    expect(pack.minApp, '0.17.2');
    expect(pack.json['permissions'], ['ui.tool', 'copy']);
    expect(provider.access, LiveAccess.post);
    expect(provider.hosts, {'api.twitch.tv', 'id.twitch.tv'});
    expect(provider.fields.singleWhere((field) => field.key == 'invite').secret, isTrue);
  });

  test('only one clean login and a complete Uplink voice invite are accepted', () async {
    expect(provider.validate(host.values), isNull);
    for (final value in ['', '@one', 'one two', _watch, 'one?a', 'a' * 26]) {
      expect(provider.validate({...host.values, 'channel': value}), isNotNull);
    }
    for (final value in [
      '',
      _invite.replaceFirst('uplinkmessenger.com', 'example.org'),
      _invite.replaceFirst('#', '#c.'),
      _invite.replaceFirst('#', '#b.'),
      '$_invite.text',
      '$_invite.files',
      '$_invite.open',
      '$_invite@localhost',
      '$_invite @everyone',
      '$_invite\nhttps://example.org',
      _invite.split('.R2').first,
    ]) {
      expect(provider.validate({...host.values, 'invite': value}), isNotNull);
    }
    host.values['channel'] = 'one/two';
    await expectLater(session.poll(host), throwsA(isA<LiveFailure>()));
    expect(host.tokens, isEmpty);
    expect(host.requests, isEmpty);
  });

  test('one complete post per broadcast ID across title edits, offline gaps and new sessions', () async {
    final full = '$_invite.02${'c' * 64}@relay.example.org:8443';
    host.values['invite'] = full;
    host.stream = null;
    final offline = await session.poll(host);
    expect(offline.status, contains('offline'));
    expect(offline.next, const Duration(minutes: 1));
    expect(host.posts, isEmpty);
    expect(host.requests, ['validate', 'users', 'streams']);
    host.stream = _stream;
    expect((await session.poll(host)).status, contains('sent'));
    expect(host.posts, {'123': 'Live now · $_watch\nJoin voice $full'});
    expect(host.posts.values.single.length, greaterThan(200));
    host.stream = {..._stream, 'title': 'Update'};
    await session.poll(host);
    host.stream = null;
    await session.poll(host);
    expect(host.requests.where((e) => e == 'users'), hasLength(1));
    await session.close();
    session = provider.create();
    host.stream = _stream;
    expect((await session.poll(host)).status, contains('Already'));
    host.stream = {..._stream, 'id': '456'};
    await session.poll(host);
    expect(host.posts.keys, ['123', '456']);
  });

  test('missing channel and malformed or mismatched rows never announce', () async {
    host.replies['users'] = () => _response({'data': []});
    await expectLater(session.poll(host), throwsA(isA<LiveFailure>().having((e) => e.message, 'reason', contains('login'))));
    host.replies.remove('users');
    for (final rows in [
      null,
      [_stream, _stream],
      [
        {..._stream, 'type': ''},
      ],
      [
        {..._stream, 'user_login': 'someone_else'},
      ],
      [
        {..._stream, 'user_id': '8'},
      ],
      [
        {..._stream, 'id': ''},
      ],
      [
        {..._stream, 'id': 'abc/123'},
      ],
    ]) {
      host.replies['streams'] = () => _response({'data': rows});
      await expectLater(session.poll(host), throwsA(isA<LiveFailure>()));
    }
    expect(host.posts, isEmpty);
  });

  test('token validated on launch, after 55 minutes and after token changes', () async {
    await session.poll(host);
    host.now = host.now.add(const Duration(minutes: 54));
    await session.poll(host);
    expect(host.requests.where((r) => r == 'validate'), hasLength(1));
    host.now = host.now.add(const Duration(minutes: 1));
    await session.poll(host);
    host.access = 'new-token';
    await session.poll(host);
    expect(host.requests.where((r) => r == 'validate'), hasLength(3));
  });

  test('rejects app-only tokens and another client’s tokens', () async {
    for (final data in [
      {'client_id': host.clientId, 'login': null, 'user_id': null},
      {'client_id': 'other', 'login': 'organizer', 'user_id': '9'},
    ]) {
      host.replies['validate'] = () => _response(data);
      await expectLater(session.poll(host), throwsA(isA<LiveFailure>().having((e) => e.message, 'reason', contains('Reconnect'))));
    }
    expect(host.requests, ['validate', 'validate']);
    expect(host.posts, isEmpty);
  });

  test('a 401 refreshes once, revalidates the new token and never echoes server errors', () async {
    host.replies['streams'] = () {
      host.replies.remove('streams');
      return _response({}, status: 401);
    };
    await session.poll(host);
    expect(host.tokens, [false, true]);
    expect(host.requests, ['validate', 'users', 'streams', 'validate', 'streams']);
    expect(host.posts.keys, ['123']);
    host.replies['streams'] = () => _response({'message': 'leaked response'}, status: 401);
    await expectLater(session.poll(host), throwsA(isA<LiveFailure>().having((e) => e.message, 'safe error', 'Reconnect your Twitch account.')));
    expect(host.tokens, [false, true, false, true]);
  });

  test('Twitch throttle blocks early polls and respects reset and Retry-After headers', () async {
    final reset = host.now.millisecondsSinceEpoch ~/ 1000 + 180;
    host.replies['streams'] = () => _response({}, status: 429, headers: {'Ratelimit-Reset': '$reset', 'Retry-After': '120'});
    final limited = throwsA(isA<LiveFailure>().having((e) => e.retry, 'wait', const Duration(seconds: 181)));
    await expectLater(session.poll(host), limited);
    await expectLater(session.poll(host), limited);
    expect(host.requests, ['validate', 'users', 'streams']);
    host.now = host.now.add(const Duration(seconds: 181));
    host.replies['streams'] = () =>
        _response({'data': []}, headers: {'ratelimit-remaining': '0', 'retry-after': HttpDate.format(host.now.add(const Duration(minutes: 2)))});
    expect((await session.poll(host)).next, const Duration(seconds: 121));
    host.now = host.now.add(const Duration(seconds: 121));
    host.replies['streams'] = () => _response({}, status: 429, headers: {'retry-after': 'bad date'});
    await expectLater(session.poll(host), throwsA(isA<LiveFailure>().having((e) => e.retry, 'wait', const Duration(seconds: 61))));
    expect(host.posts, isEmpty);
  });

  test('disable, field changes and closing the session prevent a stale post', () async {
    host.replies['streams'] = () {
      host.active = false;
      return _response({
        'data': [_stream],
      });
    };
    await expectLater(session.poll(host), throwsA(isA<LiveFailure>()));
    host.active = true;
    host.replies['streams'] = () {
      host.values['channel'] = 'new_channel';
      return _response({
        'data': [_stream],
      });
    };
    await expectLater(session.poll(host), throwsA(isA<LiveFailure>()));
    await session.close();
    final count = host.requests.length;
    await expectLater(session.poll(host), throwsA(isA<LiveFailure>()));
    expect(host.requests, hasLength(count));
    expect(host.posts, isEmpty);
  });

  test('overlapping polls share one user-token refresh and stream lookup', () async {
    host.replies['validate'] = () {
      host.replies.remove('validate');
      return _response({}, status: 401);
    };
    await Future.wait([session.poll(host), session.poll(host)]);
    expect(host.tokens, [false, true]);
    expect(host.requests, ['validate', 'validate', 'users', 'streams']);
    expect(host.posts.keys, ['123']);
  });

  test('a transport error exposes no response text and a later check recovers', () async {
    host.replies['users'] = () => throw const FormatException('private response body');
    final unavailable = isA<LiveFailure>()
        .having((e) => e.message, 'safe reason', isNot(contains('private')))
        .having((e) => e.retry, 'wait', const Duration(minutes: 1));
    await expectLater(session.poll(host), throwsA(unavailable));
    expect(host.posts, isEmpty);
    host.replies.remove('users');
    host.now = host.now.add(const Duration(minutes: 1));
    await session.poll(host);
    expect(host.posts.keys, ['123']);
  });

  test('an uncertain send asks the user to verify the Space', () async {
    host.uncertain = true;
    expect((await session.poll(host)).status, contains('Check the Space'));
    expect(host.posts, hasLength(1));
  });
}
