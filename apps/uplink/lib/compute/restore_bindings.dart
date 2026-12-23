part of 'native_compute_io.dart';

@Native<Size Function(Pointer<Uint8>, Size)>(symbol: 'uplink_restore_v2')
external int _restore(Pointer<Uint8> buffer, int length);

/// Read only on the storage isolate. [unpack] must copy the page bytes that
/// outlive this call. Very large files stay on the streaming Dart path.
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
