import 'dart:convert';
import 'dart:typed_data';

import '../compute/native_compute.dart' show nativeRestore;
import 'chats.dart';
import 'history_codec.dart';

/// Try the current standalone record on a storage worker. Any schema mismatch
/// returns null so the caller can run its normal streaming decoder.
(Map, int)? restorePackedHistory(String path) => nativeRestore(path, _unpack);

Map _unpack(Uint8List bytes) {
  final suffix = bytes.length - 4;
  final start = suffix - ByteData.sublistView(bytes).getUint32(suffix, Endian.little);
  final record = jsonDecode(utf8.decode(Uint8List.sublistView(bytes, start, suffix))) as Map;
  final threads = record['threads'] as List;
  var at = 0;
  Uint8List copy(int n) {
    if (n <= 0 || at + n > start) throw const FormatException('Bad page length');
    at += n;
    return bytes.sublist(at - n, at);
  }

  for (var i = 0; i < threads.length; i++) {
    final info = threads[i] as Map;
    final packed = info['rows'] as Map;
    info['rows'] = packed['tail'];
    final pages = <ChatRowPage>[];
    for (final page in (packed['pages'] as List).cast<Map>()) {
      final size = page['size'] as int, raw = page['raw'] as int, count = page['count'] as int;
      if (count < 1 || count > chatRowPageSize || size > raw) throw const FormatException('Bad page header');
      pages.add(
        ChatRowPage(
          bytes: copy(size),
          compressed: raw != size,
          rawByteLength: raw,
          count: count,
          minId: page['min_id'] as int,
          maxId: page['max_id'] as int,
          minAt: page['min_at'] as int,
          maxAt: page['max_at'] as int,
          newestInAt: page['newest_in'] as int,
          incomingMessages: page['incoming'] as int,
          minKept: page['min_kept'] as int,
          maxKept: page['max_kept'] as int,
          handedCount: page['handed'] as int,
          midBloom: page['bloom'] == true ? copy(256) : null,
        ),
      );
    }
    threads[i] = ChatThread.fromPacked(info, pages, packed['max_kept'] as int);
  }
  if (at != start) throw const FormatException('Unconsumed history pages');
  return record;
}
