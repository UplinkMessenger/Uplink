@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/wallet/rpc.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:web/web.dart' as web;

@JS('window.fetch')
external JSFunction get _fetch;
@JS('window.fetch')
external set _fetch(JSFunction value);

@JS()
extension type _Source._(JSObject _) implements JSObject {
  external factory _Source({required JSFunction start, required JSFunction cancel});
}

void main() {
  test('a chain lookup cannot leave the page directly, but the local relay can answer', () async {
    final original = _fetch, hub = ChainRpc.relayHub;
    addTearDown(() {
      _fetch = original;
      ChainRpc.relayHub = hub;
    });
    final calls = <Uri>[];
    final headers = web.Headers()..set('x-relay-pass', 'test');
    var response = Uint8List.fromList([1, 2, 3]);
    _fetch = ((JSString url, web.RequestInit init) {
      calls.add(Uri.parse(url.toDart));
      expect(init.method, 'POST');
      expect(utf8.decode((init.body as JSUint8Array).toDart), '{"test":1}');
      return Future.value(web.Response(response.toJS, web.ResponseInit(status: 202, headers: headers))).toJS;
    }).toJS;
    final server = Uri.parse('https://chain.invalid/rpc');
    const body = '{"test":1}';
    ChainRpc.relayHub = () => Uri.base.replace(scheme: Uri.base.scheme == 'https' ? 'wss' : 'ws', path: '/local/hub').toString();
    await expectLater(ChainRpc.straight(server, body), throwsA(isA<core.CoreRefusal>()));
    expect(calls, isEmpty);
    final answer = await ChainRpc.post(server, body);
    expect(calls.single.origin, Uri.base.origin);
    expect(calls.single.path, '/local/chain');
    expect(calls.single.queryParameters, {'u': server.toString()});
    expect((answer.status, answer.passed), (202, 'test'));
    expect(answer.body, response);
    final tooMany = core.chainReadLimit(false).most + 1;
    headers.set('content-length', '$tooMany');
    await expectLater(ChainRpc.post(server, body), throwsA(isA<core.CoreRefusal>()));
    headers.delete('content-length');
    response = Uint8List(tooMany);
    await expectLater(ChainRpc.post(server, body), throwsA(isA<core.CoreRefusal>()));
  });

  test('a chain read refuses a second chunk over the limit without waiting for EOF', () async {
    final original = _fetch;
    addTearDown(() => _fetch = original);
    var cancelled = false;
    final limit = core.chainReadLimit(true).most;
    _fetch = ((JSString url, web.RequestInit init) {
      final stream = web.ReadableStream(_Source(
        start: ((web.ReadableStreamDefaultController c) {
          c.enqueue(Uint8List(limit).toJS);
          c.enqueue(Uint8List(1).toJS);
          // No Content-Length and no end of stream.
        }).toJS,
        cancel: (() { cancelled = true; }).toJS,
      ));
      return Future.value(web.Response(stream)).toJS;
    }).toJS;
    final read = ChainRpc.straight(Uri.base.resolve('/local/chain'), '{}');
    await expectLater(read.timeout(const Duration(seconds: 2)), throwsA(isA<core.CoreRefusal>()));
    expect(cancelled, isTrue);
  });

  test('a chain read aborts the browser request when the core stops waiting', () async {
    final original = _fetch;
    addTearDown(() => _fetch = original);
    web.AbortSignal? signal;
    _fetch = ((JSString url, web.RequestInit init) {
      signal = init.signal;
      return Completer<web.Response>().future.toJS;
    }).toJS;
    await expectLater(ChainRpc.straight(Uri.base.resolve('/local/chain'), '{}'), throwsA(isA<TimeoutException>()));
    expect(signal?.aborted, isTrue);
  });
}
