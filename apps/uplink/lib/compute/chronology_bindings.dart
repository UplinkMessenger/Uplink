part of 'native_compute_io.dart';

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
