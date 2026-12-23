import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/api/remote.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/link/relay_socket.dart';
import 'package:ghost_messaging/net/carrier.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/tunnel/circle_hop.dart';
import 'package:ghost_messaging/net/tunnel/hop_bridge.dart';
import 'package:ghost_messaging/net/tunnel/socks.dart';
import 'package:ghost_messaging/relay_host/hub_manage_link.dart';
import 'package:ghost_messaging/relay_host/manage.dart';
import 'package:ghost_messaging/relay_host/remote_relay.dart';

/// Deterministic regression tests proving late-completing WebSockets after timeout or close are closed on both client
/// and server sides (and late errors never leak unhandled zone exceptions), and that HubManageLink cleans up extra
/// HubCarriers on connect timeout without busy-polling.
void main() {
  tearDown(() async {
    RelaySocket.dial = null;
    ApiRemote.relayOverride = null;
    ApiRemote.connectTimeout = const Duration(seconds: 15);
    await ApiRemote.instance.apply(AppState()..set('api_remote', 'off'));
  });

  /// Starts a loopback HTTP server that delays WebSocket upgrade until [release] completes, recording server-side
  /// messages received and completing [serverClosed] once the upgraded socket closes on the server side.
  Future<({HttpServer server, int port, Completer<void> upgraded, Completer<void> serverClosed, List<Object?> heard})>
      delayedWsServer(Completer<void> release) async {
    final upgraded = Completer<void>();
    final serverClosed = Completer<void>();
    final heard = <Object?>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      await release.future;
      final ws = await WebSocketTransformer.upgrade(req);
      if (!upgraded.isCompleted) upgraded.complete();
      ws.listen(
        heard.add,
        onDone: () {
          if (!serverClosed.isCompleted) serverClosed.complete();
        },
        onError: (_) {
          if (!serverClosed.isCompleted) serverClosed.complete();
        },
      );
    });
    return (server: server, port: server.port, upgraded: upgraded, serverClosed: serverClosed, heard: heard);
  }

  group('RelaySocket late-completion close guarantees', () {
    test('late-completing WebSocket after connect timeout is closed on both client and server sides', () async {
      final release = Completer<void>();
      final srv = await delayedWsServer(release);
      addTearDown(() => srv.server.close(force: true));

      final clientClosed = Completer<void>();
      WebSocket? lateClientWs;
      RelaySocket.dial = (url) async {
        final ws = await WebSocket.connect(url, compression: CompressionOptions.compressionOff);
        lateClientWs = ws;
        unawaited(ws.done.then((_) {
          if (!clientClosed.isCompleted) clientClosed.complete();
        }));
        return ws;
      };

      final sock = RelaySocket(url: 'ws://127.0.0.1:${srv.port}/relay/chan', token: 'tok');
      await sock.connect(timeout: const Duration(milliseconds: 80));
      expect(sock.closed, isTrue);

      // Now let the server finish the WebSocket upgrade after the client already timed out.
      release.complete();
      await srv.upgraded.future.timeout(const Duration(seconds: 5));
      await clientClosed.future.timeout(const Duration(seconds: 5), onTimeout: () => fail('late client WebSocket was left open'));
      await srv.serverClosed.future.timeout(const Duration(seconds: 5), onTimeout: () => fail('late server WebSocket was left open'));
      expect(lateClientWs, isNotNull);
      expect(srv.heard, isEmpty, reason: 'timed-out socket must never send auth');
    });

    test('late-failing dial after connect timeout does not leak an unhandled zone error', () async {
      final errors = <Object>[];

      await runZonedGuarded(() async {
        final dialCompleter = Completer<WebSocket>();
        RelaySocket.dial = (_) => dialCompleter.future;
        final sock = RelaySocket(url: 'ws://127.0.0.1:1/relay/chan', token: 'tok');
        await sock.connect(timeout: const Duration(milliseconds: 50));
        expect(sock.closed, isTrue);
        dialCompleter.completeError(const SocketException('late failure'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }, (e, _) => errors.add(e));

      expect(errors, isEmpty, reason: 'late dial errors must be swallowed: $errors');
    });

    test('closing RelaySocket mid-dial aborts wait immediately and closes late WebSocket on both sides', () async {
      final release = Completer<void>();
      final srv = await delayedWsServer(release);
      addTearDown(() => srv.server.close(force: true));

      final clientClosed = Completer<void>();
      RelaySocket.dial = (url) async {
        final ws = await WebSocket.connect(url, compression: CompressionOptions.compressionOff);
        unawaited(ws.done.then((_) {
          if (!clientClosed.isCompleted) clientClosed.complete();
        }));
        return ws;
      };

      final sock = RelaySocket(url: 'ws://127.0.0.1:${srv.port}/relay/chan', token: 'tok');
      final sw = Stopwatch()..start();
      final connecting = sock.connect(timeout: const Duration(seconds: 10));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await sock.close();
      await connecting.timeout(const Duration(seconds: 2));
      sw.stop();
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)), reason: 'close() must abort connect() without waiting for full timeout');

      release.complete();
      await srv.upgraded.future.timeout(const Duration(seconds: 5));
      await clientClosed.future.timeout(const Duration(seconds: 5));
      await srv.serverClosed.future.timeout(const Duration(seconds: 5));
      expect(srv.heard, isEmpty);
    });
  });

  group('ApiRemote late-completion close guarantees', () {
    test('late-completing WebSocket after connectTimeout is closed on the server side', () async {
      final release = Completer<void>();
      final srv = await delayedWsServer(release);
      addTearDown(() => srv.server.close(force: true));

      ApiRemote.connectTimeout = const Duration(milliseconds: 80);
      ApiRemote.relayOverride = 'ws://127.0.0.1:${srv.port}/relay';
      await ApiRemote.instance.apply(AppState()..set('api_remote', 'on'));

      // Wait until the dial times out and transitions to retry state.
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (!ApiRemote.instance.state.value.startsWith('Not connected') && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(ApiRemote.instance.state.value, startsWith('Not connected'));

      // Turn off so the retry timer won't dial again, then release the stale upgrade.
      await ApiRemote.instance.apply(AppState()..set('api_remote', 'off'));
      release.complete();
      await srv.upgraded.future.timeout(const Duration(seconds: 5));
      await srv.serverClosed.future.timeout(const Duration(seconds: 5), onTimeout: () => fail('late ApiRemote WebSocket was left open'));
      expect(srv.heard, isEmpty, reason: 'timed-out ApiRemote socket must never send auth');
    });

    test('turning ApiRemote off mid-dial closes late-completing WebSocket without sending auth', () async {
      final release = Completer<void>();
      final srv = await delayedWsServer(release);
      addTearDown(() => srv.server.close(force: true));

      ApiRemote.connectTimeout = const Duration(seconds: 10);
      ApiRemote.relayOverride = 'ws://127.0.0.1:${srv.port}/relay';
      await ApiRemote.instance.apply(AppState()..set('api_remote', 'on'));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await ApiRemote.instance.apply(AppState()..set('api_remote', 'off'));
      expect(ApiRemote.instance.state.value, 'off');

      release.complete();
      await srv.upgraded.future.timeout(const Duration(seconds: 5));
      await srv.serverClosed.future.timeout(const Duration(seconds: 5), onTimeout: () => fail('aborted ApiRemote WebSocket was left open'));
      expect(srv.heard, isEmpty);
    });
  });

  group('HopBridge late-completion close guarantees', () {
    test('late-completing WebSocket after dialTimeout is closed on both client and server sides', () async {
      final release = Completer<void>();
      final srv = await delayedWsServer(release);
      addTearDown(() => srv.server.close(force: true));

      final clientClosed = Completer<void>();
      final bridge = await HopBridge.open(
        '127.0.0.1:${srv.port}',
        plain: true,
        dialTimeout: const Duration(milliseconds: 80),
        dial: (uri) async {
          final ws = await WebSocket.connect(uri.toString(), compression: CompressionOptions.compressionOff);
          unawaited(ws.done.then((_) {
            if (!clientClosed.isCompleted) clientClosed.complete();
          }));
          return ws;
        },
      );
      addTearDown(bridge.close);

      await expectLater(
        socksConnect(bridge.port, 'relay.test', 443),
        throwsA(isA<SocksError>().having((e) => e.code, 'code', 4)),
      );
      expect(bridge.problem, 'That relay didn\'t answer in time.');

      release.complete();
      await srv.upgraded.future.timeout(const Duration(seconds: 5));
      await clientClosed.future.timeout(const Duration(seconds: 5), onTimeout: () => fail('late HopBridge client WebSocket was left open'));
      await srv.serverClosed.future.timeout(const Duration(seconds: 5), onTimeout: () => fail('late HopBridge server WebSocket was left open'));
    });

    test('closing HopBridge mid-dial closes late WebSocket and swallows late errors', () async {
      final release = Completer<void>();
      final srv = await delayedWsServer(release);
      addTearDown(() => srv.server.close(force: true));

      final clientClosed = Completer<void>();
      final dialStarted = Completer<void>();
      final bridge = await HopBridge.open(
        '127.0.0.1:${srv.port}',
        plain: true,
        dialTimeout: const Duration(seconds: 10),
        dial: (uri) async {
          if (!dialStarted.isCompleted) dialStarted.complete();
          final ws = await WebSocket.connect(uri.toString(), compression: CompressionOptions.compressionOff);
          unawaited(ws.done.then((_) {
            if (!clientClosed.isCompleted) clientClosed.complete();
          }));
          return ws;
        },
      );

      final socksFuture = expectLater(socksConnect(bridge.port, 'relay.test', 443), throwsA(anything));
      await dialStarted.future.timeout(const Duration(seconds: 5));
      await bridge.close();
      await socksFuture;

      release.complete();
      await srv.upgraded.future.timeout(const Duration(seconds: 5));
      await clientClosed.future.timeout(const Duration(seconds: 5));
      await srv.serverClosed.future.timeout(const Duration(seconds: 5));

      // Also verify late errors after timeout are swallowed without unhandled zone exceptions.
      final errors = <Object>[];
      await runZonedGuarded(() async {
        final lateFail = Completer<WebSocket>();
        final b2 = await HopBridge.open(
          '127.0.0.1:1',
          plain: true,
          dialTimeout: const Duration(milliseconds: 50),
          dial: (_) => lateFail.future,
        );
        addTearDown(b2.close);
        await expectLater(socksConnect(b2.port, 'relay.test', 443), throwsA(isA<SocksError>()));
        lateFail.completeError(const SocketException('late hop error'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }, (e, _) => errors.add(e));
      expect(errors, isEmpty);
    });
  });

  group('CircleHopBridge late-completion close guarantees', () {
    test('late-completing WebSocket after dialTimeout is closed on both client and server sides', () async {
      final release = Completer<void>();
      final srv = await delayedWsServer(release);
      addTearDown(() => srv.server.close(force: true));

      final clientClosed = Completer<void>();
      final hop = Uri.parse('ws://127.0.0.1:${srv.port}/hop?relay=${'a' * 32}');
      final bridge = await CircleHopBridge.open(
        hop,
        dialTimeout: const Duration(milliseconds: 80),
        dial: (uri) async {
          final ws = await WebSocket.connect(uri.toString(), compression: CompressionOptions.compressionOff);
          unawaited(ws.done.then((_) {
            if (!clientClosed.isCompleted) clientClosed.complete();
          }));
          return ws;
        },
      );
      addTearDown(bridge.close);

      final s = await Socket.connect(InternetAddress.loopbackIPv4, bridge.hub.port);
      final appClosed = Completer<void>();
      s.listen((_) {}, onDone: () {
        if (!appClosed.isCompleted) appClosed.complete();
      }, onError: (_) {
        if (!appClosed.isCompleted) appClosed.complete();
      });
      await appClosed.future.timeout(const Duration(seconds: 5));
      s.destroy();

      release.complete();
      await srv.upgraded.future.timeout(const Duration(seconds: 5));
      await clientClosed.future.timeout(const Duration(seconds: 5), onTimeout: () => fail('late CircleHopBridge client WebSocket was left open'));
      await srv.serverClosed.future.timeout(const Duration(seconds: 5), onTimeout: () => fail('late CircleHopBridge server WebSocket was left open'));
    });

    test('closing CircleHopBridge mid-dial closes late WebSocket and swallows late errors', () async {
      final release = Completer<void>();
      final srv = await delayedWsServer(release);
      addTearDown(() => srv.server.close(force: true));

      final clientClosed = Completer<void>();
      final dialStarted = Completer<void>();
      final hop = Uri.parse('ws://127.0.0.1:${srv.port}/hop?relay=${'b' * 32}');
      final bridge = await CircleHopBridge.open(
        hop,
        dialTimeout: const Duration(seconds: 10),
        dial: (uri) async {
          if (!dialStarted.isCompleted) dialStarted.complete();
          final ws = await WebSocket.connect(uri.toString(), compression: CompressionOptions.compressionOff);
          unawaited(ws.done.then((_) {
            if (!clientClosed.isCompleted) clientClosed.complete();
          }));
          return ws;
        },
      );

      final s = await Socket.connect(InternetAddress.loopbackIPv4, bridge.hub.port);
      addTearDown(s.destroy);
      await dialStarted.future.timeout(const Duration(seconds: 5));
      await bridge.close();

      release.complete();
      await srv.upgraded.future.timeout(const Duration(seconds: 5));
      await clientClosed.future.timeout(const Duration(seconds: 5));
      await srv.serverClosed.future.timeout(const Duration(seconds: 5));

      final errors = <Object>[];
      await runZonedGuarded(() async {
        final lateFail = Completer<WebSocket>();
        final b2 = await CircleHopBridge.open(
          hop,
          dialTimeout: const Duration(milliseconds: 50),
          dial: (_) => lateFail.future,
        );
        addTearDown(b2.close);
        final c = await Socket.connect(InternetAddress.loopbackIPv4, b2.hub.port);
        final done = Completer<void>();
        c.listen((_) {}, onDone: () {
          if (!done.isCompleted) done.complete();
        }, onError: (_) {
          if (!done.isCompleted) done.complete();
        });
        await done.future.timeout(const Duration(seconds: 5));
        c.destroy();
        lateFail.completeError(const SocketException('late circle hop error'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }, (e, _) => errors.add(e));
      expect(errors, isEmpty);
    });
  });

  group('HubManageLink timeout cleanup and event-driven connect wait', () {
    test('stops and removes leaked HubCarrier when another official relay times out', () async {
      final signer = KeysSigner(NetKeys.generate());
      final own = _StubHub('wss://own.example/hub', signer);
      final created = <_StubHub>[];
      final link = HubManageLink(
        own: () => own,
        signer: () => signer,
        wait: const Duration(seconds: 1),
        connectWait: const Duration(milliseconds: 80),
        makeHub: (url, s) {
          final h = _StubHub(url, s, reachUpAfter: null);
          created.add(h);
          return h;
        },
      );
      addTearDown(link.close);
      addTearDown(own.dispose);

      await expectLater(
        link.manage('a' * 32, ManageOp.stats, const {}, 'wss://other.example/hub'),
        throwsA(isA<RelayManageError>().having((e) => e.message, 'message', RemoteRelay.unreached)),
      );
      expect(created, hasLength(1));
      expect(created.single.starts, 1);
      expect(created.single.stops, 1, reason: 'timed-out HubCarrier must be stopped instead of reconnecting forever');
      expect(link.otherCount, 0, reason: 'timed-out HubCarrier must be evicted from _others');
    });

    test('wakes immediately on HubCarrier.state notification without 100ms polling lag', () async {
      // On a clock of its own, which only moves when told: a busy machine makes no difference to it.
      final clock = FakeAsync();
      // What is ready to go on does, and no time passes. A subscription's cancel ends outside the clock's zone.
      Future<void> settle() async {
        for (var i = 0; i < 10; i++) {
          clock.flushMicrotasks();
          await Future<void>.delayed(Duration.zero);
        }
      }

      const reached = Duration(milliseconds: 15);
      final signer = KeysSigner(NetKeys.generate());
      final relayKeys = NetKeys.generate();
      final own = _StubHub('wss://own.example/hub', signer);
      final created = <_StubHub>[];
      final link = HubManageLink(
        own: () => own,
        signer: () => signer,
        wait: const Duration(seconds: 2),
        connectWait: const Duration(seconds: 2),
        makeHub: (url, s) {
          final h = _StubHub(
            url,
            s,
            reachUpAfter: reached,
            answerWith: (req) => ManageAnswer.make(relayKeys, req, body: {'ok': true}),
          );
          created.add(h);
          return h;
        },
      );
      addTearDown(() async {
        for (final h in [...created, own]) {
          await h.dispose();
        }
      });

      Map<String, Object?>? res;
      clock.run((_) => unawaited(link.manage(relayKeys.id, ManageOp.stats, const {}, 'wss://other.example/hub').then((r) => res = r)));
      await settle();
      clock.elapse(reached - const Duration(milliseconds: 1));
      await settle();
      expect(created.single.starts, 1);
      expect(res, isNull, reason: 'the relay is not reached yet');
      clock.elapse(const Duration(milliseconds: 1));
      await settle();
      expect(res, {'ok': true}, reason: 'event-driven listener should wake as the relay is reached, not at a poll tick');
      expect(link.otherCount, 1);
      await link.close();
      expect(link.otherCount, 0);
      expect(created.single.stops, 1);
      expect(clock.pendingTimers, isEmpty, reason: 'nothing is left waiting');
    });
  });
}

class _StubHub extends HubCarrier {
  _StubHub(
    String url,
    NetSigner signer, {
    this.reachUpAfter,
    this.answerWith,
  }) : super(url: url, signer: signer);

  final Duration? reachUpAfter;
  final Map<String, Object?> Function(Map<String, Object?> req)? answerWith;
  final _heard = StreamController<Map<String, dynamic>>.broadcast();
  Timer? _upTimer;
  int starts = 0;
  int stops = 0;

  @override
  Stream<Map<String, dynamic>> get handles => _heard.stream;

  @override
  Future<void> start() async {
    starts++;
    state.value = CarrierState.connecting;
    final delay = reachUpAfter;
    if (delay != null) {
      _upTimer?.cancel();
      _upTimer = Timer(delay, () => state.value = CarrierState.up);
    }
  }

  @override
  Future<void> stop() async {
    stops++;
    _upTimer?.cancel();
    _upTimer = null;
    state.value = CarrierState.off;
  }

  @override
  bool sayHandles(Map<String, Object?> what) {
    if (state.value != CarrierState.up) return false;
    final req = (what['m'] as Map).cast<String, Object?>();
    final maker = answerWith;
    if (maker != null) {
      scheduleMicrotask(() => _heard.add({'dir': 'relay-manage', 'relay': what['relay'], 'a': maker(req)}));
    }
    return true;
  }

  Future<void> dispose() async {
    _upTimer?.cancel();
    await _heard.close();
  }
}
