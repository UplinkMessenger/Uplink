// Clearing out old map pictures (lib/drop/street_map.dart) while the system deletes the same files.
// Neither that nor a read-only cache may stop the map that was asked for.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/drop/street_map.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Cache extends PathProviderPlatform {
  _Cache(this.root);
  final String root;
  @override
  Future<String> getApplicationCachePath() async => root;
}

/// Simulate an OS cleanup racing the app's own eviction. The directory
/// entry was present when listed but the file is gone by the metadata read.
class _TileFolder extends Fake implements Directory {
  _TileFolder(this.real, this.gone);
  final Directory real;
  final File gone;
  final scanned = Completer<void>();

  @override
  String get path => real.path;

  @override
  Future<Directory> create({bool recursive = false}) async => this;

  @override
  Stream<FileSystemEntity> list({bool recursive = false, bool followLinks = true}) async* {
    yield real;
    yield gone;
    yield* real.list(followLinks: followLinks);
    // Losing the directory itself during an eviction must not surface
    // an uncaught asynchronous error or prevent another request.
    scanned.complete();
    throw const FileSystemException('Cache volume detached');
  }
}

class _ReadOnly extends Fake implements File {
  int writes = 0;
  @override
  Future<bool> exists() async => false;
  @override
  Future<File> writeAsBytes(List<int> data, {FileMode mode = FileMode.write, bool flush = false}) async {
    writes++;
    throw const FileSystemException('Read-only cache');
  }
}

final class _CacheIO extends IOOverrides {
  _CacheIO(this.tiles, this.readOnly);
  final _TileFolder tiles;
  final _ReadOnly readOnly;
  @override
  Directory createDirectory(String path) => path == tiles.path ? tiles : super.createDirectory(path);
  @override
  File createFile(String path) =>
      path.startsWith('${tiles.path}/') && path.length == tiles.path.length + 65 ? readOnly : super.createFile(path);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('An evicted map file does not cancel cleanup of the remaining expired tiles or the requested preview', () async {
    final root = Directory.systemTemp.createTempSync('drop-tiles-race-');
    final folder = Directory('${root.path}/street-tiles')..createSync();
    final expired = File('${folder.path}/expired')
      ..writeAsBytesSync([12])
      ..setLastModifiedSync(DateTime.now().subtract(StreetClient.retention + const Duration(days: 1)));
    final missing = File('${folder.path}/gone');
    final readOnly = _ReadOnly();
    final previous = PathProviderPlatform.instance;
    final priorIO = IOOverrides.current;
    PathProviderPlatform.instance = _Cache(root.path);
    final tiles = _TileFolder(folder, missing);
    IOOverrides.global = _CacheIO(tiles, readOnly);
    final client = http.runWithClient(
      () => StreetClient(() => true),
      () => MockClient((req) async => http.Response.bytes([1, 2, 3], 200, headers: {'content-type': 'image/png'})),
    );
    addTearDown(() async {
      client.close();
      IOOverrides.global = priorIO;
      PathProviderPlatform.instance = previous;
      await root.delete(recursive: true);
    });
    final result = await client.get(Uri.parse('https://tile.openstreetmap.org/5/7/9.png'));
    expect(result.bodyBytes, [1, 2, 3]);
    expect(readOnly.writes, 1);
    await tiles.scanned.future.timeout(const Duration(seconds: 5));
    expect(expired.existsSync(), isFalse);
    final next = await client.get(Uri.parse('https://tile.openstreetmap.org/5/7/10.png'));
    expect(next.bodyBytes, [1, 2, 3]);
    expect(readOnly.writes, 2);
  });
}
