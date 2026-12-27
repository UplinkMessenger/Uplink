/// How a chain's public servers are asked, by JSON-RPC over https. What is asked, and what an answer is worth, is the core's
/// (native/core/src/money/chain.rs).
///
/// A payment or what an address holds is asked through the relay in use (services/relay/lib/chain_pass.dart), so that the
/// server sees the relay and not this device beside the address. Who holds a username is asked straight, as a relay could
/// forge that answer to fit its own. A relay that hands nothing on gives no answer, and then nothing is asked straight.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:uplink_core/uplink_core.dart' show CoreRefusal, WebSaid, chainReadLimit;

import '../net/net.dart' show Net;
import '../net/relay_web.dart';
import '../platform_info.dart';
import '../web/http.dart' show pageHttp;

/// One question to a chain's server.
typedef RpcPost = Future<WebSaid> Function(Uri server, String body);

/// A test puts its own here.
abstract final class ChainRpc {
  /// The relay that chains are asked through, by its hub's address.
  static String Function() relayHub = () => Net.instance.hubUrl;

  static RpcPost post = (server, body) async => switch (relayHttpAt(relayHub(), '/chain', query: {'u': '$server'})) {
    final via? => await _http(via, body, straight: false),
    // One that is hosted in an app isn't reached the way a page is.
    null => throw const CoreRefusal('No relay to ask through'),
  };

  /// Whole blocks are read this way for a name's record.
  static RpcPost straight = (server, body) => _http(server, body, straight: true);

  static Future<WebSaid> _http(Uri url, String body, {required bool straight}) async {
    final limit = chainReadLimit(straight);
    final within = Duration(milliseconds: limit.ms);
    if (PlatformInfo.isWeb) {
      // The page can ask its own relay. Never send a direct lookup through that relay instead.
      if (url.origin != Uri.base.origin) throw const CoreRefusal('Chain server outside the page origin');
      try {
        final said = await pageHttp('POST', url, const {'content-type': 'application/json'}, utf8.encode(body), most: limit.most)
            .timeout(within);
        if (said.body.length > limit.most) throw const CoreRefusal('An answer too long to read');
        return (status: said.status, body: said.body, passed: said.headers[relayPassHeader]);
      } on StateError {
        // pageHttp also checks the declared length before reading the body.
        throw const CoreRefusal('An answer too long to read');
      }
    }
    final client = HttpClient()..connectionTimeout = within;
    // Release the socket too when the core stops waiting, even halfway through a body.
    final close = Timer(within, () => client.close(force: true));
    try {
      final asked = await client.postUrl(url), bytes = utf8.encode(body);
      asked
        ..headers.set('content-type', 'application/json')
        ..contentLength = bytes.length
        ..add(bytes);
      final said = await asked.close(), read = BytesBuilder(copy: false);
      await for (final piece in said) {
        read.add(piece);
        if (read.length > limit.most) throw const CoreRefusal('An answer too long to read');
      }
      return (status: said.statusCode, body: read.takeBytes(), passed: said.headers.value(relayPassHeader));
    } finally {
      close.cancel();
      client.close(force: true);
    }
  }
}
