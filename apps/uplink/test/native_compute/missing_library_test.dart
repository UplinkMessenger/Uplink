@TestOn('vm')
library;

import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute_io.dart' show ifFound;

/// A function the Rust library never had: what every one of them is to an app whose library is missing, held back by
/// the system (a virus checker's quarantine) or left over from another version.
@Native<Int32 Function(Int32)>(symbol: 'uplink_never_there_v1', assetId: 'package:ghost_messaging/compute/native_search_io.dart')
external int _never(int n);

void main() {
  test('a function that is not there is null, and any other fault is still a fault', () {
    expect(() => _never(1), throwsArgumentError);
    expect(ifFound(() => _never(1)), isNull);
    expect(ifFound(() => 3), 3);
    expect(() => ifFound<int>(() => throw StateError('the work itself went wrong')), throwsStateError);
  });

  test('every call into the Rust library that Dart can stand in for is made where a missing one is caught', () {
    // Search has no Dart version (lib/compute/palette_io.dart): it says it is unavailable instead.
    final files = Directory('lib/compute').listSync().whereType<File>().where((f) => f.path.endsWith('_bindings.dart')).toList();
    final bare = <String>[];
    var functions = 0;
    for (final file in files) {
      final source = file.readAsStringSync();
      final natives = [for (final m in RegExp(r'^external \w+ (_\w+)\(', multiLine: true).allMatches(source)) m[1]!];
      expect(natives, isNotEmpty, reason: file.path);
      for (final name in natives) {
        functions++;
        final calls = RegExp('(?<!external \\w+ )\\b$name\\(').allMatches(source);
        expect(calls, isNotEmpty, reason: '$name in ${file.path}');
        for (final call in calls) {
          if (!_caught(source, call.start)) bare.add('${file.path}: $name');
        }
      }
    }
    // All of them, wherever they are kept.
    expect(functions, greaterThan(12));
    expect(bare, isEmpty, reason: 'Put the call in ifFound(), and do the work in Dart where it answers null.');
  });
}

/// Whether the call at [at] is given to ifFound, or stands in a `try` that catches what a missing function throws.
bool _caught(String source, int at) {
  if (source.substring(0, at).endsWith('ifFound(() => ')) return true;
  var depth = 0;
  for (var i = at; i-- > 0;) {
    if (source[i] == '}') depth++;
    if (source[i] != '{') continue;
    if (depth-- > 0) continue;
    depth = 0;
    if (source.substring(0, i).trimRight().endsWith('try') && _catches(source, i)) return true;
  }
  return false;
}

bool _catches(String source, int open) {
  var depth = 0;
  for (var i = open; i < source.length; i++) {
    if (source[i] == '{') depth++;
    if (source[i] == '}' && --depth == 0) return RegExp(r'\s*(on ArgumentError\b|catch \()').matchAsPrefix(source, i + 1) != null;
  }
  return false;
}
