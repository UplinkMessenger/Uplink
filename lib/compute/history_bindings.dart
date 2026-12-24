// Reads saved pages of messages in Rust, and picks out the unread ones. Used by lib/standalone/.
// Part of lib/compute/native_compute_io.dart. The Rust side is in native/uplink_compute.
part of 'native_compute_io.dart';

@Native<Size Function(Pointer<Uint8>, Size, Size, Size, Uint32, Int64, Size, Pointer<Uint8>, Size)>(symbol: 'uplink_history_v1_page')
external int _historyPage(
  Pointer<Uint8> data,
  int len,
  int inflated,
  int count,
  int filter,
  int readAt,
  int take,
  Pointer<Uint8> out,
  int cap,
);

@Native<Int32 Function(Pointer<Int64>, Size, Int64, Pointer<Uint32>, Size)>(symbol: 'uplink_history_v1_unread')
external int _historyUnread(Pointer<Int64> data, int count, int readAt, Pointer<Uint32> slots, int cap);

/// A null result asks the caller to use the original page decoder, including
/// for a damaged or oversized packet. Never publish a partial history read.
HistoryRead? nativeHistoryPage(Uint8List bytes, int rawLength, int count, {required bool compressed, required int take, int? readAt}) {
  if (!useNativeCompute ||
      count < 1 ||
      count > 512 ||
      take < 0 ||
      take > count ||
      bytes.isEmpty ||
      bytes.length > 8 << 20 ||
      rawLength < 1 ||
      rawLength > 8 << 20 ||
      (!compressed && rawLength != bytes.length)) {
    return null;
  }
  try {
    return using((arena) {
      final input = arena<Uint8>(bytes.length);
      input.asTypedList(bytes.length).setAll(0, bytes);
      // Every string fits within its JSON representation. A full record
      // adds at most 3 signed integers, 4 string lengths and one flags byte.
      final capacity = take == 0 ? 4 : 4 + rawLength + 41 * take;
      final output = arena<Uint8>(capacity);
      final n = _historyPage(
        input,
        bytes.length,
        compressed ? rawLength : 0,
        count,
        readAt == null ? 0 : 1,
        readAt ?? 0,
        take,
        output,
        capacity,
      );
      if (n < 4 || n > capacity) return null;
      return unpackHistoryPage(output.asTypedList(n), count, take, readAt);
    });
  } catch (_) {
    return null;
  }
}

/// Keep bodies in Dart, including any lone UTF-16 surrogates. Transfer a
/// bounded batch of timestamps and eligibility flags, newest batch first.
HistoryRead? nativeHistoryUnread(HistoryRows rows, int readAt, int take) {
  const batch = 4096;
  if (!useNativeCompute || take < 0 || take > batch) return null;
  if (rows.isEmpty) return (total: 0, rows: HistoryRows.empty(growable: true));
  try {
    return using((arena) {
      final size = rows.length.clamp(1, batch);
      final input = arena<Int64>(size * 2);
      final data = input.asTypedList(size * 2);
      final output = arena<Uint32>(take + 1);
      final selected = HistoryRows.empty(growable: true);
      var total = 0;
      for (var end = rows.length; end > 0; end -= size) {
        final n = end < size ? end : size;
        for (var i = 0; i < n; i++) {
          final r = rows[end - n + i];
          data[2 * i] = r.at;
          data[2 * i + 1] = (r.out ? 1 : 0) | (r.notice != null ? 2 : 0);
        }
        final needed = take - selected.length;
        final found = _historyUnread(input, n, readAt, output, needed);
        if (found < 0 || found > n) return null;
        total += found;
        var before = n;
        for (var i = 0; i < needed && i < found; i++) {
          final slot = output[i];
          if (slot >= before) return null;
          selected.add(rows[end - n + slot]);
          before = slot;
        }
      }
      return (total: total, rows: selected.reversed.toList());
    });
  } catch (_) {
    return null;
  }
}

@Native<Size Function(Pointer<Uint8>, Size)>(symbol: 'uplink_restore_v2')
external int _restore(Pointer<Uint8> buffer, int length);

/// Read only on the storage isolate. [unpack] must copy the page bytes that
/// outlive this call. Very large files stay on the streaming Dart path, and
/// so do those with too little in long chats to be worth packing.
(T, int)? nativeRestore<T>(String path, T Function(Uint8List bytes) unpack) {
  if (!useNativeCompute) return null;
  final source = File(path).openSync();
  try {
    final length = source.lengthSync();
    if (length <= 0 || length > 32 << 20) return null;
    return using((arena) {
      final input = arena<Uint8>(length);
      final data = input.asTypedList(length);
      var at = 0;
      while (at < length) {
        final n = source.readIntoSync(data, at);
        if (n == 0) return null;
        at += n;
      }
      if (source.lengthSync() != length) return null;
      // Rust repacks the scratch bytes in place. A rejected packet is
      // discarded and the caller reopens the untouched file for recovery.
      try {
        final n = _restore(input, length);
        if (n < 4 || n > length) return null;
        return (unpack(input.asTypedList(n)), length);
      } catch (_) {
        // Only the original parser may classify a record as unreadable.
        return null;
      }
    });
  } finally {
    source.closeSync();
  }
}

@Native<Uint32 Function(Pointer<Uint8>, Size)>(symbol: 'uplink_encoded_units_v1', isLeaf: true)
external int _encodedUnits(Pointer<Uint8> data, int size);

/// Count a chunk from JsonUtf8Encoder without copying or decoding it.
/// The chunk may start or end inside a multibyte sequence.
int? nativeEncodedUnits(Uint8List bytes) {
  if (!useNativeCompute || bytes.length > 64 << 10) return null;
  try {
    return _encodedUnits(bytes.address, bytes.length);
  } catch (_) {
    return null;
  }
}

@Native<Int32 Function(Pointer<Int64>, Pointer<Uint32>, Size)>(symbol: 'uplink_chronology_v1')
external int _chronology(Pointer<Int64> times, Pointer<Uint32> indices, int count);

/// One native call per merge. The output is a permutation of the original
/// objects, keeping equal timestamps in source order. Small lists stay local.
List<T>? nativeChronology<T>(List<T> rows, int Function(T) timestamp) {
  final n = rows.length;
  if (!useNativeCompute || n < 128 || n > 1 << 20) return null;
  return using((arena) {
    final input = arena<Int64>(n);
    final keys = input.asTypedList(n);
    for (var i = 0; i < n; i++) {
      keys[i] = timestamp(rows[i]);
    }
    final output = arena<Uint32>(n);
    try {
      if (_chronology(input, output, n) != 1) return null;
    } on ArgumentError {
      return null;
    }
    final indices = output.asTypedList(n);
    return List<T>.generate(n, (i) => rows[indices[i]]);
  });
}
