import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show ZipDecoder;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/network/world_tiles.dart';
import 'package:vector_map_tiles/vector_map_tiles.dart' show VectorTileLayer;
import '../../support/list_harness.dart';

// A PMTiles v3 archive with one root entry. Use the same bundled MVT at
// every location through zoom 2, so neither camera needs a remote map.
File _tiles(Directory dir) {
  final bundle = ZipDecoder().decodeBytes(File('assets/art/world-z2.zip').readAsBytesSync());
  final tile = bundle.findFile('1/1.mvt')!.content;
  final root = <int>[1, 0, 21]; // entry count, initial tile ID, run length
  var size = tile.length;
  while (size >= 128) {
    root.add(128 | (size & 127));
    size >>= 7;
  }
  root.addAll([size, 1]); // final byte of the size and encoded offset zero
  final header = ByteData(127);
  final bytes = header.buffer.asUint8List()..setAll(0, [...'PMTiles'.codeUnits, 3]);
  final metadata = 127 + root.length;
  final fields = [127, root.length, metadata, 2, metadata + 2, 0, metadata + 2, tile.length, 21, 1, 1];
  for (var i = 0; i < fields.length; i++) {
    header.setUint64(8 + i * 8, fields[i], Endian.little);
  }
  bytes.setAll(96, [1, 1, 1, 1, 0, 2]); // clustered, uncompressed MVT, min & max zoom
  final data = BytesBuilder()
    ..add(bytes)
    ..add(root)
    ..add('{}'.codeUnits)
    ..add(tile);
  return File('${dir.path}/map.pmtiles')..writeAsBytesSync(data.takeBytes());
}

void main() {
  testWidgets('the offline overview recovers to local tiles for both map modes and keeps the overlay aligned', (
    t,
  ) async {
    final dir = Directory.systemTemp.createTempSync('uplink-world-');
    addTearDown(() {
      worldTilesForTests = null;
      worldTilesCacheForTests = null;
      dir.deleteSync(recursive: true);
    });
    final sheet = await loadSheet(t);
    final app = AppState();
    worldTilesCacheForTests = () async => dir;
    worldTilesForTests = '${dir.path}/missing.pmtiles';
    await t.runAsync(() async {
      await expectLater(worldTiles()!, throwsA(isA<FileSystemException>()));
    });
    worldTilesForTests = null;
    // Count opportunities to process input instead of imposing a timing
    // threshold that varies with the host and the current test load.
    var yields = 0;
    await t.runAsync(() => runZoned(
      loadWorldOverview,
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, delay, callback) {
          if (delay == Duration.zero) yields++;
          return parent.createTimer(zone, delay, callback);
        },
      ),
    ));
    expect(yields, greaterThanOrEqualTo(16));
    final marker = GlobalKey();
    Future<void> show(bool moves) async {
      await pumpScreen(
        t,
        sheet,
        Center(
          child: SizedBox(
            width: 350,
            height: 220,
            child: WorldMap(
              key: ValueKey((moves, worldTilesForTests)),
              moves: moves,
              box: const WorldBox(west: -160, east: 160, north: 64, south: -64),
              land: const Color(0xff556677),
              sea: const Color(0xff003344),
              border: const Color(0xff333333),
              over: (_, at) {
                final point = at(0, 0);
                return Stack(children: [
                  Positioned(left: point.dx - 4, top: point.dy - 4, child: SizedBox.square(key: marker, dimension: 8)),
                ]);
              },
            ),
          ),
        ),
        app,
      );
    }

    await show(false);
    expect(find.byKey(const ValueKey('world-overview-tiles')), findsOneWidget);
    final center = t.getCenter(find.byKey(marker));
    worldTilesForTests = _tiles(dir).path;
    final provider = await t.runAsync(() async => await worldTiles()!);
    expect(provider, isNotNull);
    addTearDown(provider!.archive.close);
    for (final moves in [false, true]) {
      await show(moves);
      for (var i = 0; i < 60 && find.byType(VectorTileLayer).evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump();
      }
      expect(find.byType(VectorTileLayer), findsOneWidget);
      expect((t.getCenter(find.byKey(marker)) - center).distance, lessThan(1));
      if (moves) {
        await t.tap(find.byKey(const ValueKey('world-map-nearer')));
        await settle(t);
        expect(find.byKey(const ValueKey('world-map-whole')), findsOneWidget);
      }
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
