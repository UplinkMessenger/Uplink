// Saving a linked network's messages (lib/inbox/kept_writer.dart), with the length counted in Rust. A save that fails
// leaves the file before it whole.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/inbox/kept_writer.dart';

void main() {
  test('native count spans UTF-8 chunks and matches Dart length', () {
    const text = '🌿\ufeffMünchen 東京 👨‍👨‍👦';
    final bytes = utf8.encode(text);
    for (var i = 1; i < bytes.length; i++) {
      final left = nativeEncodedUnits(Uint8List.sublistView(bytes, 0, i))!;
      final right = nativeEncodedUnits(Uint8List.sublistView(bytes, i))!;
      expect(left + right, text.length);
    }
    expect(nativeEncodedUnits(Uint8List(65537)), isNull);
  }, skip: !useNativeCompute);

  test('writer preserves exact bytes, UTF-16 length and atomic replacement', () {
    final dir = Directory.systemTemp.createTempSync('linked');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File.fromUri(dir.uri.resolve('deep/messages.json'));
    final data = {
      'messages': {
        'chat': [
          {'text': 'a' * 65505 + '👋' * 18000, 'ts': 1760000000000, 'mine': false},
          {
            'text': '\ufeffhi\n\t"\u0000\ud800\u2028',
            'media': [null, 1.25, -9],
          },
        ],
      },
    };
    final text = jsonEncode(data);
    expect(KeptWriter.putWhole(file.path, data), text.length);
    expect(file.readAsStringSync(), text);
    expect(readKept(file), data);
    final bad = ['💨' * 20000, double.nan];
    expect(() => KeptWriter.putWhole(file.path, bad), throwsA(isA<JsonUnsupportedObjectError>()));
    expect(file.readAsStringSync(), text);
    expect(file.parent.listSync().map((entry) => entry.path), [file.path]);
    expect(KeptWriter.putWhole(file.path, {}), 2);
    expect(readKept(file), isEmpty);
  });
}
