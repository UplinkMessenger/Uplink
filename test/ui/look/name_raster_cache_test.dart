// Names drawn once and kept as images for the name effects (lib/ui/look/name_raster_cache.dart): what counts as the same
// drawing, and which is dropped first when the cache is full.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/look/name_raster_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('name rasters reuse identical layout and distinguish color, scale and width', () {
    final cache = NameRasterCache();
    NameRaster render({Color? lit, double width = double.infinity, double scale = 1}) => cache.of(
      text: 'Alice',
      style: const TextStyle(fontSize: 14),
      maxLines: 1,
      maxWidth: width,
      dpr: 1,
      scaler: TextScaler.linear(scale),
      lit: lit,
    );

    final mask = render();
    expect(render().image, same(mask.image));
    expect(render(lit: const Color(0xff1188ff)).image, isNot(same(mask.image)));
    expect(render(scale: 2).size.height, greaterThan(mask.size.height));
    expect(render(width: 12).size.width, lessThan(mask.size.width));
    expect(cache.count, 4);
    cache.clear();
    expect(cache.count, 0);
  });

  test('large name images reach the byte budget before the count limit', () {
    final cache = NameRasterCache();
    NameRaster render(int index) => cache.of(
      text: 'A long display name $index',
      style: const TextStyle(fontSize: 32),
      maxLines: 1,
      maxWidth: 400,
      dpr: 3,
      scaler: TextScaler.noScaling,
    );

    final first = render(0);
    for (var i = 1; i < 36; i++) {
      render(i);
    }
    expect(cache.count, lessThan(36));
    expect(render(0).image, isNot(same(first.image)));
    expect(first.image.width, greaterThan(0));
    cache.clear();
    final next = render(0);
    render(1);
    expect(render(0).image, same(next.image));
  });

  test('recently painted names survive eviction and evicted images remain usable', () {
    final cache = NameRasterCache();
    NameRaster render(int index) => cache.of(
      text: 'Name $index',
      style: const TextStyle(fontSize: 12),
      maxLines: 1,
      maxWidth: 100,
      dpr: 1,
      scaler: TextScaler.noScaling,
    );

    final first = render(0), second = render(1);
    for (var i = 2; i < 96; i++) {
      render(i);
    }
    expect(render(0).image, same(first.image));
    render(96);
    expect(cache.count, 96);
    expect(render(0).image, same(first.image));
    expect(render(1).image, isNot(same(second.image)));
    expect(second.image.width, greaterThan(0));
  });
}
