// Picture previews made in Rust on a worker (lib/compute/native_compute.dart): size, transparency and small byte
// budgets. Large lossless WebP and formats only the device knows go to the system's own decoder instead.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/aside.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/files/files_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('tiny previews complete on the worker while the grid has a fake clock', (t) async {
    final bytes = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
    final tiny = await t.runAsync(() => FilesStore.thumbnailOf(bytes));
    expect((tiny?.width, tiny?.height), (1, 1));
  });

  test('use scaled system decoding only for large simple lossless WebP', () {
    final prefix = Uint8List(25)
      ..setAll(0, 'RIFF'.codeUnits)
      ..setAll(8, 'WEBPVP8L'.codeUnits)
      ..[20] = 0x2f;
    final data = ByteData.sublistView(prefix);
    data.setUint32(21, 4095 | (2047 << 14), Endian.little);
    expect(largeLosslessWebP(prefix), isFalse);
    data.setUint32(21, 4095 | (2048 << 14), Endian.little);
    expect(largeLosslessWebP(prefix), isTrue);
    if (useNativeCompute) expect(nativeThumbnail(4096, bytes: prefix), platformThumbnail);
    prefix[15] = 32;
    expect(largeLosslessWebP(prefix), isFalse);
    expect(largeLosslessWebP(prefix.sublist(0, 22)), isFalse);
  });

  test('byte and path workers produce the Rust preview with the original dimensions', () async {
    final bytes = await File('assets/art/ghost-mark.png').readAsBytes();
    final output = await runAside(() => nativeThumbnail(SpaceFile.maxThumb, bytes: bytes));
    if (!useNativeCompute) {
      expect(output, platformThumbnail);
      expect(await FilesStore.thumbnailOf(bytes), isNotNull);
      return;
    }
    expect(output.useCodec, isFalse);
    final expected = output.image!;
    expect(expected.png.length, lessThanOrEqualTo(SpaceFile.maxThumb));
    final reference = (await FilesStore.codecThumbnail(bytes, SpaceFile.maxThumb))!;
    expect((expected.width, expected.height), (reference.width, reference.height));

    final dir = await Directory.systemTemp.createTemp('native-thumbnail-');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/星 preview.png';
    await File(path).writeAsBytes(bytes);
    final results = await Future.wait([FilesStore.thumbnailOfFile(path, FileKind.image), FilesStore.thumbnailOf(bytes)]);
    for (final image in results) {
      expect(image!.png, orderedEquals(expected.png));
      expect((image.width, image.height), (expected.width, expected.height));
    }
  });

  test('transparent edges, aspect ratio and small chat budgets survive encoding', () async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(const ui.Rect.fromLTWH(0, 0, 160, 640), ui.Paint()..color = const ui.Color(0x80FF0000));
    final picture = recorder.endRecording();
    final source = await picture.toImage(320, 640);
    final data = await source.toByteData(format: ui.ImageByteFormat.png);
    source.dispose();
    picture.dispose();
    final bytes = data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    final image = (await FilesStore.thumbnailOf(bytes, most: 4096))!;
    expect((image.width, image.height), (320, 640));
    expect(image.png.length, lessThanOrEqualTo(4096));
    final codec = await ui.instantiateImageCodec(image.png);
    final frame = (await codec.getNextFrame()).image;
    expect((frame.width, frame.height), (80, 160));
    final pixels = (await frame.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
    expect(pixels.getUint8(0), greaterThanOrEqualTo(253));
    expect(pixels.getUint8(3), inInclusiveRange(127, 129));
    expect(pixels.getUint8(79 * 4 + 3), 0);
    frame.dispose();
    codec.dispose();
    expect(await FilesStore.thumbnailOf(bytes, most: 12), isNull);
    expect(await FilesStore.thumbnailOf(bytes, most: 0), isNull);
  });

  test('malformed images and missing files stay optional, device formats get the platform codec', () async {
    final bad = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 1, 0, 0, 0, 0]);
    expect(await FilesStore.thumbnailOf(bad), isNull);
    expect(await FilesStore.thumbnailOfFile('no-such-folder/no-such-image.png', FileKind.image), isNull);
    if (useNativeCompute) {
      expect(nativeThumbnail(500, bytes: bad), noThumbnail);
      expect(nativeThumbnail(500, bytes: Uint8List.fromList([0, 0, 0, 24, ...'ftypheic'.codeUnits])), platformThumbnail);
    }
  });
}
