// The map and the one-time GPS fix of Share Location (lib/drop/street_map.dart). Tiles come only from the OpenStreetMap
// address, only while the map is allowed, and are kept no longer than their cache headers say.

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/drop/street_map.dart';
import 'package:ghost_messaging/drop/wire.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../support/list_harness.dart';

class _Cache extends PathProviderPlatform {
  _Cache(this.dir);
  final Directory dir;
  @override
  Future<String> getApplicationCachePath() async => dir.path;
}

class _MissingCache extends PathProviderPlatform {
  @override
  Future<String?> getApplicationCachePath() async => null;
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

  testWidgets(
    'map gestures respect consent, update the area and preserve nearby zoom',
    (t) async {
      final area = ValueNotifier<Pin?>(null);
      final picks = <Pin>[];
      var current = false;
      final dir = Directory.systemTemp.createTempSync('street-widget-');
      final original = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Cache(dir);
      addTearDown(() {
        area.dispose();
        PathProviderPlatform.instance = original;
        dir.deleteSync(recursive: true);
      });
      await http.runWithClient(() async {
        await pumpScreen(
          t,
          await loadSheet(t),
          Center(
            child: SizedBox(
              width: 320,
              height: 300,
              child: ValueListenableBuilder(
                valueListenable: area,
                builder: (context, pin, _) => StreetMap(
                  pin: pin,
                  current: () => current,
                  onPick: picks.add,
                ),
              ),
            ),
          ),
          AppState(),
        );
        final map = find.byType(FlutterMap);
        final controller = t.widget<FlutterMap>(map).mapController!;
        expect(controller.camera.zoom, 2);
        await t.tap(map);
        await settle(t);
        expect(picks, isEmpty);
        expect(find.text('Some tiles unavailable'), findsOneWidget);
        current = true;
        area.value = const Pin(41.0, 15.0, area: true);
        await settle(t);
        expect(find.byType(CircleLayer), findsOneWidget);
        expect(controller.camera.zoom, 13);
        await t.tap(find.bySemanticsLabel('Zoom in').first);
        await settle(t);
        expect(controller.camera.zoom, 14);
        area.value = const Pin(41.01, 15.01, area: true);
        await settle(t);
        expect(controller.camera.zoom, 14);
        expect(controller.camera.center.latitude, closeTo(41.01, 0.00001));
        await t.tap(find.bySemanticsLabel('Zoom out').first);
        await settle(t);
        expect(controller.camera.zoom, 13);
        area.value = const Pin(42, 16);
        await settle(t);
        expect(controller.camera.zoom, 16);
        expect(find.byType(CircleLayer), findsNothing);
        await t.tapAt(t.getCenter(map) + const Offset(48, 36));
        await settle(t);
        expect(picks.single.valid, isTrue);
        expect(picks.single.lon, greaterThan(16));
        await t.pumpWidget(const SizedBox());
        await settle(t);
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await settle(t);
      }, () => MockClient((req) async => http.Response('offline', 503)));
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

    test(
      'cache directives are case independent even among other directives',
      () async {
        respond = () async => png('private, No-Store');
        expect((await client.get(tile)).bodyBytes, [1, 2, 3]);
        expect((await client.get(tile)).bodyBytes, [1, 2, 3]);
        expect(requests, 2);
        expect(temp.listSync(recursive: true).whereType<File>(), isEmpty);
      },
    );

    test(
      'a platform without a cache directory can still display an authorized tile',
      () async {
        PathProviderPlatform.instance = _MissingCache();
        expect((await client.get(tile)).bodyBytes, [1, 2, 3]);
        expect(requests, 1);
        expect(temp.listSync(), isEmpty);
      },
    );

    test(
      'a cache directory that cannot be created does not prevent viewing an authorized tile',
      () async {
        final blocked = File('${temp.path}/street-tiles')
          ..writeAsStringSync('keep');
        expect((await client.get(tile)).bodyBytes, [1, 2, 3]);
        expect(requests, 1);
        expect(blocked.readAsStringSync(), 'keep');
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
