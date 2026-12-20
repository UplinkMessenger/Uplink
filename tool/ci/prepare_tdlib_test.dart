// Run explicitly on the macOS CI worker. Use the same verified native library
// the app installs, without a local Telegram login or a full TDLib build.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/helper_store.dart';

void main() {
  test('stage the pinned macOS TDLib for native integration tests', () async {
    expect(HelperStore.here, 'mac-arm64');
    final store = HelperStore(root: Directory('build/qa/helpers'));
    addTearDown(store.dispose);
    final library = await store.ensure('tdjson');
    expect(library, isNotNull, reason: store.error('tdjson'));
    final dir = await Directory('build/tdlib/mac').create(recursive: true);
    await File(library!).copy('${dir.path}/libtdjson.dylib');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
