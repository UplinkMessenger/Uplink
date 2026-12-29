/// Local evaluation server. Never exposed on a public interface. The app does
/// not connect to it. There is no plugin upload API or arbitrary URL input.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ghost_messaging/plugins/progress/old_school.dart';
import 'package:ghost_messaging/plugins/progress/provider.dart';
import 'progress_feed.dart';

const _providers = <ProgressProvider>[OldSchoolHiscores()];

Future<HttpServer> serveFeed(ProgressFeed feed, String token) async {
  if (!RegExp(r'^[a-zA-Z0-9_-]{43,128}$').hasMatch(token)) throw const FormatException('Invalid feed credential.');
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.idleTimeout = const Duration(seconds: 10);
  server.listen((request) async {
    final response = request.response;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.persistentConnection = false;
    final uri = request.uri;
    try {
      final auth = request.headers[HttpHeaders.authorizationHeader];
      if (auth == null || auth.length != 1 || auth.single != 'Bearer $token') {
        response.statusCode = HttpStatus.unauthorized;
      } else if (feed.failed) {
        response.statusCode = HttpStatus.serviceUnavailable;
      } else if (uri.toString() == '/v1/events' && request.method == 'GET') {
        response.headers.contentType = ContentType.json;
        response.write(feed.events);
      } else if (request.method == 'DELETE' && RegExp(r'^/v1/events/[1-9][0-9]{0,15}$').hasMatch(uri.toString())) {
        final ok = feed.acknowledge(int.parse(uri.pathSegments.last));
        response.statusCode = ok ? HttpStatus.noContent : HttpStatus.conflict;
      } else {
        response.statusCode = HttpStatus.notFound;
      }
    } on FileSystemException {
      response.statusCode = HttpStatus.serviceUnavailable;
    } finally {
      try {
        await response.close();
      } on IOException {
        // A disconnected client can read its unacknowledged events again.
      }
    }
  });
  return server;
}

Future<void> main(List<String> args) async {
  final token = Platform.environment['UPLINK_BOT_FEED_TOKEN'] ?? '';
  if (args.length != 1 || !RegExp(r'^[a-zA-Z0-9_-]{43,128}$').hasMatch(token)) {
    stderr.writeln('Set UPLINK_BOT_FEED_TOKEN and pass a private job directory containing job.json.');
    exitCode = 64;
    return;
  }
  final dir = Directory(args.single).absolute;
  final config = jsonDecode(await File.fromUri(dir.uri.resolve('job.json')).readAsString()) as Map;
  final provider = _providers.singleWhere((p) => p.id == config['provider']);
  final writer = await File.fromUri(dir.uri.resolve('writer.lock')).open(mode: FileMode.append);
  try {
    await writer.lock(FileLock.exclusive);
    final feed = await ProgressFeed.open(
      state: File.fromUri(dir.uri.resolve('progress.json')),
      provider: provider,
      players: List<String>.from(config['players'] as List),
    );
    final server = await serveFeed(feed, token);
    stdout.writeln('Private pilot listening on http://127.0.0.1:${server.port}');
    try {
      while (!feed.failed) {
        await feed.poll();
        await Future<void>.delayed(const Duration(seconds: 10));
      }
      throw StateError('Storage failed. Check job directory before restarting.');
    } finally {
      feed.close();
      await server.close(force: true);
    }
  } finally {
    await writer.close();
  }
}
