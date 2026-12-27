// The small picture of a file (FilesStore.thumbnailOf): its size, what can be seen through, and little room for it. What
// the core leaves to the device's own decoder goes there.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/files/files_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('tiny previews complete on the worker while the grid has a fake clock', (t) async {
    final bytes = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
    final tiny = await t.runAsync(() => FilesStore.thumbnailOf(bytes));
    expect((tiny?.width, tiny?.height), (1, 1));
  });

  test('from bytes and from a file it is the same, with the size of the picture itself', () async {
    final path = 'assets/art/ghost-mark.png', bytes = await File(path).readAsBytes();
    final byCodec = (await FilesStore.codecThumbnail(bytes, SpaceFile.maxThumb))!;
    final made = (await FilesStore.thumbnailOf(bytes))!;
    expect((made.width, made.height), (byCodec.width, byCodec.height));
    expect(made.png.length, lessThanOrEqualTo(SpaceFile.maxThumb));
    final dir = await Directory.systemTemp.createTemp('thumbnail-');
    addTearDown(() => dir.delete(recursive: true));
    final copy = await File(path).copy('${dir.path}/星 preview.png');
    expect((await FilesStore.thumbnailOfFile(copy.path, FileKind.image))!.png, orderedEquals(made.png));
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

  test('no picture and no file make none', () async {
    final bad = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 1, 0, 0, 0, 0]);
    expect(await FilesStore.thumbnailOf(bad), isNull);
    expect(await FilesStore.thumbnailOfFile('no-such-folder/no-such-image.png', FileKind.image), isNull);
  });
}
