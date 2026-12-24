// Runs in a browser, where there is no Rust library: every native operation (lib/compute/native_compute.dart) must
// decline so that the Dart version does the work. integration_test/native_compute_test.dart is its pair on a device.
@TestOn('browser')
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';

void main() {
  test('the browser exposes every compute fallback without invoking worker callbacks', () {
    expect(useNativeCompute, isFalse);
    final data = Uint8List(32);
    Never unexpected() => fail('The browser must leave the input to the Dart implementation.');

    expect(nativeHistoryPage(data, data.length, 1, compressed: false, take: 1), isNull);
    expect(nativeHistoryUnread([], 0, 1), isNull);
    expect(nativeRestore<int>('history', (_) => unexpected()), isNull);
    expect(nativeEncodedUnits(data), isNull);
    expect(nativeChronology(List.filled(128, 0), (_) => unexpected()), isNull);

    expect(nativeAssistantPicture(data, 1100 * 1024), isNull);
    expect(nativeProfileImage(data, 256), isNull);
    expect(nativePictureJpeg(data, 4, 2, [90], most: 1000), isNull);
    expect(nativeStickerCutout(data, 4, 2), isNull);
    expect(nativeThumbnail(1024, bytes: data), platformThumbnail);

    expect(nativeFileChunk(data, Uint8List(12), data, data, seal: true), isNull);
    expect(nativeFileDigest((_) => unexpected()), isNull);
    expect(nativePeerKeys(data, [Uint8List(33)]), isNull);

    expect(nativeRecap<int>(['hello'], [2048], (_, _) => unexpected()), isNull);
    expect(nativeTopicSections(1, 7, (_) => unexpected()), isNull);

    expect(nativePcmReadings('in', 480, wav: (path: 'out', rate: 48000, channels: 1, prefix: (_) => unexpected())), isNull);
    expect(nativeMixPcm(['in'], 'out'), isFalse);
  });
}
