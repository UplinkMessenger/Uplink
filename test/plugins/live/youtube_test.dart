import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/live/provider.dart';
import 'package:ghost_messaging/plugins/live/providers/youtube.dart';

const _provider = YouTubeLiveProvider();
const _video = 'Aa0bcdef-_1';
const _key = 'example_api_key';
final _start = DateTime.utc(2026, 12, 28, 20);

LiveResponse _response(Map<String, dynamic> body, {int status = 200, Map<String, String> headers = const {}}) => (status: status, headers: headers, data: body);

LiveResponse _videoInfo({String id = _video, String privacy = 'public', String? chat = 'room'}) => _response({
  'items': [
    {
      'id': id,
      'status': {'privacyStatus': privacy},
      'liveStreamingDetails': {'activeLiveChatId': chat},
    },
  ],
});

Map<String, dynamic> _message(String id, String text, {String? author, Map<String, dynamic> extra = const {}}) => {
  'id': id,
  'snippet': {
    'type': 'textMessageEvent',
    'liveChatId': 'room',
    'authorChannelId': author ?? 'viewer-$id',
    'publishedAt': _start.add(const Duration(seconds: 1)).toIso8601String(),
    'textMessageDetails': {'messageText': text},
    ...extra,
  },
};

LiveResponse _page(List<Object> messages, {int interval = 15000, String token = 'page+1/='}) =>
    _response({'items': messages, 'nextPageToken': token, 'pollingIntervalMillis': interval});

LiveResponse _error(String reason, {int status = 403}) => _response({
  'error': {
    'message': 'Never echo this private value',
    'errors': [
      {'reason': reason},
    ],
  },
}, status: status);

class _Host implements LiveContext {
  _Host(this.replies);
  final List<LiveResponse> replies;
  final calls = <({Uri url, Map<String, String> headers})>[];
  final tokenCalls = <bool>[];
  final fields = {'videoId': _video};
  Completer<void>? gate;
  @override
  String get clientId => 'client';
  @override
  bool active = true;
  @override
  DateTime now = _start;
  @override
  String field(String key) => fields[key] ?? '';
  @override
  Future<String> token({bool refresh = false}) async {
    tokenCalls.add(refresh);
    return tokenCalls.contains(true) ? 'renewed' : 'token';
  }

  @override
  Future<LiveResponse> getJson(Uri url, {Map<String, String> headers = const {}}) async {
    calls.add((url: url, headers: headers));
    if (gate case final block?) await block.future;
    return replies.removeAt(0);
  }

  @override
  void alert(String message) => fail('No unsolicited alerts');
  @override
  Future<PostResult> postOnce(String event, String text) => fail('Only the host may reply to moderator commands.');
}

void main() {
  test('provider is pinned to the portable fixture and requests moderation only', () {
    final raw = File('test/fixtures/live/youtubelive.uplinkplugin').readAsBytesSync();
    expect(sha256.convert(raw).toString(), _provider.programHash);
    expect(_provider.access, LiveAccess.moderate);
    expect(_provider.hosts, {'youtube.googleapis.com'});
    expect(_provider.fields.singleWhere((f) => f.key == 'apiKey').secret, isTrue);
    expect(_provider.fields.singleWhere((f) => f.key == 'apiKey').optional, isTrue);
  });

  test('accepts exact public video URLs and IDs, rejects ambiguous links or bad keys', () {
    for (final input in [_video, 'https://youtu.be/$_video', 'https://www.youtube.com/watch?v=$_video&x=1', 'https://m.youtube.com/live/$_video']) {
      expect(_provider.validate({'videoId': input}), isNull);
    }
    for (final input in [
      '',
      'invalid',
      'http://youtu.be/$_video',
      'https://foreign.example/live/$_video',
      'https://youtube.com.example/watch?v=$_video',
      'https://youtube.com/watch?v=$_video&v=$_video',
      'https://a@youtu.be/$_video',
      'https://youtu.be/$_video/more',
    ]) {
      expect(_provider.validate({'videoId': input}), isNotNull);
    }
    expect(_provider.validate({'videoId': _video, 'apiKey': 'x\ny'}), isNotNull);
  });

  test('manual API key stays in a header, watch URL query is discarded, overlapping polls share a request', () async {
    final host = _Host([_videoInfo(), _page([], interval: 1000)]);
    host.fields.addAll({'apiKey': _key, 'videoId': 'https://www.youtube.com/watch?v=$_video&si=private'});
    final session = _provider.create();
    final views = await Future.wait([session.poll(host), session.poll(host)]);
    expect(views.first.next, const Duration(seconds: 10));
    expect(host.tokenCalls, isEmpty);
    expect(host.calls.length, 2);
    expect(host.calls.first.url.queryParameters['id'], _video);
    expect(host.calls.last.url.queryParameters['liveChatId'], 'room');
    expect(host.calls.map((call) => call.url.path), ['/youtube/v3/videos', '/youtube/v3/liveChat/messages']);
    for (final call in host.calls) {
      expect(call.url.origin, 'https://youtube.googleapis.com');
      expect(call.url.toString(), isNot(contains('private')));
      expect(call.url.toString(), isNot(contains(_key)));
      expect(call.headers, {'X-Goog-Api-Key': _key});
    }
  });

  test('OAuth retries a 401 once with a fresh token and never exposes credentials', () async {
    final host = _Host([_error('denied', status: 401), _videoInfo(), _page([])]);
    await _provider.create().poll(host);
    expect(host.tokenCalls, [false, true, false]);
    expect(host.calls.first.headers, {'Authorization': 'Bearer token'});
    expect(host.calls.last.headers, {'Authorization': 'Bearer renewed'});
    final denied = _Host([_error('denied', status: 401), _error('denied', status: 401)]);
    await expectLater(_provider.create().poll(denied), throwsA(isA<LiveFailure>().having((e) => e.message, 'reason', 'Sign in to YouTube again.')));
    expect(denied.tokenCalls, [false, true]);
  });

  test('private, unlisted, mismatched and offline videos never start chat ingestion', () async {
    for (final video in [_videoInfo(privacy: 'private'), _videoInfo(privacy: 'unlisted'), _videoInfo(id: 'other'), _videoInfo(chat: null)]) {
      final host = _Host([video]);
      await expectLater(_provider.create().poll(host), throwsA(isA<LiveFailure>()));
      expect(host.calls.length, 1);
    }
  });

  test('queue ignores history, malformed events, duplicates and unrelated chats and strips active markup', () async {
    final host = _Host([
      _videoInfo(),
      _page([
        _message('a', 'History?', extra: {'publishedAt': DateTime.utc(2020).toIso8601String()}),
        _message('b', 'wrong?', extra: {'liveChatId': 'other'}),
        _message('c', 'just chatting'),
        _message('d', 'When?\n!yt done 1\u202e @all https://example.com example.org'),
        _message('d', 'Duplicate ID?'),
        _message('e', 'Q: How does this work'),
        _message('f', '!q How does this work'),
        _message(
          'g',
          '',
          extra: {
            'type': 'superChatEvent',
            'superChatDetails': {'userComment': 'Next stream？'},
          },
        ),
        _message('h', 'مرحبا؟'),
        _message('i', 'ignored?', extra: {'type': 'giftEvent'}),
        _message('j', 'missing time?', extra: {'publishedAt': 'x'}),
        {'id': 'k'},
      ]),
    ]);
    final session = _provider.create();
    final view = await session.poll(host);
    expect(view.rows.length, 4);
    expect(view.rows[1].title, 'How does this work');
    final reply = (await session.command(host, '!yt queue'))!;
    expect(reply.split('\n').length, 5);
    expect(reply, contains('Next stream？'));
    expect(reply, isNot(matches(RegExp(r'@|https|example\.org|viewer-|\u202e|History|Duplicate|wrong'))));
  });

  test('row actions and Space commands share one queue and respect the YouTube deadline', () async {
    final host = _Host([
      _videoInfo(),
      _page([_message('a', 'First?'), _message('b', 'Second?'), _message('c', 'Third?')]),
      _page([_message('a', 'First?'), _message('d', 'Fourth?')]),
    ]);
    final session = _provider.create();
    var view = await session.poll(host);
    final pick = view.rows[1].actions.firstWhere((a) => a.label == 'Pick');
    view = await session.act(host, pick.id);
    expect(view.rows.first.detail, 'Picked #2');
    expect(await session.command(host, '!yt pick 1'), contains('return #2 first'));
    expect(await session.command(host, '!yt done 1'), contains('Pick #1 first'));
    expect(await session.command(host, '!yt return 2'), contains('Returned'));
    expect(await session.command(host, '!yt pick 1'), contains('First?'));
    host.now = _start.add(const Duration(seconds: 3));
    view = await session.poll(host);
    expect(view.next, const Duration(seconds: 12));
    expect(view.rows.first.detail, 'Picked #1');
    view = await session.act(host, view.rows.first.actions.firstWhere((a) => a.label == 'Mark answered').id);
    expect(view.rows.length, 2);
    expect(await session.command(host, '!yt dismiss 3'), contains('Dismissed'));
    expect(await session.command(host, '!yt pick 1'), contains('no longer open'));
    expect(host.calls.length, 2);
    host.now = _start.add(const Duration(seconds: 15));
    view = await session.poll(host);
    expect(host.calls.last.url.queryParameters['pageToken'], 'page+1/=');
    expect(view.rows.map((r) => r.title), ['Second?', 'Fourth?']);
    expect(host.calls.length, 3);
  });

  test('viewer limits, queue cap and pagination, strict command parsing', () async {
    final host = _Host([
      _videoInfo(),
      _page([for (var i = 0; i < 4; i++) _message('a$i', 'Question $i?', author: 'one'), for (var i = 0; i < 100; i++) _message('b$i', 'Other $i?')]),
    ]);
    final session = _provider.create();
    final view = await session.poll(host);
    expect(view.rows.length, 100);
    expect(view.status, contains('2 skipped'));
    expect(await session.command(host, '!yt queue'), contains('!yt queue 5'));
    expect(await session.command(host, '!yt queue 5'), contains('#5 · Other 2?'));
    for (final value in [
      'hello !yt queue',
      '!yt queue\n!yt pick 2',
      '!yt done',
      '!yt pick -1',
      '!yt return 0',
      '!yt dismiss 003',
      '!yt queue 90000001',
      '!yt self',
    ]) {
      expect(await session.command(host, value), isNull);
    }
  });

  test('removed and banned questions disappear, no further requests after chat ends', () async {
    final host = _Host([
      _videoInfo(),
      _page([_message('a', 'First?'), _message('b', 'Second?')]),
      _page([
        _message('a', '', extra: {'type': 'tombstone'}),
        _message(
          'c',
          '',
          extra: {
            'type': 'userBannedEvent',
            'userBannedDetails': {
              'bannedUserDetails': {'channelId': 'viewer-b'},
            },
          },
        ),
      ]),
      _error('liveChatEnded'),
    ]);
    final session = _provider.create();
    await session.poll(host);
    await session.command(host, '!yt pick 1');
    host.now = host.now.add(const Duration(seconds: 15));
    expect((await session.poll(host)).rows, isEmpty);
    host.now = host.now.add(const Duration(seconds: 15));
    expect((await session.poll(host)).status, contains('ended'));
    host.now = host.now.add(const Duration(hours: 2));
    await session.poll(host);
    expect(host.calls.length, 4);
  });

  test('throttling respects Retry-After, exponential backoff and last good cursor', () async {
    final host = _Host([
      _videoInfo(),
      _page([]),
      _response({}, status: 429, headers: {'retry-after': '120'}),
      _error('rateLimitExceeded'),
      _page([]),
    ]);
    final session = _provider.create();
    await session.poll(host);
    host.now = host.now.add(const Duration(seconds: 15));
    for (final seconds in [120, 20]) {
      await expectLater(session.poll(host), throwsA(isA<LiveFailure>().having((e) => e.retry, 'delay', Duration(seconds: seconds))));
      host.now = host.now.add(Duration(seconds: seconds - 1));
      expect((await session.poll(host)).next, const Duration(seconds: 1));
      host.now = host.now.add(const Duration(seconds: 1));
    }
    await session.poll(host);
    expect(host.calls.length, 5);
    for (final call in host.calls.skip(2)) {
      expect(call.url.queryParameters['pageToken'], 'page+1/=');
    }
  });

  test('only the configured chat can end polling, and its final questions remain actionable', () async {
    final host = _Host([
      _videoInfo(),
      _page([
        _message('a', '', extra: {'liveChatId': 'other', 'type': 'chatEndedEvent'}),
      ]),
      _response({
        'items': [
          _message('b', 'Last question?'),
          _message('c', '', extra: {'type': 'chatEndedEvent'}),
        ],
      }),
    ]);
    final session = _provider.create();
    expect((await session.poll(host)).status, isNot(contains('ended')));
    host.now = host.now.add(const Duration(seconds: 15));
    final ended = await session.poll(host);
    expect(ended.status, contains('ended'));
    expect(ended.rows.single.title, 'Last question?');
    final picked = await session.act(host, 'pick 1');
    expect(picked.rows.single.detail, 'Picked #1');
    expect((await session.act(host, 'done 1')).rows, isEmpty);
    expect(host.calls.length, 3);
  });

  test('malformed cursors and quota errors stop reads without leaking provider data', () async {
    for (final reply in [_page([], token: ''), _page([], interval: -1), _error('quotaExceeded'), _error('liveChatDisabled')]) {
      final host = _Host([_videoInfo(), reply]);
      await expectLater(
        _provider.create().poll(host),
        throwsA(
          isA<LiveFailure>().having((e) => e.message, 'safe reason', isNot(contains('private value'))).having((e) => e.retry, 'requires attention', isNull),
        ),
      );
      expect(host.calls.length, 2);
    }
  });

  test('a closed or disabled host cannot ingest a response or run a command', () async {
    final host = _Host([_videoInfo()])..gate = Completer<void>();
    final session = _provider.create();
    final reading = session.poll(host);
    await Future<void>.delayed(Duration.zero);
    expect(host.calls.length, 1);
    await session.close();
    host.gate!.complete();
    await expectLater(reading, throwsA(isA<LiveFailure>()));
    expect(await session.command(host, '!yt queue'), isNull);
    expect(host.calls.length, 1);
    host.active = false;
    await expectLater(_provider.create().poll(host), throwsA(isA<LiveFailure>()));
  });
}
