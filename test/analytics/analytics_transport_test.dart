// How usage events leave the app (lib/analytics/analytics.dart): only to the relay in use, in small batches, and kept
// until it says it has them. test/analytics/analytics_navigation_test.dart covers which events there are.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/analytics/analytics.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:ghost_messaging/net/relay_web.dart';

import '../support/list_harness.dart';

class _Headers extends Fake implements HttpHeaders {
  _Headers([this.confirm]);
  final String? confirm;
  @override
  ContentType? contentType;
  @override
  String? value(String name) => name == relayPassHeader ? confirm : null;
}

class _Reply extends Fake implements HttpClientResponse {
  _Reply(this.statusCode, String? marker) : headers = _Headers(marker);
  @override
  final int statusCode;
  @override
  final _Headers headers;
  bool drained = false;
  @override
  Future<E> drain<E>([E? futureValue]) async {
    drained = true;
    return futureValue as E;
  }
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.reply);
  final _Reply reply;
  @override
  final headers = _Headers();
  final body = <int>[];
  @override
  void add(List<int> bytes) => body.addAll(bytes);
  @override
  Future<HttpClientResponse> close() async => reply;
}

class _Relay extends Fake implements HttpClient {
  _Relay(this.request);
  final _Request request;
  final urls = <Uri>[];
  @override
  Duration? connectionTimeout;
  bool closed = false;
  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    urls.add(url);
    return request;
  }

  @override
  void close({bool force = false}) => closed = force;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final analytics = Analytics.instance;
  final sent = <Map>[];
  late AppState app;
  setUp(() {
    ListPhone([]).install();
    app = AppState()..setFlag(Analytics.shareKey, true);
    sent.clear();
    analytics.useForTest(app);
  });
  tearDown(() {
    analytics.useForTest(AppState());
    analytics.sendWith = null;
  });

  test('one interruption emits one lost/recovered pair, excluding intentional disconnects and offline startup', () async {
    analytics.sendWith = (_, body) async {
      sent.addAll((jsonDecode(body)['batch'] as List).cast<Map>());
    };
    var now = DateTime.utc(2026, 12, 21);
    analytics.now = () => now;
    final report = analytics.relayStateChanged;
    report(null);
    report(CarrierState.connecting);
    report(CarrierState.up);
    report(CarrierState.down);
    now = now.add(const Duration(seconds: 2));
    report(CarrierState.connecting);
    report(CarrierState.down);
    now = now.add(const Duration(seconds: 3));
    report(CarrierState.up);
    report(CarrierState.up);
    report(CarrierState.off);
    report(CarrierState.up);
    await analytics.flush();
    expect(sent.map((e) => e['event']), everyElement(UsageEvent.relayConnection));
    expect(sent.map((e) => e['properties']['state']), ['lost', 'recovered']);
    expect(sent.last['properties']['after_s'], 5);
  });

  test('browser batches use bounded UTF-8 requests and require confirmation from the relay', () async {
    final target = Uri.parse('https://local.invalid/usage');
    final records = <(String, Uri, String?, String, int)>[];
    final markers = <String, String>{};
    var status = 200;
    Future<void> send() => Analytics.sendBatch(
      target,
      '{"language":"Español"}',
      browser: (method, url, headers, bytes, {required most}) async {
        records.add((method, url, headers['content-type'], utf8.decode(bytes), most));
        return (status: status, headers: markers, body: Uint8List(0));
      },
    );

    await expectLater(send(), throwsA(isA<HttpException>()));
    markers[relayPassHeader] = 'usage';
    status = 429;
    await expectLater(send(), throwsA(isA<HttpException>()));
    status = 202;
    await send();
    expect(records, hasLength(3));
    expect(records, everyElement(('POST', target, 'application/json', '{"language":"Español"}', 64 * 1024)));
  });

  test('a native batch goes only to the configured relay and stays queued until the relay confirms forwarding', () async {
    final before = Analytics.relayHub;
    Analytics.relayHub = () => 'wss://local.invalid/hub';
    addTearDown(() => Analytics.relayHub = before);
    analytics.sendWith = Analytics.sendBatch;
    analytics.capture(UsageEvent.messageSent);
    Future<void> send(String? marker) async {
      final reply = _Reply(200, marker);
      final request = _Request(reply);
      final relay = _Relay(request);
      await HttpOverrides.runZoned(analytics.flush, createHttpClient: (_) => relay);
      expect(relay.urls, [Uri.parse('https://local.invalid/usage')]);
      expect(relay.connectionTimeout, const Duration(seconds: 15));
      expect(request.headers.contentType, ContentType.json);
      final batch = jsonDecode(utf8.decode(request.body))['batch'] as List;
      expect(batch.single['event'], UsageEvent.messageSent);
      expect(reply.drained, isTrue);
      expect(relay.closed, isTrue);
    }

    await send(null);
    expect(app.choice('analytics_queue', ''), contains('message_sent'));
    await send('usage');
    expect(app.choice('analytics_queue', ''), isEmpty);
  });
}
