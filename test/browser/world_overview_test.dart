@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/network/world_tiles.dart';

/// The browser test runner has no asset bundle. Give each zoom-2 tile a
/// small square of land in the same vector format as the bundled overview.
ByteData _overview() {
  final tile = Uint8List.fromList([
    26, 29, // A layer with 29 bytes of data.
    10, 5, ...'earth'.codeUnits,
    18, 15, 24, 3, 34, 11, // A polygon with 11 geometry commands/coordinates.
    9, 0, 0, 26, 16, 0, 0, 16, 15, 0, 15, // MoveTo, LineTo x3, ClosePath.
    40, 128, 32, 120, 2, // Extent 4096, version 2.
  ]);
  final archive = Archive();
  for (var x = 0; x < 4; x++) {
    for (var y = 0; y < 4; y++) {
      archive.addFile(ArchiveFile.bytes('$x/$y.mvt', tile));
    }
  }
  return ByteData.sublistView(Uint8List.fromList(ZipEncoder().encode(archive)));
}

void main() {
  testWidgets('the browser yields between overview tiles and reuses the geometry without a network provider', (
    t,
  ) async {
    final bytes = _overview();
    var requests = 0;
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMessageHandler('flutter/assets', (data) async {
      final asset = utf8.decode(data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      if (asset != 'assets/art/world-z2.zip') return null;
      requests++;
      return bytes;
    });
    expect(worldTiles(), isNull);
    var yields = 0;
    final decoding = runZoned(
      loadWorldOverview,
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, delay, callback) {
          if (delay == Duration.zero) yields++;
          return parent.createTimer(zone, delay, callback);
        },
      ),
    );
    await t.pump(const Duration(milliseconds: 1));
    await decoding;
    expect(yields, greaterThanOrEqualTo(16), reason: 'Painting should not wait for all 16 tiles.');
    await loadWorldOverview();
    expect(requests, 1);
    const box = WorldBox(west: -160, east: 160, north: 64, south: -64);
    final pin = GlobalKey();
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: WorldMap(
          box: box,
          land: const Color(0xff334455),
          sea: const Color(0xff113344),
          over: (_, at) {
            final origin = at(0, 0);
            return Stack(
              children: [
                Positioned(
                  left: origin.dx - 4,
                  top: origin.dy - 4,
                  child: SizedBox.square(key: pin, dimension: 8),
                ),
              ],
            );
          },
        ),
      ),
    );
    expect(find.byKey(const ValueKey('world-overview-tiles')), findsOneWidget);
    expect((t.getCenter(find.byKey(pin)) - t.getCenter(find.byType(WorldMap))).distance, lessThan(1));
    expect(requests, 1);
  });
}
