import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;

import '../compute/native_compute.dart' show HistoryRead, nativeHistoryPage;
import 'chat_row.dart';

/// How many rows are packed into one cold [ChatRowPage].
const int chatRowPageSize = 256;

/// Threads with at most this many rows stay eagerly materialized in memory; larger threads keep older rows in
/// compressed/raw UTF-8 [ChatRowPage]s and only keep the newest [chatRowTailKeep] rows materialized in `_tail`.
const int chatRowPageThreshold = 64;

/// How many newest rows stay materialized in a paged thread's tail so list summaries, read marks, recent messages,
/// and incoming/outgoing updates avoid touching cold pages.
const int chatRowTailKeep = 16;

/// Upper bound on a paged thread's mutable tail before its oldest [chatRowPageSize] rows are compacted into a page.
const int chatRowTailCompactAt = chatRowPageSize + 64;

/// Native fast zlib codec (level 1) used off the web for compacting cold pages.
final _zlibFast = ZLibCodec(level: 1);

/// True when [s] contains a lone UTF-16 surrogate that cannot round-trip through UTF-8 unchanged.
bool containsLoneSurrogate(String s) {
  final n = s.length;
  for (var i = 0; i < n; i++) {
    final c = s.codeUnitAt(i);
    if (c < 0xD800 || c > 0xDFFF) continue;
    if (c <= 0xDBFF && i + 1 < n) {
      final next = s.codeUnitAt(i + 1);
      if (next >= 0xDC00 && next <= 0xDFFF) {
        i++;
        continue;
      }
    }
    return true;
  }
  return false;
}

/// True when any row in [rows] contains a lone UTF-16 surrogate in its text fields.
bool anyRowHasLoneSurrogate(List<ChatRow> rows) {
  for (final r in rows) {
    if (containsLoneSurrogate(r.body)) return true;
    final n = r.notice;
    if (n != null && containsLoneSurrogate(n)) return true;
    final m = r.mid;
    if (m != null && containsLoneSurrogate(m)) return true;
    if (containsLoneSurrogate(r.state)) return true;
  }
  return false;
}

/// 2048-bit (256-byte) Bloom filter helpers for `mid` membership on a single [ChatRowPage].
/// Uses only <32-bit shifts so it is identical in Dart VM and JS/web (`test/source_guards_test.dart`).
const int _bloomBytes = 256;
const int _bloomBitMask = (_bloomBytes * 8) - 1; // 2047

(int, int) _midHashes(String mid) {
  var h1 = 0x811c9dc5;
  var h2 = 0x01000193;
  for (var i = 0; i < mid.length; i++) {
    final c = mid.codeUnitAt(i);
    h1 ^= c;
    h1 = (h1 * 16777619) & 0x7fffffff;
    h2 = ((h2 << 5) - h2 + c + i) & 0x7fffffff;
  }
  if (h2 == 0) h2 = 0x27d4eb2d;
  return (h1, h2);
}

void _bloomAdd(Uint8List bloom, String mid) {
  final (h1, h2) = _midHashes(mid);
  for (var k = 0; k < 4; k++) {
    final bit = (h1 + k * h2) & _bloomBitMask;
    bloom[bit >> 3] |= 1 << (bit & 7);
  }
}

bool _bloomMayContain(Uint8List bloom, String mid) {
  final (h1, h2) = _midHashes(mid);
  for (var k = 0; k < 4; k++) {
    final bit = (h1 + k * h2) & _bloomBitMask;
    if ((bloom[bit >> 3] & (1 << (bit & 7))) == 0) return false;
  }
  return true;
}

/// An immutable, compact page of consecutive [ChatRow]s stored as a UTF-8 JSON array (`[row0,row1,...]`), optionally
/// zlib-compressed off the web.
///
/// Precomputed per-page bounds allow conversation summaries, row-id lookups, message deduplication, read marks,
/// catch-up sync, and streaming serialization to skip or pass through untouched pages without allocating [ChatRow]s.
final class ChatRowPage {
  const ChatRowPage({
    required this.bytes,
    required this.compressed,
    required this.rawByteLength,
    required this.count,
    required this.minId,
    required this.maxId,
    required this.minAt,
    required this.maxAt,
    required this.newestInAt,
    required this.incomingMessages,
    required this.minKept,
    required this.maxKept,
    required this.handedCount,
    required this.midBloom,
  });

  /// UTF-8 JSON array `[row0,...]` (exact [ChatRow.toJson] shape), optionally zlib-compressed.
  final Uint8List bytes;
  final bool compressed;

  /// Byte length of the uncompressed UTF-8 JSON array `[row0,...]`.
  final int rawByteLength;

  final int count;
  final int minId;
  final int maxId;
  final int minAt;
  final int maxAt;

  /// Max `at` among incoming (`!out`) rows with `at > 0`, or 0 if none (matching [ChatThread.newestIn]).
  final int newestInAt;

  /// Incoming messages excluding call notices. This lets an unread count
  /// include a whole page without decoding it when all its rows are newer.
  final int incomingMessages;

  /// Min and max `kept ?? at` among handed rows (`handedCount > 0`).
  final int minKept;
  final int maxKept;
  final int handedCount;

  /// 256-byte Bloom filter of non-null `mid`s in this page, or null if no row in this page has a `mid`.
  final Uint8List? midBloom;

  /// Packs a non-empty list of [rows] into a [ChatRowPage].
  factory ChatRowPage.fromRows(List<ChatRow> rows, {bool compress = !kIsWeb}) {
    assert(rows.isNotEmpty);
    final first = rows.first;
    var minId = first.id, maxId = first.id;
    var minAt = first.at, maxAt = first.at;
    var newestInAt = 0, incomingMessages = 0;
    var minKept = 0, maxKept = 0, handedCount = 0;
    Uint8List? bloom;

    for (final r in rows) {
      if (r.id < minId) minId = r.id;
      if (r.id > maxId) maxId = r.id;
      if (r.at < minAt) minAt = r.at;
      if (r.at > maxAt) maxAt = r.at;
      if (!r.out) {
        if (r.at > newestInAt) newestInAt = r.at;
        if (r.notice == null) incomingMessages++;
      }
      if (r.mid case final mid?) {
        _bloomAdd(bloom ??= Uint8List(_bloomBytes), mid);
      }
      if (r.handed) {
        final keptAt = r.keptAt;
        if (handedCount == 0) {
          minKept = maxKept = keptAt;
        } else {
          if (keptAt < minKept) minKept = keptAt;
          if (keptAt > maxKept) maxKept = keptAt;
        }
        handedCount++;
      }
    }

    final raw = _encodeRowsToUtf8(rows);
    var stored = raw;
    var isCompressed = false;
    if (compress && !kIsWeb && raw.length >= 256) {
      final deflated = _zlibFast.encode(raw);
      if (deflated.length + 64 < raw.length) {
        stored = deflated is Uint8List ? deflated : Uint8List.fromList(deflated);
        isCompressed = true;
      }
    }

    return ChatRowPage(
      bytes: stored,
      compressed: isCompressed,
      rawByteLength: raw.length,
      count: rows.length,
      minId: minId,
      maxId: maxId,
      minAt: minAt,
      maxAt: maxAt,
      newestInAt: newestInAt,
      incomingMessages: incomingMessages,
      minKept: minKept,
      maxKept: maxKept,
      handedCount: handedCount,
      midBloom: bloom,
    );
  }

  /// False guarantees no row in this page has `r.mid == mid`.
  bool mightContainMid(String mid) {
    final b = midBloom;
    return b != null && _bloomMayContain(b, mid);
  }

  /// Returns the uncompressed UTF-8 JSON array `[row0,row1,...]`.
  Uint8List rawBytes() {
    if (!compressed) return bytes;
    final inflated = _zlibFast.decode(bytes);
    return inflated is Uint8List ? inflated : Uint8List.fromList(inflated);
  }

  /// Decodes this page into fresh [ChatRow] objects with interned state/notice strings.
  List<ChatRow> decodeRows() => readRows(take: count).rows;

  /// Keep only the newest [take] rows in the returned slice. If [readAt]
  /// is given, count all incoming messages strictly after that marker.
  HistoryRead readRows({required int take, int? readAt}) {
    final limit = take.clamp(0, count);
    final result = nativeHistoryPage(bytes, rawByteLength, count, compressed: compressed, take: limit, readAt: readAt);
    if (result != null) return result;
    final decoded = _jsonUtf8Decoder.convert(rawBytes()) as List;
    return selectHistoryRows([for (final item in decoded) ChatRow.fromJson(item as Map)], limit, readAt);
  }

  /// Decodes this page into JSON maps (for [ChatThread.toJson] without retaining [ChatRow]s).
  List<Object?> decodeJsonList() => (_jsonUtf8Decoder.convert(rawBytes()) as List).cast<Object?>();
}

/// Default on other platforms, and recovery for oversized pages or an
/// unavailable native asset.
HistoryRead selectHistoryRows(List<ChatRow> rows, int take, int? readAt) {
  final found = readAt == null ? rows : [for (final r in rows) if (!r.out && r.notice == null && r.at > readAt) r];
  return (total: found.length, rows: found.length > take ? found.sublist(found.length - take) : found);
}

final _jsonUtf8Decoder = utf8.decoder.fuse(json.decoder);

Uint8List _encodeRowsToUtf8(List<ChatRow> rows) {
  final bytes = JsonUtf8Encoder().convert(rows);
  return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
}

/// Isolate-sendable snapshot of one conversation for off-main-isolate serialization.
final class ThreadWriteSnapshot {
  const ThreadWriteSnapshot({
    required this.id,
    required this.address,
    required this.made,
    required this.unread,
    required this.readAt,
    required this.archived,
    required this.pinned,
    required this.muted,
    required this.draft,
    required this.pages,
    required this.tail,
  });

  final int id;
  final String address;
  final int made;
  final bool unread;
  final int readAt;
  final bool archived;
  final bool pinned;
  final bool muted;
  final String? draft;
  final List<ChatRowPage>? pages;
  final List<ChatRow> tail;
}

/// Isolate-sendable snapshot of the history for off-main-isolate serialization.
final class HistoryWriteSnapshot {
  const HistoryWriteSnapshot({required this.nextRow, required this.threads});

  final int nextRow;
  final List<ThreadWriteSnapshot> threads;
}

/// Packs [rows] into `(pages, tail)` when `rows.length > chatRowPageThreshold` and all rows are valid UTF-8.
/// Otherwise returns `(pages: null, tail: rows)`.
({List<ChatRowPage>? pages, List<ChatRow> tail}) packRowsIfLarge(List<ChatRow> rows, {bool compress = !kIsWeb}) {
  if (rows.length <= chatRowPageThreshold || anyRowHasLoneSurrogate(rows)) {
    return (pages: null, tail: rows);
  }
  final splitAt = rows.length - chatRowTailKeep;
  final pages = <ChatRowPage>[];
  for (var i = 0; i < splitAt; i += chatRowPageSize) {
    final end = i + chatRowPageSize < splitAt ? i + chatRowPageSize : splitAt;
    pages.add(ChatRowPage.fromRows(rows.sublist(i, end), compress: compress));
  }
  return (pages: pages, tail: rows.sublist(splitAt));
}

final _kNextPrefix = ascii.encode('"next":');
final _kThreadsPrefix = ascii.encode(',"threads":[');
final _kRowsPrefix = ascii.encode(',"rows":[');
final _kThreadClose = ascii.encode(']}');

abstract class _ByteSink {
  void add(List<int> data);
  void addByte(int byte);
  void addSlice(List<int> data, int start, int end);
}

final class _BufferedFileSink extends _ByteSink {
  _BufferedFileSink(this._raf);

  static const _flushThreshold = 64 * 1024;
  final RandomAccessFile _raf;
  final _buf = BytesBuilder(copy: false);
  int bytesWritten = 0;

  void _maybeFlush() {
    if (_buf.length >= _flushThreshold) flush();
  }

  void flush() {
    if (_buf.isEmpty) return;
    final chunk = _buf.takeBytes();
    _raf.writeFromSync(chunk);
    bytesWritten += chunk.length;
  }

  @override
  void add(List<int> data) {
    if (data.isEmpty) return;
    if (data.length >= _flushThreshold) {
      flush();
      _raf.writeFromSync(data);
      bytesWritten += data.length;
      return;
    }
    _buf.add(data);
    _maybeFlush();
  }

  @override
  void addByte(int byte) {
    _buf.addByte(byte);
    _maybeFlush();
  }

  @override
  void addSlice(List<int> data, int start, int end) {
    if (end <= start) return;
    final len = end - start;
    if (len >= _flushThreshold) {
      flush();
      _raf.writeFromSync(data, start, end);
      bytesWritten += len;
      return;
    }
    _buf.add(data is Uint8List ? Uint8List.sublistView(data, start, end) : data.sublist(start, end));
    _maybeFlush();
  }
}

final class _MemoryByteSink extends _ByteSink {
  final _buf = BytesBuilder(copy: false);

  Uint8List takeBytes() => _buf.takeBytes();

  @override
  void add(List<int> data) => _buf.add(data);

  @override
  void addByte(int byte) => _buf.addByte(byte);

  @override
  void addSlice(List<int> data, int start, int end) {
    if (end > start) {
      _buf.add(data is Uint8List ? Uint8List.sublistView(data, start, end) : data.sublist(start, end));
    }
  }
}

void _writeStandaloneState(
  _ByteSink sink,
  Map<String, String> prefs,
  String buddies,
  String? revision,
  HistoryWriteSnapshot history,
) {
  final encoder = JsonUtf8Encoder();
  final header = encoder.convert({'prefs': prefs, 'buddies': buddies, 'rev': ?revision});
  // Replace closing `}` with `,` so `"next":...,"threads":[...]}` appends directly.
  header.last = 0x2c;
  sink.add(header);
  _writeHistoryFields(sink, encoder, history);
  sink.addByte(0x7d); // }
}

void _writeHistoryFields(_ByteSink sink, JsonUtf8Encoder encoder, HistoryWriteSnapshot history) {
  sink
    ..add(_kNextPrefix)
    ..add(ascii.encode('${history.nextRow}'))
    ..add(_kThreadsPrefix);

  for (var ti = 0; ti < history.threads.length; ti++) {
    if (ti > 0) sink.addByte(0x2c); // ,
    final t = history.threads[ti];
    final head = encoder.convert({
      'id': t.id,
      'a': t.address,
      'm': t.made,
      'u': t.unread,
      'ra': t.readAt,
      'ar': t.archived,
      'p': t.pinned,
      'mu': t.muted,
      'd': t.draft,
    });
    // Strip closing `}` and append `,"rows":[`.
    sink
      ..addSlice(head, 0, head.length - 1)
      ..add(_kRowsPrefix);

    var wroteAnyRow = false;
    final pages = t.pages;
    if (pages != null) {
      for (final page in pages) {
        final raw = page.rawBytes();
        if (raw.length > 2) {
          if (wroteAnyRow) sink.addByte(0x2c);
          sink.addSlice(raw, 1, raw.length - 1);
          wroteAnyRow = true;
        }
      }
    }
    for (final r in t.tail) {
      if (wroteAnyRow) sink.addByte(0x2c);
      sink.add(encoder.convert(r));
      wroteAnyRow = true;
    }
    sink.add(_kThreadClose);
  }
  sink.addByte(0x5d); // ]
}

/// Streams a complete `standalone.json` directly into `<path>.new`, flushes, and atomically renames over `<path>`.
/// Returns the number of bytes written. Keeps worker memory bounded to ~1 page + 64 KiB buffer.
int writeStandaloneStateToFile(
  String path,
  Map<String, String> prefs,
  String buddies,
  String? revision,
  HistoryWriteSnapshot history,
) {
  final temp = File('$path.new');
  final raf = temp.openSync(mode: FileMode.write);
  final int bytes;
  try {
    final sink = _BufferedFileSink(raf);
    _writeStandaloneState(sink, prefs, buddies, revision, history);
    sink.flush();
    raf.flushSync();
    bytes = sink.bytesWritten;
  } finally {
    raf.closeSync();
  }
  temp.renameSync(path);
  return bytes;
}

/// Encodes a complete `standalone.json` into a single UTF-8 [Uint8List] without intermediate JSON [Map]s or [String]s.
Uint8List encodeStandaloneStateBytes(
  Map<String, String> prefs,
  String buddies,
  String? revision,
  HistoryWriteSnapshot history,
) {
  final sink = _MemoryByteSink();
  _writeStandaloneState(sink, prefs, buddies, revision, history);
  return sink.takeBytes();
}

String encodeHistorySnapshotToString(HistoryWriteSnapshot history) {
  final sink = _MemoryByteSink()..addByte(0x7b);
  _writeHistoryFields(sink, JsonUtf8Encoder(), history);
  sink.addByte(0x7d);
  return utf8.decode(sink.takeBytes());
}
