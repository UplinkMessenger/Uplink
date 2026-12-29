import 'dart:io' show HttpDate;

import '../provider.dart';

/// No viewer data, tokens or network addresses come from the portable tool.
class YouTubeLiveProvider extends LiveProvider {
  const YouTubeLiveProvider();

  @override
  String get id => 'youtubelive';
  @override
  String get name => 'YouTube Live';
  @override
  String get publisher => 'matt';
  @override
  String get version => '1.1.0';
  @override
  String get reachTitle => 'Read public live chat';
  @override
  String get reachDetail => 'Uplink collects new questions on this device. It cannot post to the video service.';
  @override
  String get programHash => '778a5b99469b9bb0269a04b5d367e81b1b819bcb5f36f27738373df1f8492b9f';
  @override
  LiveAccess get access => LiveAccess.moderate;
  @override
  Set<String> get hosts => const {_origin};
  @override
  String get instructions =>
      'Sign in for read access or use a YouTube Data API key. Only questions sent after you connect enter the queue. Nothing posts to YouTube.';
  @override
  String get commandHelp => 'Use !yt queue, !yt pick 1, !yt done 1, !yt return 1 or !yt dismiss 1 in this Space.';
  @override
  List<LiveField> get fields => const [
    LiveField('videoId', 'Public live video link or ID'),
    LiveField('apiKey', 'YouTube Data API key', secret: true, optional: true),
  ];

  @override
  String? validate(Map<String, String> fields) {
    if (_videoId(fields['videoId'] ?? '') == null) return _videoHint;
    final key = fields['apiKey']?.trim() ?? '';
    if (key.isNotEmpty && !RegExp(r'^[A-Za-z0-9_-]{1,256}$').hasMatch(key)) {
      return 'Check your YouTube Data API key.';
    }
    return null;
  }

  @override
  LiveSession create() => _YouTubeSession();
}

const _origin = 'youtube.googleapis.com';
const _videoHint = 'Enter a YouTube video link or 11-character video ID.';
final _videoPattern = RegExp(r'^[a-zA-Z0-9_-]{11}$');

String? _videoId(String value) {
  final input = value.trim();
  if (_videoPattern.hasMatch(input)) return input;
  final uri = Uri.tryParse(input);
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty || uri.hasPort) return null;
  // Extract a single identifier. Never request the pasted URL or forward its query.
  try {
    final id = switch ((uri.host, uri.pathSegments)) {
      ('youtu.be', [final id]) => id,
      ('www.youtube.com' || 'youtube.com' || 'm.youtube.com', ['live', final id]) => id,
      ('www.youtube.com' || 'youtube.com' || 'm.youtube.com', ['watch']) => switch (uri.queryParametersAll['v']) {
        [final id] => id,
        _ => null,
      },
      _ => null,
    };
    return id != null && _videoPattern.hasMatch(id) ? id : null;
  } on FormatException {
    return null;
  }
}

typedef _Question = ({String id, String author, String text});

class _YouTubeSession extends LiveSession {
  final _seen = <String>{};
  final _open = <int, _Question>{};
  int _nextNumber = 1, _overflow = 0, _failures = 0;
  int? _picked;
  String? _chatId, _page;
  DateTime? _started, _due;
  bool _closed = false, _ended = false;
  Future<LiveView>? _polling;

  void _guard(LiveContext host) {
    if (_closed || !host.active) throw const LiveFailure('YouTube Live is disconnected.');
  }

  @override
  Future<void> close() async {
    _closed = true;
    _open.clear();
    _seen.clear();
    _page = _chatId = null;
    _picked = null;
  }

  Future<Map<String, dynamic>> _get(LiveContext host, String path, Map<String, String> params) async {
    final url = Uri.https(_origin, '/youtube/v3/$path', params);
    final key = host.field('apiKey').trim();
    Future<LiveResponse> request({bool refresh = false}) async {
      _guard(host);
      final headers = key.isNotEmpty ? {'X-Goog-Api-Key': key} : {'Authorization': 'Bearer ${await host.token(refresh: refresh)}'};
      _guard(host);
      final response = await host.getJson(url, headers: headers);
      _guard(host);
      return response;
    }

    var response = await request();
    if (response.status == 401 && key.isEmpty) response = await request(refresh: true);
    if (response.status == 200) return response.data;
    final reason = switch (response.data['error']) {
      {'errors': [{'reason': final String reason}, ...]} => reason,
      _ => '',
    };
    if (reason == 'liveChatEnded') {
      return const {'offlineAt': true};
    }
    if (response.status == 429 || response.status >= 500 || reason == 'rateLimitExceeded') {
      final delay = _retryAfter(response.headers, host.now);
      throw LiveFailure('YouTube is busy. Retrying shortly.', retry: delay ?? Duration.zero);
    }
    if (reason == 'quotaExceeded' || reason == 'dailyLimitExceeded') {
      throw const LiveFailure('YouTube API quota reached. Try again when it resets.');
    }
    if (response.status == 401) throw const LiveFailure('Sign in to YouTube again.');
    if (reason == 'liveChatDisabled' || reason == 'liveChatNotFound') {
      throw const LiveFailure('Choose a stream with an active live chat.');
    }
    throw const LiveFailure('YouTube refused access. Check the video and your YouTube connection.');
  }

  Duration? _retryAfter(Map<String, String> headers, DateTime now) {
    final raw = headers['retry-after'] ?? headers['Retry-After'];
    if (raw == null) return null;
    final seconds = int.tryParse(raw);
    if (seconds != null) return Duration(seconds: seconds.clamp(0, 86400));
    try {
      return HttpDate.parse(raw).difference(now);
    } catch (_) {
      return null;
    }
  }

  // A local action or a moderator command may refresh the page every few
  // seconds. Coalesce overlapping reads and keep YouTube's own deadline.
  @override
  Future<LiveView> poll(LiveContext host) => _polling ??= _poll(host).whenComplete(() => _polling = null);

  Future<LiveView> _poll(LiveContext host) async {
    _guard(host);
    final due = _due;
    if (_ended || (due != null && host.now.isBefore(due))) return _view(host);
    _started ??= host.now;
    try {
      if (_chatId == null) {
        final id = _videoId(host.field('videoId'));
        if (id == null) throw const LiveFailure(_videoHint);
        final video = await _get(host, 'videos', {
          'id': id,
          'part': 'liveStreamingDetails,status',
          'fields': 'items(id,status(privacyStatus),liveStreamingDetails(activeLiveChatId))',
        });
        _guard(host);
        if (video['items'] case [
          {'id': final videoId, 'status': {'privacyStatus': 'public'}, 'liveStreamingDetails': {'activeLiveChatId': final String chat}},
        ] when videoId == id && chat.isNotEmpty) {
          _chatId = chat;
        } else {
          throw const LiveFailure('Choose a public live video with an active chat.');
        }
      }
      final response = await _get(host, 'liveChat/messages', {'liveChatId': _chatId!, 'part': 'id,snippet', 'maxResults': '200', 'pageToken': ?_page});
      _guard(host);
      _accept(host, response);
      _failures = 0;
      return _view(host);
    } on LiveFailure catch (failure) {
      // Permanent problems require operator action. Hold transient failures
      // until both the server deadline and exponential backoff have elapsed.
      if (failure.retry == null) rethrow;
      _backoff(host, failure.retry);
    } catch (_) {
      _guard(host);
      _backoff(host, null);
    }
  }

  Never _backoff(LiveContext host, Duration? minimum) {
    final base = Duration(seconds: 10 << _failures.clamp(0, 5));
    _failures++;
    final wait = minimum != null && minimum > base ? minimum : base;
    _due = host.now.add(wait);
    throw LiveFailure('YouTube is unavailable. Retrying shortly.', retry: wait);
  }

  void _accept(LiveContext host, Map<String, dynamic> data) {
    final items = data['items'] ?? const [];
    if (items is! List) throw const LiveFailure('Invalid YouTube live chat response.');
    _ended =
        data['offlineAt'] != null ||
        items.any(
          (m) => switch (m) {
            {'snippet': {'liveChatId': final chat, 'type': 'chatEndedEvent'}} => chat == _chatId,
            _ => false,
          },
        );
    if (!_ended) {
      final interval = data['pollingIntervalMillis'];
      final cursor = data['nextPageToken'];
      if (interval is! int || interval < 0 || interval > 86400000 || cursor is! String || cursor.isEmpty || cursor.length > 8192) {
        throw const LiveFailure('YouTube did not return the next chat page.');
      }
      _page = cursor;
      _due = host.now.add(Duration(milliseconds: interval.clamp(10000, 86400000)));
    }
    for (final item in items) {
      if (item case {'id': final String id, 'snippet': final Map snippet} when id.isNotEmpty && id.length <= 1024 && snippet['liveChatId'] == _chatId) {
        _ingest(id, snippet);
      }
    }
  }

  void _remember(String id) {
    _seen.add(id);
    if (_seen.length > 10000) _seen.remove(_seen.first);
  }

  void _remove(int n) {
    _open.remove(n);
    if (_picked == n) _picked = null;
  }

  void _ingest(String id, Map snippet) {
    // Removals can reuse a previously seen ID and original publication time.
    final type = snippet['type'];
    if (type == 'tombstone' || type == 'messageDeletedEvent' || type == 'userBannedEvent') {
      final deleted = switch (snippet) {
        {'type': 'tombstone'} => id,
        {'messageDeletedDetails': {'deletedMessageId': final String target}} => target,
        _ => null,
      };
      final banned = switch (snippet) {
        {'userBannedDetails': {'bannedUserDetails': {'channelId': final String author}}} => author,
        _ => null,
      };
      for (final entry in _open.entries.toList()) {
        if (entry.value.id == deleted || entry.value.author == banned) _remove(entry.key);
      }
      if (deleted != null) _remember(deleted);
      return;
    }

    final at = snippet['publishedAt'];
    final author = snippet['authorChannelId'];
    if (at is! String || author is! String || author.isEmpty || _seen.contains(id)) return;
    final time = DateTime.tryParse(at);
    if (time == null || time.isBefore(_started!)) return;
    final raw = switch (snippet) {
      {'type': 'textMessageEvent', 'textMessageDetails': {'messageText': final String text}} => text,
      {'type': 'superChatEvent', 'superChatDetails': {'userComment': final String text}} => text,
      _ => null,
    };
    if (raw == null) return;
    final text = _question(raw);
    if (text == null) return;
    _remember(id);
    if (_open.values.where((q) => q.author == author).length >= 2 || _open.values.any((q) => q.text.toLowerCase() == text.toLowerCase())) return;
    if (_open.length >= 100) {
      _overflow++;
      return;
    }
    _open[_nextNumber++] = (id: id, author: author, text: text);
  }

  LiveView _view(LiveContext host) {
    final status = [
      if (_ended) 'Live chat ended' else if (_failures > 0) 'Reconnecting' else if (_open.isEmpty) 'Waiting for questions',
      if (_open.isNotEmpty) '${_open.length} open',
      if (_overflow > 0) '$_overflow skipped while full',
    ];
    LiveRow row(int n) => LiveRow(
      _open[n]!.text,
      userText: true,
      detail: _picked == n ? 'Picked #$n' : '#$n',
      actions: [
        if (_picked == null) LiveAction('pick $n', 'Pick'),
        if (_picked == n) ...[LiveAction('done $n', 'Mark answered'), LiveAction('return $n', 'Return to queue')],
        LiveAction('dismiss $n', 'Dismiss'),
      ],
    );
    final remaining = _due?.difference(host.now) ?? Duration.zero;
    return LiveView(
      status.join(' · '),
      rows: [
        if (_picked case final n?) row(n),
        for (final n in _open.keys)
          if (n != _picked) row(n),
      ],
      next: _ended
          ? const Duration(hours: 1)
          : remaining > Duration.zero
          ? remaining
          : const Duration(seconds: 1),
    );
  }

  @override
  Future<LiveView> act(LiveContext host, String action) async {
    _guard(host);
    _apply('!yt $action');
    return _view(host);
  }

  // Only the host's scoped moderator dispatcher may call this entrypoint.
  @override
  Future<String?> command(LiveContext host, String text) async {
    if (!host.active || _closed) return null;
    return _apply(text);
  }

  String? _apply(String text) {
    final match = _command.firstMatch(text);
    if (match == null) return null;
    final action = match[1];
    final n = int.parse(match[2] ?? '1');
    if (n > 90000000) return null;
    if (action == 'queue') return _list(n);
    if (match[2] == null) return null;
    final item = _open[n];
    if (item == null) return 'Question #$n is no longer open.';
    if (action == 'pick') {
      if (_picked != null && _picked != n) return 'Finish or return #$_picked first.';
      _picked = n;
      return 'YouTube Live · Picked #$n · ${item.text}';
    }
    if (action == 'dismiss') {
      _remove(n);
      return 'Dismissed #$n.';
    }
    if (_picked != n) return 'Pick #$n first.';
    if (action == 'return') {
      _picked = null;
      return 'Returned #$n to the queue.';
    }
    _remove(n);
    return 'Answered #$n.';
  }

  String _list(int start) {
    final waiting = _open.keys.where((n) => n >= start && n != _picked).take(5).toList();
    return [
      'YouTube Live · ${_open.length} open',
      if (_ended) 'Live chat ended',
      if (_picked case final n?) 'Picked #$n · ${_open[n]!.text}',
      for (final n in waiting.take(4)) '#$n · ${_open[n]!.text}',
      if (waiting.length > 4) 'More · !yt queue ${waiting.last}',
      if (waiting.isEmpty && start > 1) 'Start over with !yt queue',
      if (_overflow > 0) 'Skipped while full · $_overflow',
    ].join('\n');
  }
}

final _command = RegExp(r'^!yt (queue|pick|return|done|dismiss)(?: ([1-9]\d{0,7}))?$');
final _prefix = RegExp(r'^(?:q[:：]|!q\s)\s*', caseSensitive: false);
final _spaces = RegExp(r'[\s\p{C}]+', unicode: true);
final _letters = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _links = RegExp(r'(?:[a-z][a-z0-9+.-]*://|www\.)\S+', caseSensitive: false);

/// Treat viewer content as single-line plain text, including in Space replies.
String? _question(String raw) {
  if (raw.length > 1024) return null;
  final clean = raw.replaceAll(_spaces, ' ').trim();
  if (!_prefix.hasMatch(clean) && !clean.contains(RegExp('[?？؟]'))) return null;
  final text = clean
      .replaceFirst(_prefix, '')
      .replaceAll(_links, '[link]')
      .replaceAll('@', '＠')
      .replaceAll(RegExp(r'\.(?=\S)'), '·')
      .replaceAll(RegExp(r':(?=\S)'), '∶')
      .replaceAll(RegExp(r'[*_\x60~<>|\\#]'), ' ')
      .replaceAll(_spaces, ' ')
      .trim();
  if (!_letters.hasMatch(text) || text == '[link]') return null;
  if (text.runes.length <= 200) return text;
  return '${String.fromCharCodes(text.runes.take(199))}…';
}
