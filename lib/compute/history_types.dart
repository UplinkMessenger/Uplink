// What a page of saved messages is, and how to unpack the one Rust sends back (lib/compute/history_bindings.dart).
// Kept apart from the bindings so that the browser's build can name the same types.
import 'dart:convert';
import 'dart:typed_data';

import '../standalone/chat_row.dart';

typedef HistoryRows = List<ChatRow>;
typedef HistoryRead = ({int total, HistoryRows rows});

/// Read the caller-owned compact packet before leaving the native arena.
/// The strings and rows returned here are independent of that storage.
HistoryRead? unpackHistoryPage(Uint8List data, int count, int take, int? readAt) {
  final view = ByteData.sublistView(data);
  var at = 0;
  int int64() {
    final value = view.getInt64(at, Endian.little);
    at += 8;
    return value;
  }

  int uint32() {
    final value = view.getUint32(at, Endian.little);
    at += 4;
    return value;
  }

  String text() {
    final n = uint32();
    final bytes = Uint8List.sublistView(data, at, at + n);
    at += n;
    final value = utf8.decode(bytes);
    // UTF-8 decoding consumes one leading BOM. Here it is part of the
    // message field, including when another U+FEFF follows it.
    return n >= 3 && bytes[0] == 0xef && bytes[1] == 0xbb && bytes[2] == 0xbf ? '\uFEFF$value' : value;
  }

  final total = uint32();
  if (total > count || (readAt == null && total != count)) return null;
  final rows = <ChatRow>[];
  for (var i = 0; i < take && i < total; i++) {
    final id = int64(), stamp = int64();
    final flags = data[at++];
    if (flags > 15 || (readAt != null && (stamp <= readAt || flags & 3 != 0))) {
      return null;
    }
    final body = text(), state = internChatRowState(text());
    final notice = flags & 2 != 0 ? text() : null;
    rows.add(
      ChatRow(
        id: id,
        at: stamp,
        body: body,
        state: state,
        out: flags & 1 != 0,
        notice: notice == 'call' ? 'call' : notice,
        mid: flags & 4 != 0 ? text() : null,
        kept: flags & 8 != 0 ? int64() : null,
      ),
    );
  }
  return at == data.length ? (total: total, rows: rows) : null;
}
