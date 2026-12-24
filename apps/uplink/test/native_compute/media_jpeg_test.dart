import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/me/picture_make.dart';
import 'package:image/image.dart' as img;

// Y sampling in a baseline JPEG frame, to catch accidental chroma changes
// when the quality crosses the encoder's threshold for automatic sampling.
int _sampling(Uint8List bytes) {
  for (var i = 0; i + 11 < bytes.length; i++) {
    if (bytes[i] == 255 && bytes[i + 1] == 0xc0) return bytes[i + 11];
  }
  throw StateError('Missing JPEG frame');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('invalid lengths, dimensions and empty quality ladders decline native encoding', () {
    final bytes = Uint8List(4);
    expect(nativePictureJpeg(bytes, 2, 1, [80]), isNull);
    expect(nativePictureJpeg(bytes, 3841, 1, [80]), isNull);
    expect(nativePictureJpeg(bytes, 0, 1, [80]), isNull);
    expect(nativePictureJpeg(bytes, 1, 1, []), isNull);
  });

  test('packet retries meet exact base64 limits on an offset view and do not mutate it', () {
    final rgba = Uint8List.view(Uint8List(4 + 120 * 40 * 4).buffer, 4);
    for (var i = 0; i < rgba.length; i += 4) {
      rgba[i] = i * 47;
      rgba[i + 1] = i * 17;
      rgba[i + 2] = 130;
      rgba[i + 3] = 255;
    }
    final before = Uint8List.fromList(rgba);
    final small = nativePictureJpeg(rgba, 120, 40, [44], most: 100000)!;
    final limit = base64Encode(small).length;
    expect(nativePictureJpeg(rgba, 120, 40, [95], most: limit), isEmpty);
    expect(nativePictureJpeg(rgba, 120, 40, [95, 44], most: limit), orderedEquals(small));
    // Just too large: a little under the quality asked for fits, and it is not given up on.
    final under = nativePictureJpeg(rgba, 120, 40, [44], most: limit - 1)!;
    expect(under, orderedEquals(nativePictureJpeg(rgba, 120, 40, [41], most: 100000)!));
    expect(nativePictureJpeg(rgba, 120, 40, [95, 44], most: limit ~/ 2), isEmpty);
    expect(nativePictureJpeg(rgba, 120, 40, [44], most: 1), isEmpty);
    expect(_sampling(small), 0x22);
    expect(_sampling(nativePictureJpeg(rgba, 120, 40, [44])!), 0x11);
    expect(rgba, orderedEquals(before));
  }, skip: !useNativeCompute);

  test('public paths use the worker for both packet and full JPEGs', () async {
    final picture = img.Image(width: 480, height: 160)..clear(img.ColorRgb8(51, 102, 153));
    final png = img.encodePng(picture);
    final rgba = picture.getBytes(order: img.ChannelOrder.rgba);
    final banner = (await bannerPictureOf(png))!;
    expect(banner, base64Encode(nativePictureJpeg(rgba, 480, 160, [80], most: 12000)!));
    final standIn = (await pictureStandIn(png, shape: 3, widths: [480], qualities: [95], most: 26000))!;
    expect(standIn, base64Encode(nativePictureJpeg(rgba, 480, 160, [95], most: 26000)!));
    final full = (await cutPictureOf(png, shape: 3, mostAcross: 3840, quality: 75))!;
    expect((full.width, full.height, full.kind), (480, 160, 'jpg'));
    expect(full.bytes, orderedEquals(nativePictureJpeg(rgba, 480, 160, [75])!));
    expect(await bannerPictureOf(png, most: 2), isNull);
    expect(await pictureStandIn(png, shape: 3, widths: [480, 300], most: 2), isNull);
  }, skip: !useNativeCompute);

  test('a picture that can be seen through goes on white once, so its soft edges are not dark', () async {
    final half = img.Image(width: 480, height: 160, numChannels: 4)..clear(img.ColorRgba8(255, 0, 0, 128));
    final png = img.encodePng(half);
    void isPink(String? b64, String who) {
      final p = img.decodeJpg(base64Decode(b64!))!.getPixel(20, 20);
      expect([p.r, p.g, p.b], [closeTo(255, 4), closeTo(127, 4), closeTo(127, 4)], reason: who);
    }

    // Red with nothing beside it: as much red at the edge as in the red and the white either side of it.
    final edge = img.Image(width: 500, height: 500, numChannels: 4);
    img.fillRect(edge, x1: 0, y1: 0, x2: 250, y2: 499, color: img.ColorRgba8(255, 0, 0, 255));
    void hasNoRim(String b64, String who) {
      final made = img.decodeJpg(base64Decode(b64))!;
      expect(made.map((p) => p.r).reduce(min), greaterThan(225), reason: who);
    }

    addTearDown(() => forceDartPictureJpegs = false);
    for (final dart in [false, true]) {
      forceDartPictureJpegs = dart;
      isPink(await bannerPictureOf(png), 'a banner, by ${dart ? 'Dart' : 'Rust'}');
    }
    final face = (await profilePictureOf(png))!, inDart = (await profilePictureInDart(png))!;
    isPink(face.sharp, 'a face');
    isPink(face.small, 'a small face');
    isPink(inDart.sharp, 'a face, by Dart');
    final rimmed = img.encodePng(edge), cut = (await profilePictureOf(rimmed))!;
    hasNoRim(cut.sharp, 'a face');
    hasNoRim(cut.small, 'a small face');
    hasNoRim((await profilePictureInDart(rimmed))!.small, 'a small face, by Dart');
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
