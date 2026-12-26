// Pictures of a person and of a circle, cut and made ready to be sent (lib/me/picture_make.dart).
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/me/picture_make.dart';
import 'package:image/image.dart' as img;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a face is cut where it was chosen, and a small one is never made larger', () async {
    final picture = img.Image(width: 800, height: 400, numChannels: 4);
    for (final pixel in picture) {
      if (pixel.x >= 408) pixel.setRgba(255, 0, 0, 255);
    }
    final png = img.encodePng(picture);
    for (final (from, red) in [(0.0, false), (.5, true)]) {
      final face = (await profilePictureOf(png, crop: Rect.fromLTWH(from, 0, .5, 1)))!;
      for (final (data, side) in [(face.sharp, 256), (face.small, 128), (face.full, 384)]) {
        final jpg = img.decodeJpg(base64Decode(data))!;
        expect((jpg.width, jpg.height), (side, side));
        expect(jpg.getPixel(side ~/ 2, side ~/ 2).g, red ? lessThan(5) : greaterThan(250));
      }
    }
    final small = (await profilePictureOf(img.encodePng(img.Image(width: 300, height: 300))))!;
    expect(small.full, isEmpty);
    expect(await profilePictureOf(Uint8List(0)), isNull);
  });

  test('a banner, a stand-in and a whole picture have the size and weight asked for', () async {
    final png = img.encodePng(img.Image(width: 480, height: 160)..clear(img.ColorRgb8(51, 102, 153)));
    final banner = (await bannerPictureOf(png))!;
    expect(banner.length, lessThanOrEqualTo(12000));
    expect(img.decodeJpg(base64Decode(banner))!.width, 480);
    final full = (await cutPictureOf(png, shape: 3, mostAcross: 3840, quality: 75))!;
    expect((full.width, full.height, full.kind), (480, 160, 'jpg'));
    expect(await pictureStandIn(png, shape: 3, widths: [480], qualities: [95], most: 26000), isNotNull);
    expect(await bannerPictureOf(png, most: 2), isNull);
    expect(await pictureStandIn(png, shape: 3, widths: [480, 300], most: 2), isNull);
  });

  test('a picture that can be seen through goes on white once, so its soft edges are not dark', () async {
    final half = img.Image(width: 480, height: 160, numChannels: 4)..clear(img.ColorRgba8(255, 0, 0, 128));
    final png = img.encodePng(half);
    void isPink(String? b64, String who) {
      final p = img.decodeJpg(base64Decode(b64!))!.getPixel(20, 20);
      expect([p.r, p.g, p.b], [closeTo(255, 4), closeTo(127, 4), closeTo(127, 4)], reason: who);
    }

    // Red with nothing beside it, and the same with white beside it: a JPEG blends colours at an edge by itself, so the
    // one is held to the other and not to a number.
    final clear = img.Image(width: 500, height: 500, numChannels: 4);
    final white = img.Image(width: 500, height: 500)..clear(img.ColorRgb8(255, 255, 255));
    for (final picture in [clear, white]) {
      img.fillRect(picture, x1: 0, y1: 0, x2: 250, y2: 499, color: img.ColorRgba8(255, 0, 0, 255));
    }
    void areAlike(String? one, String? other, String who) {
      final a = img.decodeJpg(base64Decode(one!))!, b = img.decodeJpg(base64Decode(other!))!;
      expect((a.width, a.height), (b.width, b.height));
      final (x, y) = (a.getBytes(), b.getBytes());
      expect([for (var i = 0; i < x.length; i++) (x[i] - y[i]).abs()].reduce(max), lessThan(12), reason: who);
    }

    isPink(await bannerPictureOf(png), 'a banner');
    final face = (await profilePictureOf(png))!;
    isPink(face.sharp, 'a face');
    isPink(face.small, 'a small face');
    final a = (await profilePictureOf(img.encodePng(clear)))!, b = (await profilePictureOf(img.encodePng(white)))!;
    areAlike(a.sharp, b.sharp, 'a face');
    areAlike(a.small, b.small, 'a small face');
    areAlike(a.full, b.full, 'a whole face');
  });

  test('crop coordinates follow EXIF orientation before JPEG encoding', () async {
    final picture = img.Image(width: 80, height: 240);
    picture.exif.imageIfd.orientation = 6;
    for (final p in picture) {
      final top = p.y < 120;
      p.setRgb(top ? 220 : 15, 30, top ? 15 : 220);
    }
    final bytes = img.encodeJpg(picture);
    final cut = (await cutPictureOf(bytes, shape: 1, mostAcross: 512, crop: const Rect.fromLTWH(0, 0, 1 / 3, 1)))!;
    expect((cut.width, cut.height), (80, 80));
    final middle = img.decodeJpg(cut.bytes)!.getPixel(40, 40);
    expect(middle.b, greaterThan(180));
    expect(middle.r, lessThan(60));
  });
}
