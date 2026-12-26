// The core's library as Flutter builds it into the app. What it answers, and how bytes go there and back, is held in its own
// repository (native/core/dart/test).
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' as core;

void main() {
  test('it is asked at once, and on its own thread', () async {
    core.debugCoreInline = false;
    addTearDown(() => core.debugCoreInline = true);
    expect(core.sha256(Uint8List(0)).take(4), [0xe3, 0xb0, 0xc4, 0x42]);
    expect((await core.checksum(path: Platform.resolvedExecutable, most: 1)).read, 1);
  });

  testWidgets('a widget test is answered in place', (t) async {
    core.Checksum? sum;
    core.checksum(path: Platform.resolvedExecutable, most: 1).then((it) => sum = it);
    await t.pump();
    expect(sum?.read, 1);
  });
}
