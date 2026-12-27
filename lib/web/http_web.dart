import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;
import 'package:uplink_core/uplink_core.dart' as core;

/// [method] to [url] with [headers] and [body], from the page (lib/web/http.dart): never with the page's cookies or
/// its address as the referrer, no redirect followed, nothing kept in the browser's cache. Across addresses only where
/// the answer lets this page read it (CORS); a browser that doesn't, or no answer at all, is an error, as a socket's is
/// with dart:io. For chain requests [within] bounds the entire read, even if the server never finishes its answer.
Future<({int status, Map<String, String> headers, Uint8List body})> pageHttp(String method, Uri url, Map<String, String> headers, List<int> body, {required int most, Duration? within}) {
  if (within == null) return _send(method, url, headers, body, most, null);
  final abort = web.AbortController();
  return _send(method, url, headers, body, most, abort).timeout(within, onTimeout: () {
    abort.abort();
    throw TimeoutException('Waiting for a chain response', within);
  });
}

Future<({int status, Map<String, String> headers, Uint8List body})> _send(String method, Uri url, Map<String, String> headers, List<int> body, int most, web.AbortController? abort) async {
  final sent = web.Headers();
  headers.forEach((name, value) => sent.set(name, value));
  final res = await web.window
      .fetch(
        url.toString().toJS,
        web.RequestInit(
          method: method,
          signal: abort?.signal,
          headers: sent,
          body: body.isEmpty ? null : Uint8List.fromList(body).toJS,
          mode: 'cors',
          credentials: 'omit',
          cache: 'no-store',
          redirect: 'error',
          referrerPolicy: 'no-referrer',
        ),
      )
      .toDart;
  if (!core.pageHttpAccept(res.headers.get('content-length') ?? '', most)) {
    abort?.abort();
    throw StateError('The answer is longer than $most bytes.');
  }
  final bytes = abort == null ? (await res.arrayBuffer().toDart).toDart.asUint8List() : await _readChain(res.body, most);
  // The three a caller reads (x-relay-pass: whether the relay passed a request on, lib/net/relay_web.dart); a page is
  // shown only the headers an answer across addresses lets it see anyway.
  final got = <String, String>{for (final name in core.pageHttpHeaders()) name: ?res.headers.get(name)};
  return (status: res.status, headers: got, body: bytes);
}

/// A response need not advertise a length. Stop the transfer as soon as the bytes exceed the core's limit.
Future<Uint8List> _readChain(web.ReadableStream? stream, int most) async {
  if (stream == null) return Uint8List(0);
  final reader = stream.getReader() as web.ReadableStreamDefaultReader;
  final bytes = BytesBuilder(copy: false);
  try {
    while (true) {
      final part = await reader.read().toDart;
      if (part.done) return bytes.takeBytes();
      final chunk = (part.value as JSUint8Array).toDart;
      if (chunk.length > most - bytes.length) {
        reader.cancel().toDart.ignore();
        throw StateError('The answer is longer than $most bytes.');
      }
      bytes.add(chunk);
    }
  } finally {
    reader.releaseLock();
  }
}
