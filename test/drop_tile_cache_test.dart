// Old street map tiles are cleared when the cache is first used (lib/drop/street_map.dart). It has a file of its own
// because the sweep runs on the first request, and then at most twice a day.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Eviction runs on the first request in an isolate, then at most twice a day.
  test(
    'starting the tile cache evicts expired tiles and retains recent ones',
    () async {
      final previous = PathProviderPlatform.instance;
      final temp = Directory.systemTemp.createTempSync('tile-retention-');
      PathProviderPlatform.instance = _Cache(temp);
      final client = http.runWithClient(
        () => StreetClient(() => true),
        () => MockClient(
          (_) async => http.Response.bytes(
            [1, 2, 3],
            200,
            headers: {'content-type': 'image/png'},
          ),
        ),
      );
      addTearDown(() async {
        client.close();
        PathProviderPlatform.instance = previous;
        await temp.delete(recursive: true);
      });
      final folder = Directory('${temp.path}/street-tiles')..createSync();
      final expired = File('${folder.path}/old-tile')
        ..writeAsBytesSync([42])
        ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 8)));
      final recent = File('${folder.path}/recent-tile')..writeAsBytesSync([17]);
      final reply = await client.get(
        Uri.parse('https://tile.openstreetmap.org/5/7/9.png'),
      );
      expect(reply.bodyBytes, [1, 2, 3]);
      for (var i = 0; i < 100 && expired.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(expired.existsSync(), isFalse);
      expect(recent.readAsBytesSync(), [17]);
    },
  );
}
