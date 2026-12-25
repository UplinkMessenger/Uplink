import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'file_sink.dart';

/// Files held in memory by address (lib/files/file_sink.dart): what a test of the browser's way reads back.
class HeldFiles {
  HeldFiles._();
  static final Map<String, Uint8List> _held = {};
  static int _n = 0;

  static HeldSink sink() => _MemorySink();

  /// How many times a whole file was read out of the tab ([bytes]), for a test to count
  /// (test/perf/perf_audit6_memory2_test.dart).
  @visibleForTesting
  static int reads = 0;

  /// Whether anything is held under [url].
  static bool has(String url) => _held.containsKey(url);

  /// The bytes held under [url] (its first [most], where given); null where it was let go. A copy at each call, as a
  /// Blob gives in a browser.
  static Future<Uint8List?> bytes(String url, {int? most}) async {
    final b = _held[url];
    if (b == null) return null;
    if (most != null && b.length > most) return Uint8List.sublistView(b, 0, most);
    assert(() {
      reads++;
      return true;
    }());
    return Uint8List.fromList(b);
  }

  /// [length] bytes of what is held under [url] from [from], fewer at its end; null where it was let go.
  static Future<Uint8List?> part(String url, int from, int length) async {
    final b = _held[url];
    if (b == null) return null;
    final start = from.clamp(0, b.length);
    return Uint8List.sublistView(b, start, (start + length).clamp(start, b.length));
  }

  /// Lets [url] go.
  static void release(String url) => _held.remove(url);

  /// How many are held, for a test.
  static int get count => _held.length;
}

class _MemorySink implements HeldSink {
  final _b = BytesBuilder(copy: false);
  @override
  void add(Uint8List plain) => _b.add(plain);
  @override
  String finish(String mime) {
    final url = 'held:${HeldFiles._n++}';
    HeldFiles._held[url] = _b.takeBytes();
    return url;
  }

  @override
  void abort() => _b.clear();
}
