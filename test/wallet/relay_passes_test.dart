import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/analytics/analytics.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/net/relay_web.dart';
import 'package:ghost_messaging/plugins/embeds.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/rpc.dart';
import 'package:ghost_messaging/wallet/wallet.dart';

import '../support/wallet_harness.dart' show MemoryVault, testConfig;

/// Usage events and a wallet's questions go through the relay in use, never straight to PostHog or a chain's servers,
/// so those see the relay's address and not the device's (lib/analytics/analytics.dart, lib/wallet/rpc.dart,
/// services/relay/lib/usage_pass.dart and chain_pass.dart).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    Analytics.relayHub = () => 'wss://gogho.st/hub';
    ChainRpc.relayHub = () => 'wss://gogho.st/hub';
  });

  test('the relay\'s own address beside its hub, for plain requests', () {
    expect(relayHttpAt('wss://gogho.st/hub', '/usage').toString(), 'https://gogho.st/usage');
    expect(relayHttpAt('ws://127.0.0.1:8787/hub', '/chain', query: {'u': 'https://rpc.monad.xyz'}).toString(), 'http://127.0.0.1:8787/chain?u=https%3A%2F%2Frpc.monad.xyz');
    expect(relayHttpAt('wss://relay.example/ghost/hub', '/peek').toString(), 'https://relay.example/ghost/peek');
    expect(relayHttpAt('lan://hosted', '/usage'), isNull);
    expect(relayHttpAt('', '/usage'), isNull);
    // Link previews find it the same way as before.
    Embeds.relayHub = () => 'wss://gogho.st/hub';
    expect(Embeds.through('https://example.com/a').toString(), 'https://gogho.st/peek?u=https%3A%2F%2Fexample.com%2Fa');
  });

  group('usage events', () {
    test('go to the relay in use, never to PostHog\'s own address', () {
      Analytics.relayHub = () => 'wss://relay.example/hub';
      expect(Analytics.usageUrl.toString(), 'https://relay.example/usage');
      Analytics.relayHub = () => 'lan://hosted';
      expect(Analytics.usageUrl, isNull);
    });

    test('an answer the relay didn\'t say it passed on is kept and tried again, PostHog\'s refusal is dropped', () {
      // A relay from before answers 200 with its own name; a web server in front of one without the route, 404.
      expect(() => Analytics.judge(200, passed: null), throwsA(isA<HttpException>()));
      expect(() => Analytics.judge(404, passed: null), throwsA(isA<HttpException>()));
      Analytics.judge(200);
      expect(() => Analytics.judge(400), throwsA(isNot(isA<HttpException>())));
      expect(() => Analytics.judge(503), throwsA(isA<HttpException>()));
    });
  });

  group('a wallet\'s questions', () {
    late Wallet wallet;
    final straight = ChainRpc.straight;
    setUp(() async {
      // What is asked straight, in the name of nobody, is no part of this.
      ChainRpc.straight = (_, _) => fail('asked straight');
      wallet = Wallet(seat: AppCore(), config: testConfig, vault: MemoryVault(), words: () async => [for (var i = 0; i < 11; i++) 'test', 'junk']);
      await wallet.load();
    });
    tearDown(() async {
      ChainRpc.straight = straight;
      await wallet.shut();
    });

    test('go to the relay\'s /chain, naming the chain\'s server, and only an answer it says it passed on is believed', () async {
      final asked = <({String path, String? u, String body})>[];
      var pass = true;
      final relay = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      relay.listen((r) async {
        asked.add((path: r.uri.path, u: r.uri.queryParameters['u'], body: await utf8.decodeStream(r)));
        if (pass) r.response.headers.set(relayPassHeader, 'chain');
        r.response.headers.contentType = ContentType.json;
        r.response.write(pass ? '{"jsonrpc":"2.0","id":1,"result":"0x2a"}' : 'Ghost Messaging relay\n');
        await r.response.close();
      });
      addTearDown(() => relay.close(force: true));
      ChainRpc.relayHub = () => 'ws://127.0.0.1:${relay.port}/hub';

      // The test binding answers every HttpClient 400 by itself: this one speaks to the stand-in relay for real.
      await HttpOverrides.runWithHttpOverrides(() async {
        expect(await wallet.balance(OwnChain.chain), BigInt.from(42));
        expect((asked.single.path, asked.single.u), ('/chain', 'https://testnet-rpc.monad.xyz'));
        expect(jsonDecode(asked.single.body), containsPair('method', 'eth_getBalance'));

        // A relay from before: nothing is asked anywhere else.
        pass = false;
        asked.clear();
        expect(await wallet.balance(OwnChain.chain), isNull);
        expect(asked.map((a) => a.path).toSet(), {'/chain'});
      }, _RealHttp());
    });

    test('no relay to ask through: nothing is asked at all', () async {
      ChainRpc.relayHub = () => 'lan://hosted';
      expect(await wallet.balance(OwnChain.chain), isNull);
    });
  });
}

/// HttpClient as dart:io makes it, in place of the test binding's.
class _RealHttp extends HttpOverrides {}
