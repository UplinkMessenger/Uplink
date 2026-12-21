import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Keep the real export and attachment writes, but route the desktop Downloads
/// directory, save dialog, clipboard and all temporary files to a test folder.
final class ChatSaves extends IOOverrides {
  final root = Directory.systemTemp.createTempSync('uplink-chat-saves-');
  late final folder = Directory('${root.path}/Downloads')..createSync();
  final copied = <Uint8List>[];
  bool reject = false;

  @override
  Directory getSystemTempDirectory() => root;

  @override
  Directory createDirectory(String path) {
    if (path.endsWith('${Platform.pathSeparator}Downloads')) {
      if (reject) throw const FileSystemException('Save denied');
      return folder;
    }
    return super.createDirectory(path);
  }

  void install() {
    final previous = IOOverrides.current;
    final target = folder;
    addTearDown(() {
      IOOverrides.global = previous;
      root.deleteSync(recursive: true);
    });
    IOOverrides.global = this;
    // Fail the test before any saves if the override is not in effect.
    expect(Directory('sample${Platform.pathSeparator}Downloads').path, target.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_desktop/system'),
      (call) async {
        if (call.method == 'copyImage') {
          copied.add(File(call.arguments['path'] as String).readAsBytesSync());
          return true;
        }
        if (call.method == 'saveFile') {
          if (reject) throw PlatformException(code: 'Save denied');
          return '${target.path}/${call.arguments['name']}';
        }
        return null;
      },
    );
  }

  List<File> get files => folder.listSync().whereType<File>().toList();
}

/// Dart file IO runs outside the widget clock. Advance each clock in small
/// steps until the UI actually reports completion, including async copies.
Future<void> waitForSave(WidgetTester t, Finder feedback) async {
  for (var i = 0; i < 150 && feedback.evaluate().isEmpty; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump(const Duration(milliseconds: 10));
  }
  expect(feedback, findsWidgets);
}
