// The device's half of lib/compute/native_search.dart: an index of messages held in Rust (native/uplink_compute).
// Its two parts are lib/compute/search_io.dart, the worker, and lib/compute/palette_io.dart, one-off matching.
@DefaultAsset('package:ghost_messaging/compute/native_search_io.dart')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:meta/meta.dart';

import '../kit/fold.dart';
import 'message_search.dart';
import 'palette_types.dart';

part 'palette_io.dart';
part 'search_io.dart';

@Native<Uint64 Function(Uint64, Uint64, Size)>(symbol: 'uplink_search_v2_create')
external int _create(int epoch, int revision, int count);

@Native<Uint32 Function(Uint64, Pointer<Uint8>, Size)>(symbol: 'uplink_search_v2_append')
external int _append(int key, Pointer<Uint8> bytes, int length);

@Native<Size Function(Uint64, Uint64, Uint64, Uint64, Pointer<Uint8>, Size, Pointer<Uint64>, Size)>(symbol: 'uplink_search_v2_find')
external int _find(
  int key,
  int epoch,
  int revision,
  int request,
  Pointer<Uint8> input,
  int size,
  Pointer<Uint64> out,
  int capacity,
);

// This is the only call that crosses threads. The registry never holds its
// lock during a scan. Late cancellation of a retired handle is harmless.
@Native<Void Function(Uint64, Uint64)>(symbol: 'uplink_search_v2_cancel')
external void cancelNative(int handle, int request);

@Native<Void Function(Uint64)>(symbol: 'uplink_search_v2_drop')
external void _drop(int handle);

final _nonAscii = RegExp(r'[^\x00-\x7f]');
final _unpaired = RegExp(r'[\uD800-\uDFFF]', unicode: true);

class _Packet {
  _Packet(Arena arena, this.capacity) : raw = arena<Uint8>(capacity);
  final int capacity;
  final Pointer<Uint8> raw;
  late final bytes = raw.asTypedList(capacity);
  late final data = ByteData.sublistView(bytes);
  int size = 0;

  void number(int value) {
    data.setUint32(size, value, Endian.little);
    size += 4;
  }

  void date(int value) {
    data.setInt64(size, value, Endian.little);
    size += 8;
  }

  void encoded(Uint8List value) {
    if (size + 4 + value.length > capacity) throw const FormatException();
    number(value.length);
    bytes.setRange(size, size + value.length, value);
    size += value.length;
  }

  void text(String value) => encoded(_encode(value));
}

Uint8List _encode(String value) {
  // Reject a lossy UTF-8 conversion so the UTF-16 Rust operation can retry.
  if (_unpaired.hasMatch(value)) throw const FormatException();
  return utf8.encode(value);
}

class NativeSearch implements MessageWorker {
  NativeSearch(Snapshot snapshot, int count) : handle = _create(snapshot.epoch, snapshot.revision, count) {
    if (handle == 0) throw StateError('Search snapshot exceeds capacity');
  }

  int handle;
  static const _batchBytes = 128 << 10;
  static const _maxBytes = 4 << 20;

  // Convert one small batch at a time. The original title also supplies the
  // ASCII fold in Rust. Reuse the metadata bytes for adjacent messages in a chat.
  void append(int first, List<SearchRow> rows) {
    String? detail, keywords;
    late Uint8List suffix;
    var i = 0;
    while (i < rows.length) {
      final row = rows[i];
      final units = row.title.length + row.detail.length + row.keywords.length;
      if (units > _maxBytes) throw const FormatException();
      // Keep the common one-chat case small, while allowing one large row.
      final bound = 32 + 9 * units;
      final batch = (bound * (rows.length - i)).clamp(4096, _batchBytes);
      final capacity = bound.clamp(batch, _maxBytes);
      using((arena) {
        final packet = _Packet(arena, capacity)..number(first + i);
        final start = i;
        while (i < rows.length) {
          final r = rows[i];
          final next = 32 + 9 * (r.title.length + r.detail.length + r.keywords.length);
          if (i != start && packet.size + next > capacity) break;
          if (detail != r.detail || keywords != r.keywords) {
            detail = r.detail;
            keywords = r.keywords;
            suffix = _encode(fold('\n$detail\n$keywords'));
          }
          packet.date(r.date);
          packet.text(r.title);
          if (_nonAscii.hasMatch(r.title)) packet.text(fold(r.title));
          packet.encoded(suffix);
          i++;
        }
        if (_append(handle, packet.raw, packet.size) != 1) throw const FormatException();
      });
    }
  }

  @override
  MessageReply? find(MessageQuery q) {
    if (handle == 0 || q.text.length > 65532) return null;
    try {
      return using((arena) {
        final packet = _Packet(arena, (8 + q.text.length * 10).clamp(64, 64 << 10))..text(q.text);
        for (final term in q.terms) {
          packet.text(term);
        }
        const capacity = 4 + messageLimit;
        final out = arena<Uint64>(capacity);
        final n = _find(handle, q.snapshot.epoch, q.snapshot.revision, q.id, packet.raw, packet.size, out, capacity);
        if (n < 4 || n > capacity) return null;
        return MessageReply((epoch: out[0], revision: out[1]), out[2], out[3], [for (var i = 4; i < n; i++) out[i]]);
      });
    } on FormatException {
      return null;
    }
  }

  @override
  void cancel() {} // Inline calls have already returned.

  @override
  void close() {
    if (handle != 0) _drop(handle);
    handle = 0;
  }
}
