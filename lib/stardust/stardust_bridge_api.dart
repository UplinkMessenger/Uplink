/// The relay that keeps an account's Stardust, and who asks it for this account. What it is asked is the core's to say
/// (native/core/src/money/stardust/relay.rs).
library;

import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' show WebHeader, WebSaid;

import '../net/hub_carrier.dart' show NetSigner;
import '../net/net.dart';
import '../net/official_relays.dart' show sharedHubHere;
import '../platform_info.dart';
import '../souls/souls_send.dart' show SoulsApi, SoulsTransport;
import '../web/http.dart' show pageHttp;

class StardustBridgeApi {
  StardustBridgeApi({required this.hubUrl, required this.signer, SoulsTransport? transport}) : _transport = transport ?? (PlatformInfo.isWeb ? pageHttp : SoulsApi.http);

  /// The box from any of Uplink's relays, and in a browser the page's own relay; signed for with the hub key.
  factory StardustBridgeApi.live() {
    final hub = Net.instance.hub;
    return StardustBridgeApi(hubUrl: sharedHubHere(hub?.url ?? Net.instance.hubUrl), signer: hub?.signer);
  }

  final String hubUrl;
  final NetSigner? signer;
  final SoulsTransport _transport;

  /// This account's Uplink id; '' signed out.
  String get me => signer?.id ?? '';

  /// Posts [body], or gets what is at [url] where there is none.
  Future<WebSaid> ask(String url, List<WebHeader> headers, String? body) async {
    final said = await _transport(
      body == null ? 'GET' : 'POST',
      Uri.parse(url),
      {for (final it in headers) it.name: it.value},
      utf8.encode(body ?? ''),
      most: RegExp(r'/souls/(send|receipt)$').hasMatch(Uri.parse(url).path) ? 16 * 1024 : 64 * 1024,
    ).timeout(const Duration(seconds: 20));
    return (status: said.status, body: said.body, passed: null);
  }
}
