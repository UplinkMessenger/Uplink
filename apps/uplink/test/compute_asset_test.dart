import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/platform_info.dart';

/// Shared with the on-device test. Call every ABI directly so a successful
/// fallback can never hide a misplaced DLL, missing symbol or stale asset.
void main() {
  testWidgets('the packaged compute operations match the current operating system', (_) async {
    final enabled = {'windows', 'macos', 'android'}.contains(PlatformInfo.operatingSystem);
    expect(useNativeCompute, enabled);

    final data = utf8.encode('[{"i":1,"b":"hello","t":42,"o":false,"s":"received"}]');
    final page = nativeHistoryPage(data, data.length, 1, compressed: false, take: 1);
    final source = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
    final thumbnail = nativeThumbnail(18 * 1024, bytes: source);
    if (!enabled) {
      expect(page, isNull);
      expect(nativeHistoryUnread([], 0, 1), isNull);
      expect(thumbnail, platformThumbnail);
      return;
    }

    expect(page?.rows.single.body, 'hello');
    expect(nativeHistoryUnread(page!.rows, 41, 1)?.rows.single.id, 1);
    expect(thumbnail.useCodec, isFalse);
    expect(thumbnail.image?.width, 1);
    expect(thumbnail.image?.png.take(4), [137, 80, 78, 71]);
  });
}
