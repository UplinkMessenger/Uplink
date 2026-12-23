part of 'native_compute_io.dart';

@Native<Size Function(Pointer<Uint32>, Size, Pointer<Uint16>, Size, Pointer<Uint32>, Size)>(symbol: 'uplink_recap_v1')
external int _recap(Pointer<Uint32> rows, int length, Pointer<Uint16> text, int units, Pointer<Uint32> output, int capacity);

/// Each input pair gives the original UTF-16 length and UTF-8 budget.
/// Output triples give the raw span, compacted span, and UTF-8 length.
/// Both views passed to [decode] expire when it returns.
T? nativeRecap<T>(List<String> messages, List<int> budgets, T? Function(Uint16List, Uint32List) decode) {
  if (!useNativeCompute || messages.isEmpty || messages.length > 65536 || messages.length != budgets.length) return null;
  final units = messages.fold<int>(0, (n, s) => n + s.length);
  if (units > 4 << 20) return null;
  // A nonfinal part has at least 1021 bytes and at most three bytes per code unit.
  final capacity = (messages.length + (units ~/ 256)) * 3;
  return using((arena) {
    final meta = arena<Uint32>(messages.length * 2);
    final input = arena<Uint16>(units + 1);
    final output = arena<Uint32>(capacity);
    final pairs = meta.asTypedList(messages.length * 2);
    final data = input.asTypedList(units);
    var at = 0;
    for (var i = 0; i < messages.length; i++) {
      final text = messages[i];
      pairs[i * 2] = text.length;
      pairs[i * 2 + 1] = budgets[i];
      data.setRange(at, at + text.length, text.codeUnits);
      at += text.length;
    }
    final int n;
    try {
      n = _recap(meta, pairs.length, input, units, output, capacity);
    } on ArgumentError {
      return null;
    }
    if (n <= 0 || n > capacity || n % 3 != 0) return null;
    return decode(data, output.asTypedList(n));
  });
}
