/// A trusted, compiled source of public progress. Portable tools never choose
/// URLs, get the roster, execute code or receive a posting credential.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

typedef Reading = ({Map<String, int> levels, Map<String, int> xp, int? total, Map<String, int> activities});
typedef Gain = ({String skill, int from, int to});

abstract interface class ProgressProvider {
  String get id;
  String get name;
  String get service;
  String get publisher;
  String get version;
  String get programHash;
  String? key(String name);
  Future<Reading?> read(String name);
  Map<String, Object> card(String name, Reading current, List<Gain> gains, DateTime checked);
}

class RateLimited implements Exception {
  const RateLimited(this.retry);
  final Duration retry;
}

/// Only compiled providers construct these requests. No credentials, redirects
/// or unbounded downloads. A missing public profile is distinct from an outage.
Future<Map<String, dynamic>?> publicStats(Uri uri) async {
  if (uri.scheme != 'https' || uri.userInfo.isNotEmpty) throw const FormatException();
  const timeout = Duration(seconds: 10);
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..userAgent = 'UplinkProgress/1.2 (https://github.com/UplinkMessenger/team-plugins/issues)';
  Future<Map<String, dynamic>?> get() async {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close();
    if (response.statusCode == 429 || response.statusCode == 503) {
      final value = response.headers.value('retry-after') ?? '';
      int? seconds = int.tryParse(value);
      if (seconds == null) {
        try {
          seconds = HttpDate.parse(value).difference(DateTime.now()).inSeconds;
        } catch (_) {}
      }
      throw RateLimited(Duration(seconds: (seconds ?? 60).clamp(60, 86400)));
    }
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) throw const HttpException('Stats unavailable');
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 256 * 1024) throw const FormatException();
      bytes.addAll(chunk);
    }
    return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  }

  try {
    return await get().timeout(timeout);
  } finally {
    client.close(force: true);
  }
}
