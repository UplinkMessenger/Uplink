import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/platform.dart';
import 'package:ghost_messaging/desktop/private_files.dart';
import 'package:ghost_messaging/standalone/store_files.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a live folder can finish an interrupted index update and start clean after a wipe', () async {
    final dir = Directory.systemTemp.createTempSync('standalone-index-');
    final files = StandaloneFiles(dir);
    const system = MethodChannel('ghost_desktop/system');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final kept = <String, String>{};
    MacPlatform.useSystemVaultForTest = false;
    VaultFiles.markersForTest = false;
    addTearDown(() {
      messenger.setMockMethodCallHandler(system, null);
      MacPlatform.useSystemVaultForTest = null;
      VaultFiles.markersForTest = null;
      dir.deleteSync(recursive: true);
    });
    messenger.setMockMethodCallHandler(system, (call) async {
      final args = call.arguments as Map;
      final name = args['account'] as String;
      switch (call.method) {
        case 'keyRead':
          return kept[name];
        case 'keyWrite':
          kept[name] = args['value'] as String;
          return true;
        case 'keyDelete':
          return kept.remove(name) != null;
      }
      throw UnsupportedError(call.method);
    });

    final index = File('${dir.path}/secret-names.json');
    await files.writeSecret('first', 'one');
    index.deleteSync();
    Directory(index.path).createSync();
    await files.writeSecret('second', 'two');
    Directory(index.path).deleteSync();
    await files.writeSecret('third', 'three');
    expect(jsonDecode(index.readAsStringSync()), ['first', 'second', 'third']);
    expect(kept, hasLength(3));
    index.deleteSync();
    await files.wipe();
    expect(kept, isEmpty);
    await files.writeSecret('new', 'four');
    expect(jsonDecode(index.readAsStringSync()), ['new']);
  });
}
