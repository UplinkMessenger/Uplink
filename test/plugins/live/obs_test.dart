import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/live/provider.dart';
import 'package:ghost_messaging/plugins/live/providers/obs.dart';
import 'package:uplink_plugin_kit/sdk.dart';

// Synthetic test vector from the OBS WebSocket v5 authentication example.
const _password = 'supersecretpassword';
const _authentication = {'challenge': '+IxH4CnCiqpX1rM9scsNynZzbOe4KhDeYcTNS3PDaeY=', 'salt': 'lM1GncleQOaCu9lT1yeUZhFYnqhsLLP1G5lAGo3ixaI='};

class _Host implements LiveContext {
  _Host(this.port);
  final int port;
  final alerts = <String>[];
  @override
  bool active = true;
  @override
  String field(String key) => switch (key) {
    'port' => '$port',
    'password' => _password,
    _ => throw StateError('Unexpected OBS field'),
  };
  @override
  void alert(String message) => alerts.add(message);
  @override
  DateTime get now => DateTime.utc(2026);
  @override
  String get clientId => throw UnsupportedError('No client ID');
  @override
  Future<String> token({bool refresh = false}) => throw UnsupportedError('No token');
  @override
  Future<LiveResponse> getJson(Uri url, {Map<String, String> headers = const {}}) => throw UnsupportedError('No HTTP API');
  @override
  Future<PostResult> postOnce(String event, String text) => throw UnsupportedError('No messages');
}

enum _Reply { normal, wrongId, malformed, unavailable, rejected, unauthenticated, silent, redirect, stall }

/// Every test uses an ephemeral server. The real OBS port is never contacted.
class _Obs {
  late final HttpServer server;
  late final _Host host;
  final sockets = <WebSocket>[];
  final sent = <Map<String, dynamic>>[];
  final waiting = Completer<void>();
  final stopped = Completer<void>();
  var reply = _Reply.normal;
  bool live = false, reconnecting = false;
  int elapsed = 0, requests = 0;

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    host = _Host(server.port);
    server.listen(_accept);
  }

  Future<void> _accept(HttpRequest request) async {
    requests++;
    if (reply == _Reply.redirect) {
      await request.response.redirect(Uri.parse('/another'));
      return;
    }
    final socket = await WebSocketTransformer.upgrade(request);
    sockets.add(socket);
    void send(int op, Map<String, Object> data) => socket.add(jsonEncode({'op': op, 'd': data}));
    if (reply == _Reply.silent) {
      waiting.complete();
    } else {
      send(0, {'rpcVersion': 1, if (reply != _Reply.unauthenticated) 'authentication': _authentication});
    }
    await for (final message in socket) {
      final frame = jsonDecode(message as String) as Map<String, dynamic>;
      sent.add(frame);
      if (frame['op'] == 1) {
        if (reply == _Reply.rejected) {
          await socket.close(4009, 'private reason');
          break;
        }
        send(2, {'negotiatedRpcVersion': 1});
      } else if (reply == _Reply.stall) {
        waiting.complete();
      } else if (reply == _Reply.malformed) {
        socket.add('private text');
      } else {
        send(7, {
          'requestType': 'GetStreamStatus',
          'requestId': reply == _Reply.wrongId ? 'stale' : frame['d']['requestId'] as String,
          'requestStatus': {'result': reply != _Reply.unavailable, 'comment': 'private error'},
          'responseData': {'outputActive': live, 'outputReconnecting': reconnecting, 'outputDuration': elapsed},
        });
      }
    }
    if (!stopped.isCompleted) stopped.complete();
  }

  Future<void> close() async {
    await server.close(force: true);
    for (final socket in sockets) {
      await socket.close();
    }
  }
}

void main() {
  const provider = ObsProvider();

  test('reviewed OBS fixture selects the local desktop provider and has no credential inputs', () {
    final bytes = File('test/fixtures/live/obs.uplinkplugin').readAsBytesSync();
    final result = parsePack(bytes, appVersion: '0.17.2', submission: true);
    expect(result.ok, isTrue);
    expect(result.sha256, provider.programHash);
    final pack = result.pack!;
    expect((pack.id, pack.name, pack.developer, pack.version), (provider.id, provider.name, provider.publisher, provider.version));
    expect(pack.tool!.inputs, isEmpty);
    expect(provider.access, LiveAccess.local);
    expect(provider.desktopOnly, isTrue);
    expect(provider.hosts, isEmpty);
    expect(provider.fields.singleWhere((f) => f.key == 'port').initial, '4455');
    expect(provider.fields.singleWhere((f) => f.key == 'password').secret, isTrue);
    for (final input in ['', '0', '-1', '65536', '4455/path', '4455@example.com', ' 4455', '1.5']) {
      expect(provider.validate({'port': input, 'password': _password}), isNotNull);
    }
    expect(provider.validate({'port': '4455', 'password': ' '}), isNotNull);
    expect(provider.validate({'port': '4455', 'password': _password}), isNull);
  });

  group('local OBS WebSocket', () {
    late _Obs obs;
    late LiveSession session;
    Future<LiveView> poll() => session.poll(obs.host);
    setUp(() async {
      obs = _Obs();
      await obs.start();
      session = provider.create();
    });
    tearDown(() async {
      await session.close();
      await obs.close();
    });

    test('authentication, sequential status reads and one private reminder per stream', () async {
      expect((await poll()).status, 'Idle');
      expect(obs.host.alerts, isEmpty);
      expect(obs.sent, [
        {
          'op': 1,
          'd': {'rpcVersion': 1, 'eventSubscriptions': 0, 'authentication': '1Ct943GAT+6YQUUX47Ia/ncufilbe6+oD6lY+5kaCu4='},
        },
        {
          'op': 6,
          'd': {'requestType': 'GetStreamStatus', 'requestId': '1'},
        },
      ]);
      obs.live = true;
      obs.elapsed = 5025000;
      final live = await poll();
      expect(live.status, 'Live · 01:23:45');
      expect(live.next, const Duration(seconds: 2));
      expect(live.actions.single.id, 'acknowledge');
      expect(obs.host.alerts.single, contains('Silence notifications'));
      expect((await session.act(obs.host, 'acknowledge')).actions, isEmpty);
      expect((await poll()).rows.single.title, contains('dismissed'));
      obs.live = false;
      obs.reconnecting = true;
      expect((await poll()).status, 'Reconnecting');
      obs.reconnecting = false;
      obs.live = true;
      expect((await poll()).actions, isEmpty);
      expect(obs.host.alerts, hasLength(1));
      obs.live = false;
      expect((await poll()).status, 'Idle');
      expect((await poll()).rows.single.title, 'Stream stopped');
      obs.live = true;
      expect((await poll()).actions.single.id, 'acknowledge');
      expect(obs.host.alerts, hasLength(2));
      expect(obs.sockets, hasLength(1));
      expect(obs.sent.skip(1).every((m) => m['op'] == 6 && m['d']['requestType'] == 'GetStreamStatus'), isTrue);
      expect(jsonEncode(obs.sent), isNot(contains(_password)));
    });

    test('a stale or malformed reply is unknown and a retry never repeats the live alert', () async {
      obs.live = true;
      expect((await poll()).status, startsWith('Live'));
      for (final bad in [_Reply.wrongId, _Reply.malformed, _Reply.unavailable]) {
        obs.reply = bad;
        final unknown = await poll();
        expect(unknown.status, 'Unknown');
        expect(unknown.actions.single.id, 'retry');
        expect(unknown.next, const Duration(seconds: 5));
        expect(unknown.rows.single.detail, isNot(contains('private')));
        obs.reply = _Reply.normal;
        expect((await session.act(obs.host, 'retry')).status, startsWith('Live'));
      }
      expect(obs.host.alerts, hasLength(1));
    });

    test('bad credentials and disabled authentication never send a status request', () async {
      obs.reply = _Reply.rejected;
      await expectLater(poll(), throwsA(isA<LiveFailure>().having((e) => e.message, 'message', 'OBS rejected the WebSocket password.')));
      obs.reply = _Reply.unauthenticated;
      await expectLater(poll(), throwsA(isA<LiveFailure>().having((e) => e.message, 'message', contains('Enable authentication'))));
      expect(obs.sent.single['op'], 1);
      expect(obs.host.alerts, isEmpty);
    });

    test('redirects are refused even to a second path on the same port', () async {
      obs.reply = _Reply.redirect;
      await expectLater(poll(), throwsA(isA<LiveFailure>()));
      expect(obs.requests, 1);
      expect(obs.sent, isEmpty);
    });

    test('a stalled handshake is closed and the next scheduled poll can recover', () async {
      session = const ObsProvider(timeout: Duration(milliseconds: 300)).create();
      obs.reply = _Reply.silent;
      expect((await poll()).status, 'Unknown');
      await obs.stopped.future.timeout(const Duration(seconds: 2));
      obs.reply = _Reply.normal;
      expect((await poll()).status, 'Idle');
    });

    test('revocation before Hello prevents credentials or any other frame from leaving', () async {
      obs.reply = _Reply.silent;
      final pending = poll();
      await obs.waiting.future.timeout(const Duration(seconds: 2));
      obs.host.active = false;
      obs.sockets.single.add(
        jsonEncode({
          'op': 0,
          'd': {'rpcVersion': 1, 'authentication': _authentication},
        }),
      );
      expect((await pending).status, 'Disconnected');
      await obs.stopped.future.timeout(const Duration(seconds: 2));
      expect(obs.sent, isEmpty);
      expect(obs.host.alerts, isEmpty);
    });

    test('disabled sessions do not connect or handle commands', () async {
      obs.host.active = false;
      expect((await poll()).status, 'Disconnected');
      expect((await session.act(obs.host, 'retry')).status, 'Disconnected');
      expect(await session.command(obs.host, '!obs'), isNull);
      expect(obs.requests, 0);
    });

    test('concurrent reads share a request and disconnect cancels it without a late alert', () async {
      obs.reply = _Reply.stall;
      final one = poll();
      final two = poll();
      await obs.waiting.future.timeout(const Duration(seconds: 2));
      expect(obs.sent, hasLength(2));
      obs.host.active = false;
      await session.close();
      expect((await one).status, 'Disconnected');
      expect((await two).status, 'Disconnected');
      await obs.stopped.future.timeout(const Duration(seconds: 2));
      expect((await poll()).status, 'Disconnected');
      expect(obs.requests, 1);
      expect(obs.host.alerts, isEmpty);
    });
  });
}
