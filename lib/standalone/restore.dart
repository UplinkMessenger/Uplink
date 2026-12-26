import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'chats.dart';
import 'history_codec.dart';

/// The record of the chats in the file at [path], as jsonDecode gives it, but that each chat is made already; and the
/// file's length. Null where the core leaves it to the loader that reads a file a piece at a time.
Future<(Map, int)?> restorePackedHistory(String path) async {
  final found = await core.restoreHistory(path);
  return found == null ? null : (_chatsMade(found), found.length);
}

Map _chatsMade(core.Restored found) {
  final record = jsonDecode(found.record) as Map, bytes = found.pages;
  final threads = record['threads'] as List;
  var at = 0;
  Uint8List copy(int n) {
    if (n <= 0 || at + n > bytes.length) throw const FormatException('Bad page length');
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
  if (at != bytes.length) throw const FormatException('Unconsumed history pages');
  return record;
}
