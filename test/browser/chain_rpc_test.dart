@TestOn('browser')
library;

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
}
