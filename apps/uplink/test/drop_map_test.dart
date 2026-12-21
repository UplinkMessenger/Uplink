import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:ghost_messaging/drop/street_map.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Cache extends PathProviderPlatform {
  _Cache(this.dir);
  final Directory dir;
  @override
  Future<String> getApplicationCachePath() async => dir.path;
}

class TestLocation extends GeolocatorPlatform {
  bool enabled = true;
  bool blocked = false;
  int requests = 0, reads = 0;
  double latitude = 42.0;
  @override
  Future<bool> isLocationServiceEnabled() async => enabled;
  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.denied;
  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return blocked
        ? LocationPermission.deniedForever
        : LocationPermission.whileInUse;
  }

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async {
    reads++;
    expect(locationSettings?.timeLimit, const Duration(seconds: 18));
    return Position(
      longitude: -71.0,
      latitude: latitude,
      timestamp: DateTime.utc(2026),
      accuracy: 1,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'a one-shot fix needs ongoing consent, service, permission and valid coordinates',
    () async {
      final old = GeolocatorPlatform.instance;
      addTearDown(() => GeolocatorPlatform.instance = old);
      final gps = TestLocation();
      GeolocatorPlatform.instance = gps;
      expect(await locateOnce(() => false), isNull);
      gps.enabled = false;
      expect(await locateOnce(() => true), isNull);
      expect(gps.requests, 0);
      gps.enabled = true;
      gps.blocked = true;
      expect(await locateOnce(() => true), isNull);
      expect(gps.reads, 0);
      gps.blocked = false;
      expect((await locateOnce(() => true))!.label, '42.00000, -71.00000');
      gps.latitude = 100;
      expect(await locateOnce(() => true), isNull);
      expect(gps.reads, 2);
    },
  );

  group('street tiles', () {
    final tile = Uri.parse('https://tile.openstreetmap.org/5/7/9.png');
    late Directory temp;
    late bool allowed;
    late StreetClient client;
    late int requests;
    late Future<http.Response> Function() respond;
    http.Response png([String cache = 'public']) => http.Response.bytes(
      [1, 2, 3],
      200,
      headers: {'content-type': 'image/png', 'cache-control': cache},
    );
    final refused = throwsA(isA<http.ClientException>());
    setUp(() {
      final previous = PathProviderPlatform.instance;
      temp = Directory.systemTemp.createTempSync('tiles-test-');
      PathProviderPlatform.instance = _Cache(temp);
      allowed = true;
      requests = 0;
      respond = () async => png();
      client = http.runWithClient(
        () => StreetClient(() => allowed),
        () => MockClient((req) async {
          requests++;
          expect(req.url, tile);
          expect(req.followRedirects, isFalse);
          expect(req.headers['user-agent'], contains('UplinkMessenger'));
          return respond();
        }),
      );
      addTearDown(() async {
        client.close();
        PathProviderPlatform.instance = previous;
        await temp.delete(recursive: true);
      });
    });

    test(
      'refuses cross-host, query, method and permission changes before dispatch',
      () async {
        await expectLater(
          client.get(tile.replace(host: 'example.test')),
          refused,
        );
        await expectLater(client.get(tile.replace(query: 'x=1')), refused);
        await expectLater(client.post(tile), refused);
        allowed = false;
        await expectLater(client.get(tile), refused);
        expect(requests, 0);
      },
    );

    test(
      'fresh cache hits stay offline, stale entries refresh and no-store never gets cached',
      () async {
        expect((await client.get(tile)).bodyBytes, [1, 2, 3]);
        expect((await client.get(tile)).bodyBytes, [1, 2, 3]);
        expect(requests, 1);
        final cached = temp.listSync(recursive: true).whereType<File>().single;
        cached.setLastModifiedSync(
          DateTime.now().subtract(const Duration(days: 8)),
        );
        respond = () async => png('no-store');
        await client.get(tile);
        await client.get(tile);
        expect(requests, 3);
        allowed = false;
        await expectLater(client.get(tile), refused);
      },
    );

    test('a redirect or wrong type is drained without caching', () async {
      respond = () async => http.Response('moved', 302);
      await expectLater(client.get(tile), refused);
      respond = () async =>
          http.Response('oops', 200, headers: {'content-type': 'text/html'});
      await expectLater(client.get(tile), refused);
      expect(requests, 2);
      expect(temp.listSync(recursive: true).whereType<File>(), isEmpty);
    });

    test(
      'a tile response arriving after revocation is neither returned nor stored',
      () async {
        final started = Completer<void>();
        final delayed = Completer<http.Response>();
        respond = () {
          started.complete();
          return delayed.future;
        };
        final pending = client.get(tile);
        await started.future;
        allowed = false;
        delayed.complete(png());
        await expectLater(pending, refused);
        expect(temp.listSync(recursive: true).whereType<File>(), isEmpty);
      },
    );
  });
}
