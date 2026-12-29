import 'dart:io' show HttpDate;
import 'dart:math' show max;

import 'package:uplink_core/uplink_core.dart' as core;

import '../provider.dart';

/// A public-client user token is enough for Get Users and Get Streams. No
/// Twitch chat, stream key, email or channel management scopes are needed.
class TwitchProvider extends LiveProvider {
  const TwitchProvider();

  @override
  String get id => 'twitch';
  @override
  String get name => 'Twitch';
  @override
  String get publisher => 'matt';
  @override
  String get version => '1.1.0';
  @override
  String get reachTitle => 'Check live status';
  @override
  String get reachDetail => 'Uplink checks the channel directly. An announcement includes a stream link and your voice invite.';
  @override
  String get programHash => 'ec972840f13b1283b25fb79e081c6f8a5304dcfe0d5709e3ed1d20d9bb7025c6';
  @override
  String get instructions =>
      'Post once when the channel goes live. Anyone who sees the invite can join voice. A stream already live can be announced immediately.';
  @override
  LiveAccess get access => LiveAccess.post;
  @override
  List<LiveField> get fields => const [LiveField('channel', 'Twitch channel login'), LiveField('invite', 'Voice hangout link', secret: true)];
  @override
  Set<String> get hosts => const {'api.twitch.tv', 'id.twitch.tv'};

  static final _login = RegExp(r'^[A-Za-z0-9_]{1,25}$');

  @override
  String? validate(Map<String, String> fields) {
    if (!_login.hasMatch(fields['channel']?.trim() ?? '')) {
      return 'Enter the Twitch login without @ or a URL.';
    }
    final link = fields['invite']?.trim() ?? '';
    // The core accepts partial invites when joining by hand. Only share a
    // complete, canonical voice URL, including the original relay if present.
    final room = link.length <= 1024 && link.startsWith('https://uplinkmessenger.com/join/#') ? core.callFromLink(link) : null;
    if (room == null || room.kind != core.SpaceKind.voice || core.callLink(room, core.inviteAddress(link).relay) != link) {
      return 'Copy the full invite link from a voice hangout.';
    }
    return null;
  }

  @override
  LiveSession create() => _TwitchSession(this);
}

class _Expired implements Exception {
  const _Expired();
}

class _TwitchSession extends LiveSession {
  _TwitchSession(this.provider);
  final TwitchProvider provider;
  static const _pace = Duration(minutes: 1);
  static const _unexpected = LiveFailure('Could not confirm the stream on Twitch.', retry: _pace);
  static const _signIn = LiveFailure('Reconnect your Twitch account.');
  static final _identifier = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

  String? _validatedToken, _validatedClient, _login, _broadcaster;
  DateTime? _validatedAt, _resumeAt;
  bool _closed = false;
  Future<LiveView>? _polling;

  @override
  Future<void> close() async {
    _closed = true;
    _validatedToken = null;
  }

  void _check(LiveContext host) {
    if (_closed || !host.active) throw const LiveFailure('Twitch monitoring stopped.');
  }

  void _checkLimit(LiveContext host) {
    final wait = _resumeAt?.difference(host.now);
    if (wait != null && wait > Duration.zero) {
      throw LiveFailure('Waiting for Twitch to allow another check.', retry: wait);
    }
  }

  Duration _delay(LiveContext host) {
    final wait = _resumeAt?.difference(host.now);
    return wait != null && wait > _pace ? wait : _pace;
  }

  Future<Map<String, dynamic>> _read(LiveContext host, Uri uri, String token) async {
    _check(host);
    _checkLimit(host);
    final LiveResponse response;
    try {
      response = await host.getJson(uri, headers: {'Authorization': 'Bearer $token', if (uri.host == 'api.twitch.tv') 'Client-Id': host.clientId});
    } on LiveFailure {
      rethrow;
    } on Exception {
      // Raw HTTP/JSON errors can contain portions of a response or URL.
      throw const LiveFailure('Could not reach Twitch. Trying again later.', retry: _pace);
    }
    _check(host);
    if (response.status == 401) throw const _Expired();
    final headers = response.headers.map((key, value) => MapEntry(key.toLowerCase(), value));
    if (response.status == 429 || headers['ratelimit-remaining'] == '0' || (response.status >= 500 && headers.containsKey('retry-after'))) {
      _resumeAt = host.now.add(_backoff(headers, host.now));
    }
    if (response.status == 429) _checkLimit(host);
    if (response.status != 200) {
      if (response.status == 403) throw _signIn;
      throw LiveFailure('Twitch is unavailable. Trying again later.', retry: _delay(host));
    }
    return response.data;
  }

  static Duration _backoff(Map<String, String> headers, DateTime now) {
    final reset = int.tryParse(headers['ratelimit-reset'] ?? '');
    final after = headers['retry-after'] ?? '';
    int? seconds = int.tryParse(after);
    if (seconds == null && after.isNotEmpty) {
      try {
        seconds = HttpDate.parse(after).difference(now).inSeconds;
      } on Exception {
        // A malformed hint must not trigger a tight retry loop.
      }
    }
    // Ratelimit-Reset is a Unix timestamp. Retry-After is a delay or HTTP date.
    final resetIn = (reset ?? 0) - now.millisecondsSinceEpoch ~/ 1000;
    final delay = max(seconds ?? 0, resetIn);
    return Duration(seconds: delay.clamp(60, 86400) + 1);
  }

  Future<void> _validateToken(LiveContext host, String token) async {
    final age = _validatedAt == null ? null : host.now.difference(_validatedAt!);
    if (_validatedToken == token && _validatedClient == host.clientId && age != null && !age.isNegative && age < const Duration(minutes: 55)) return;
    final result = await _read(host, Uri.https('id.twitch.tv', '/oauth2/validate'), token);
    if (result case {
      'client_id': final String id,
      'user_id': final String userId,
      'login': final String login,
    } when id == host.clientId && userId.isNotEmpty && login.isNotEmpty) {
      _validatedToken = token;
      _validatedClient = id;
      _validatedAt = host.now;
      return;
    }
    throw _signIn;
  }

  Future<Map<String, dynamic>?> _lookup(LiveContext host, String token, String path, Map<String, String> query) async {
    final result = await _read(host, Uri.https('api.twitch.tv', '/helix/$path', query), token);
    return switch (result['data']) {
      [] => null,
      [final Map<String, dynamic> row] => row,
      _ => throw _unexpected,
    };
  }

  Future<String?> _streamId(LiveContext host, String token, String channel) async {
    await _validateToken(host, token);
    // Resolve once to distinguish a missing channel from an offline one.
    if (_login != channel) {
      final user = await _lookup(host, token, 'users', {'login': channel});
      if (user == null) throw const LiveFailure('Check the Twitch channel login.');
      final id = user['id'];
      if (user['login'] != channel || id is! String || !_identifier.hasMatch(id)) throw _unexpected;
      _login = channel;
      _broadcaster = id;
    }
    final stream = await _lookup(host, token, 'streams', {'user_id': _broadcaster!});
    if (stream == null) return null;
    final id = stream['id'];
    if (stream['user_login'] != channel || stream['user_id'] != _broadcaster || stream['type'] != 'live' || id is! String || !_identifier.hasMatch(id)) {
      throw _unexpected;
    }
    return id;
  }

  @override
  Future<LiveView> poll(LiveContext host) => _polling ??= _poll(host).whenComplete(() => _polling = null);

  Future<LiveView> _poll(LiveContext host) async {
    _check(host);
    _checkLimit(host);
    final channel = host.field('channel').trim();
    final invite = host.field('invite').trim();
    final error = provider.validate({'channel': channel, 'invite': invite});
    if (error != null) throw LiveFailure(error);
    if (host.clientId.isEmpty) throw _signIn;
    final login = channel.toLowerCase();
    for (final refresh in [false, true]) {
      _check(host);
      final token = await host.token(refresh: refresh);
      if (token.isEmpty) throw _signIn;
      final String? stream;
      try {
        stream = await _streamId(host, token, login);
      } on _Expired {
        _validatedToken = null;
        if (refresh) throw _signIn;
        continue;
      }
      _check(host);
      if (stream == null) return LiveView('Channel offline', next: _delay(host));
      if (host.field('channel').trim() != channel || host.field('invite').trim() != invite) {
        throw const LiveFailure('Twitch settings changed.');
      }
      // The host reserves the broadcast ID before delivery. Never forward a
      // stream title or other untrusted text from Twitch into the Space.
      final outcome = await host.postOnce(stream, 'Live now · https://www.twitch.tv/$login\nJoin voice $invite');
      _check(host);
      final status = switch (outcome) {
        PostResult.sent => 'Live · Announcement sent',
        PostResult.duplicate => 'Live · Already announced',
        PostResult.uncertain => 'Delivery uncertain. Check the Space before posting again.',
      };
      return LiveView(status, next: _delay(host));
    }
    throw _signIn;
  }
}
